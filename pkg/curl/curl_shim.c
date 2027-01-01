/* Loads libcurl at run time so plain HTTP runs need no libcurl installed.
   Option and info numbers are libcurl's stable ABI, from curl/curl.h. */
#define _POSIX_C_SOURCE 200809L
#include <dlfcn.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum {
    OPT_HTTPHEADER = 10023,
    OPT_NOSIGNAL = 99,
    OPT_POSTFIELDSIZE_LARGE = 30120,
    OPT_COPYPOSTFIELDS = 10165,
    OPT_RESOLVE = 10203,
    OPT_PROXYHEADER = 10228,
    OPT_CONNECT_TO = 10243,
    OPT_HEADERDATA = 10029,
    OPT_HEADERFUNCTION = 20079,
    OPT_WRITEFUNCTION = 20011,
    OPT_PREREQFUNCTION = 20312,
    OPT_PREREQDATA = 10313,
    MOPT_MAXCONNECTS = 6,
    INFO_RESPONSE_CODE = 0x200002,
    INFO_REDIRECT_COUNT = 0x200014,
    INFO_NUM_CONNECTS = 0x20001a,
    INFO_SIZE_DOWNLOAD = 0x600008,
    MSG_DONE = 1,
    CODE_OUT_OF_MEMORY = 27,
    GLOBAL_ALL = 3,
    /* Older releases lack CURLOPT_PREREQFUNCTION. */
    MIN_VERSION = 0x075000,
    IDLE_CONNECTIONS = 8,
    HEADER_LIMIT = 1 << 20,
};

enum { LOAD_OK = 0, LOAD_MISSING = 1, LOAD_TOO_OLD = 2, LOAD_FAILED = 3 };
enum { POLL_PENDING = -1, POLL_BROKEN = -2 };

struct version_info {
    int age;
    const char *version;
    unsigned int version_num;
};

struct message {
    int kind;
    void *easy;
    union {
        void *pointer;
        int code;
    } data;
};

static struct {
    int (*global_init)(long);
    struct version_info *(*version_info)(int);
    void *(*easy_init)(void);
    void (*easy_cleanup)(void *);
    void (*easy_reset)(void *);
    int (*easy_setopt)(void *, int, ...);
    int (*easy_getinfo)(void *, int, ...);
    void *(*multi_init)(void);
    int (*multi_cleanup)(void *);
    int (*multi_setopt)(void *, int, ...);
    int (*multi_add)(void *, void *);
    int (*multi_remove)(void *, void *);
    int (*multi_perform)(void *, int *);
    int (*multi_poll)(void *, void *, unsigned int, int, int *);
    struct message *(*multi_info_read)(void *, int *);
    void *(*slist_append)(void *, const char *);
    void (*slist_free_all)(void *);
} curl;

struct client {
    void *easy;
    void *multi;
    void *headers;
    void *proxy_headers;
    void *resolve;
    void *connect_to;
    char *response_headers;
    size_t response_length;
    long sends;
    bool active;
};

static bool bind(void *library, const char *name, void *slot) {
    void *symbol = dlsym(library, name);
    memcpy(slot, &symbol, sizeof symbol);
    return symbol != NULL;
}

static void *open_library(void) {
    static const char *const names[] = {
#ifdef __APPLE__
        "/usr/lib/libcurl.4.dylib",
        "libcurl.4.dylib",
#else
        "libcurl.so.4",
        "libcurl-gnutls.so.4",
#endif
    };
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
        void *library = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
        if (library) return library;
    }
    return NULL;
}

/* Call once, before any worker thread opens a client. */
int32_t bloodload_curl_load(void) {
    void *library = open_library();
    if (!library) return LOAD_MISSING;
    if (!bind(library, "curl_version_info", &curl.version_info)) return LOAD_FAILED;
    if (curl.version_info(0)->version_num < MIN_VERSION) return LOAD_TOO_OLD;

    bool bound = bind(library, "curl_global_init", &curl.global_init)
        && bind(library, "curl_easy_init", &curl.easy_init)
        && bind(library, "curl_easy_cleanup", &curl.easy_cleanup)
        && bind(library, "curl_easy_reset", &curl.easy_reset)
        && bind(library, "curl_easy_setopt", &curl.easy_setopt)
        && bind(library, "curl_easy_getinfo", &curl.easy_getinfo)
        && bind(library, "curl_multi_init", &curl.multi_init)
        && bind(library, "curl_multi_cleanup", &curl.multi_cleanup)
        && bind(library, "curl_multi_setopt", &curl.multi_setopt)
        && bind(library, "curl_multi_add_handle", &curl.multi_add)
        && bind(library, "curl_multi_remove_handle", &curl.multi_remove)
        && bind(library, "curl_multi_perform", &curl.multi_perform)
        && bind(library, "curl_multi_poll", &curl.multi_poll)
        && bind(library, "curl_multi_info_read", &curl.multi_info_read)
        && bind(library, "curl_slist_append", &curl.slist_append)
        && bind(library, "curl_slist_free_all", &curl.slist_free_all);
    if (!bound) return LOAD_FAILED;
    /* Some TLS backends write to a closed peer without MSG_NOSIGNAL. */
    signal(SIGPIPE, SIG_IGN);
    return curl.global_init(GLOBAL_ALL) == 0 ? LOAD_OK : LOAD_FAILED;
}

static size_t discard_body(char *data, size_t size, size_t count, void *context) {
    (void)data;
    (void)context;
    return size * count;
}

/* libcurl resends a request when a reused connection dies before replying. Only redirects may
   send again within one attempt. */
static int refuse_replay(void *context, char *remote, char *local, int remote_port, int local_port) {
    (void)remote;
    (void)local;
    (void)remote_port;
    (void)local_port;
    struct client *client = context;
    long redirects = 0;
    curl.easy_getinfo(client->easy, INFO_REDIRECT_COUNT, &redirects);
    client->sends++;
    return client->sends > redirects + 1;
}

static void stop(struct client *client) {
    if (client->active) curl.multi_remove(client->multi, client->easy);
    client->active = false;
}

static void free_lists(struct client *client) {
    curl.slist_free_all(client->headers);
    curl.slist_free_all(client->resolve);
    client->headers = NULL;
    client->resolve = NULL;
    curl.slist_free_all(client->proxy_headers);
    curl.slist_free_all(client->connect_to);
    client->proxy_headers = NULL;
    client->connect_to = NULL;
    free(client->response_headers);
    client->response_headers = NULL;
    client->response_length = 0;
}

/* Keeps the headers of the last response only, so redirects and 1xx replies drop out. */
static size_t collect_header(char *data, size_t size, size_t count, void *context) {
    struct client *client = context;
    size_t length = size * count;
    if (length >= 5 && memcmp(data, "HTTP/", 5) == 0) client->response_length = 0;
    if (client->response_length + length > HEADER_LIMIT) return 0;
    char *grown = realloc(client->response_headers, client->response_length + length + 1);
    if (!grown) return 0;
    memcpy(grown + client->response_length, data, length);
    client->response_headers = grown;
    client->response_length += length;
    return length;
}

static void **option_list(struct client *client, int32_t option) {
    switch (option) {
    case OPT_HTTPHEADER: return &client->headers;
    case OPT_PROXYHEADER: return &client->proxy_headers;
    case OPT_RESOLVE: return &client->resolve;
    case OPT_CONNECT_TO: return &client->connect_to;
    default: return NULL;
    }
}

void bloodload_curl_close(uint64_t handle) {
    struct client *client = (struct client *)(uintptr_t)handle;
    if (client->easy && client->multi) stop(client);
    if (client->easy) curl.easy_cleanup(client->easy);
    if (client->multi) curl.multi_cleanup(client->multi);
    free_lists(client);
    free(client);
}

uint64_t bloodload_curl_open(void) {
    struct client *client = calloc(1, sizeof *client);
    if (!client) return 0;
    client->easy = curl.easy_init();
    client->multi = curl.multi_init();
    if (!client->easy || !client->multi) {
        bloodload_curl_close((uintptr_t)client);
        return 0;
    }
    curl.multi_setopt(client->multi, MOPT_MAXCONNECTS, (long)IDLE_CONNECTIONS);
    return (uintptr_t)client;
}

/* Clears request options. Open connections stay in the multi handle. */
int32_t bloodload_curl_reset(uint64_t handle) {
    struct client *client = (struct client *)(uintptr_t)handle;
    stop(client);
    curl.easy_reset(client->easy);
    free_lists(client);
    client->sends = 0;
    int code = curl.easy_setopt(client->easy, OPT_NOSIGNAL, 1L);
    if (!code) code = curl.easy_setopt(client->easy, OPT_WRITEFUNCTION, discard_body);
    if (!code) code = curl.easy_setopt(client->easy, OPT_PREREQFUNCTION, refuse_replay);
    if (!code) code = curl.easy_setopt(client->easy, OPT_PREREQDATA, client);
    return code;
}

int32_t bloodload_curl_set_long(uint64_t handle, int32_t option, int64_t value) {
    struct client *client = (struct client *)(uintptr_t)handle;
    return curl.easy_setopt(client->easy, option, (long)value);
}

int32_t bloodload_curl_set_text(uint64_t handle, int32_t option, const uint8_t *text, size_t length) {
    struct client *client = (struct client *)(uintptr_t)handle;
    char *copy = calloc(1, length + 1);
    if (!copy) return CODE_OUT_OF_MEMORY;
    if (length) memcpy(copy, text, length);

    int code;
    void **list = option_list(client, option);
    if (list) {
        void *grown = curl.slist_append(*list, copy);
        if (grown) *list = grown;
        code = grown ? curl.easy_setopt(client->easy, option, grown) : CODE_OUT_OF_MEMORY;
    } else {
        code = curl.easy_setopt(client->easy, option, copy);
    }
    free(copy);
    return code;
}

int32_t bloodload_curl_set_body(uint64_t handle, const uint8_t *body, size_t length) {
    struct client *client = (struct client *)(uintptr_t)handle;
    int code = curl.easy_setopt(client->easy, OPT_POSTFIELDSIZE_LARGE, (int64_t)length);
    if (code) return code;
    return curl.easy_setopt(client->easy, OPT_COPYPOSTFIELDS, length ? (const char *)body : "");
}

int32_t bloodload_curl_keep_headers(uint64_t handle) {
    struct client *client = (struct client *)(uintptr_t)handle;
    int code = curl.easy_setopt(client->easy, OPT_HEADERDATA, client);
    return code ? code : curl.easy_setopt(client->easy, OPT_HEADERFUNCTION, collect_header);
}

/* Copies up to `capacity` bytes of the kept headers and returns their full length. */
uint64_t bloodload_curl_read_headers(uint64_t handle, uint8_t *out, size_t capacity) {
    struct client *client = (struct client *)(uintptr_t)handle;
    size_t length = client->response_length < capacity ? client->response_length : capacity;
    if (length) memcpy(out, client->response_headers, length);
    return client->response_length;
}

int32_t bloodload_curl_start(uint64_t handle) {
    struct client *client = (struct client *)(uintptr_t)handle;
    int code = curl.multi_add(client->multi, client->easy);
    client->active = code == 0;
    return code;
}

/* Returns the transfer's CURLcode once it finishes, or a negative POLL value. */
int32_t bloodload_curl_poll(uint64_t handle, int32_t wait_ms, int32_t *status, int32_t *dials, int64_t *bytes) {
    struct client *client = (struct client *)(uintptr_t)handle;
    for (int round = 0; round < 2; round++) {
        int running = 0;
        int queued = 0;
        if (curl.multi_perform(client->multi, &running)) return POLL_BROKEN;
        struct message *message = curl.multi_info_read(client->multi, &queued);
        if (message && message->kind == MSG_DONE) {
            int code = message->data.code;
            long value = 0;
            curl.easy_getinfo(client->easy, INFO_RESPONSE_CODE, &value);
            *status = (int32_t)value;
            value = 0;
            curl.easy_getinfo(client->easy, INFO_NUM_CONNECTS, &value);
            *dials = (int32_t)value;
            curl.easy_getinfo(client->easy, INFO_SIZE_DOWNLOAD, bytes);
            stop(client);
            return code;
        }
        if (round == 0 && curl.multi_poll(client->multi, NULL, 0, wait_ms, NULL)) return POLL_BROKEN;
    }
    return POLL_PENDING;
}

void bloodload_curl_cancel(uint64_t handle) {
    stop((struct client *)(uintptr_t)handle);
}
