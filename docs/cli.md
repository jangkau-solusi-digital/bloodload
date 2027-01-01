# Command line

Use `bloodload attack` to test a URL without writing a scenario file. If you already use hey or
Vegeta, [find the matching options](comparison.md).

- [Send requests](#send-requests)
- [Read the output](#read-the-output)
- [Stop a run early](#stop-a-run-early)
- [Use a fixed arrival rate or several targets](#use-a-fixed-arrival-rate-or-several-targets)
- [Ramp the load](#ramp-the-load)
- [Grow workers under load](#grow-workers-under-load)
- [Save, report, and plot](#save-report-and-plot)
- [Exchange Vegeta results](#exchange-vegeta-results)
- [Use HTTPS, HTTP/2, and proxies](#use-https-http2-and-proxies)
- [Scrape live metrics](#scrape-live-metrics)

## Send requests

```bash
bloodload attack -n 1000 -c 16 http://127.0.0.1:8080/healthz
bloodload attack -z 10s -c 4 -q 20 http://127.0.0.1:8080/healthz
```

The first command sends 1,000 measured requests. The second runs for 10 seconds and caps each
worker at 20 requests per second. Duration stops dispatching new requests and allows in-flight
requests to finish within their timeouts.

| Option | Behavior |
| --- | --- |
| `-n`, `--requests` | Measured request count, from 1 to 10,000,000. Defaults to 200. |
| `-z`, `--duration` | Measurement time, up to one hour. Accepts whole milliseconds, seconds, or minutes. Use instead of `--requests`. |
| `-c`, `--concurrency` | Maximum simultaneous workers, from 1 to 240. Defaults to 10, or to 1 with `--worker-stage`. |
| `-q`, `--rate` | Optional per-worker rate cap, from 1 to 100,000 requests per second. |
| `-m`, `--method` | GET, HEAD, POST, PUT, PATCH, DELETE, or OPTIONS. Defaults to GET. |
| `-H`, `--header` | Repeatable `Name: value` header. Later values replace earlier values for the same name. |
| `-A`, `--accept` and `-T`, `--content-type` | Set the corresponding headers. `--header` can override either. |
| `-d`, `--body` and `-D`, `--body-file` | A literal UTF-8 body or a file read as bytes. Use one with a method that permits a body. |
| `-a`, `--basic-auth` | Basic auth in `USER:PASSWORD` form. Use on loopback or a trusted test network. |
| `-t`, `--timeout` | Whole-request timeout. Defaults to 20 seconds. |
| `--warmup` | Unmeasured requests, from 0 to 10,000,000. Defaults to zero. The rate cap applies to measured requests. |
| `--no-keepalive` | Open a new connection for each request. |
| `--p95-ms` and `--error-basis-points` | Optional CI budgets for p95 latency and error rate. |

A time without a unit means seconds. A duration run that reaches 10,000,000 requests stops early,
says so on stderr, and still reports its results. Use a [TOML scenario](scenarios.md) for ordered
setup or additional latency budgets.

## Read the output

For both `attack` and `run`, the human report shows throughput, p50/p95/p99, a latency
histogram, response counts, bytes received and sent, and any configured budget verdicts. Interactive progress shows
the current phase, completed requests, active requests, throughput, and errors on stderr.

- Use `--report json` for machine output on stdout.
  The report includes measured `elapsed_ns` and six successful-latency bucket counts, ordered
  by upper bounds of 1, 5, 10, 50, and 250 ms, then 250 ms and above.
  Unconfigured budget limits and verdicts are null.
- Use `--progress plain` for periodic stderr log lines or `--progress never` to suppress progress.
  Automatic progress requires a terminal and a human-readable report.
- Use `--ascii` for ASCII chart glyphs. Redirected summaries also use ASCII.
- Use `--color always` or `--color never` to override terminal detection. `NO_COLOR`
  disables color, including with `--color always`.

A completed direct test exits 0 unless a configured budget fails, which exits 1.
Configuration or incomplete runs exit 2. Without budgets, HTTP errors still appear
in the report and do not change the exit status.

## Stop a run early

Press Ctrl+C once to stop sending. Bloodload waits for the requests already in flight, then prints
the report for what finished and exits 130. Press Ctrl+C again to abandon those requests and exit
without a report. SIGTERM works the same way, so a CI timeout still leaves you with results.

In JSON, `interrupted` is `true` for a run that was stopped this way.

## Use a fixed arrival rate or several targets

Use `--arrival-rate` to schedule requests across the entire attack. Give a number per second, or a
number per unit such as `50/1m` for 50 a minute. The rate is
independent of request completion. The concurrency limit bounds active requests. A slot
waits for a worker until it is 10 ms late or the next slot is due, whichever comes later. After
that, Bloodload drops it and continues on the original schedule. The report shows scheduled, completed, and dropped counts.
With `-n`, the request count is the number of scheduled slots. With `-z`, Bloodload schedules
slots from the start up to, but excluding, the duration boundary. Drops are separate from
the HTTP error-rate budget.

```bash
printf 'GET http://127.0.0.1:8080/healthz\nGET http://127.0.0.1:8080/fault\n' |
  bloodload attack --targets - -z 3s -c 8 --arrival-rate 100 --report ndjson |
  tee results.ndjson
```

Use `--targets path` for a file or `--targets -` for stdin, in place of a positional URL.
Targets are cycled in file order by scheduled slot. HTTP target files contain `METHOD URL`
lines with optional `Name: value` headers and one `@body-file` line per target.
Use `--format json` for one Vegeta-style target object per line, with `method`, `url`,
optional base64 `body`, and optional `header` mapping names to arrays of values.
Per-target headers and bodies override shared defaults. Global headers and credentials
can reach every target unless replaced on the individual target.

## Ramp the load

Add stages to change the load during a run and see where the service starts to slow down.
Each stage moves in a straight line from the previous level to its target. Repeat the option
for each stage, in order.

| Option | Ramps | Starts from |
| --- | --- | --- |
| `--rate-stage DURATION:RATE` | Requests per second across all workers, up to 100,000 | `--arrival-rate`, or 0 |
| `--worker-stage DURATION:WORKERS` | Simultaneous workers, up to 240 | `--concurrency`, or 1 |

```bash
bloodload attack --rate-stage 30s:200 --rate-stage 1m:200 --rate-stage 10s:0 \
  -c 4 --max-workers 32 http://127.0.0.1:8080/healthz
```

Use `--rate-stage` to hold a request rate no matter how slowly the service responds. A slot that
no worker can start is dropped, so allow growth with `--max-workers`. Use `--worker-stage` to
model a changing number of clients that each wait for a response before sending again. Add `--rate`
to cap each of those workers.

- A duration of `0` jumps to the target. Repeat a target to hold it.
- Stages set the run's length, up to one hour in total, and replace `--requests` and `--duration`.
- A worker that ramps down finishes its current request and closes its connection.
  It opens a new one if it ramps up again.
- Warmup runs before the first stage, using only the starting workers in a worker ramp.

The report adds a line per stage. A rate stage that falls behind shows its dropped slots.

```text
Stages
  1  0 to 200 req/s over 1.0 s | 100 requests | p95 0.171 ms | 0 errors
  2  200 to 200 req/s over 1.0 s | 200 requests | p95 0.242 ms | 0 errors
```

With `--report json`, `stages` holds the same results with p50 and p99, and `stage_unit` is
`req/s` or `workers`. Budgets apply to the whole run.

## Grow workers under load

With a fixed arrival rate, set `--max-workers` higher than `--concurrency` to grow the pool
on demand. Bloodload starts the initial workers before warmup and starts another worker only
when an arrival finds every current worker busy. Workers stay available until the attack drains.
An arrival is dropped if the pool is already at its ceiling.

```bash
bloodload attack -c 2 --max-workers 16 --arrival-rate 100 -z 15s \
  http://127.0.0.1:8080/healthz
```

The report includes the peak worker count. The ceiling is 240 workers. This feature scales
workers within a fixed or [ramped](#ramp-the-load) arrival rate.

## Save, report, and plot

`--report ndjson` writes one completed attempt per line, followed by a final summary.
Each attempt includes its sequence, zero-based target index, start offset, elapsed
nanoseconds, HTTP status, timeout flag, timestamp, method, and URL. Status 0 indicates a transport failure
or timeout. Results are emitted in completion order. Dropped slots appear in the
summary and have no attempt record.

```bash
bloodload report results.ndjson
bloodload report --report json results.ndjson
bloodload encode --to csv results.ndjson > results.csv
bloodload plot results.ndjson > latency.html
```

Pass a file, or omit it to read stdin. `report` returns the recorded budget exit status.
`plot` writes a standalone HTML chart of successful latency over time. Set its heading with
`--title`.
`encode --to ndjson` preserves the final summary. CSV contains request records only.

To choose the histogram's bounds, pass them to `report --buckets`. A latency equal to a bound
counts in the bucket above it.

```bash
bloodload report --buckets 0,1ms,10ms,100ms results.ndjson
```

Use `report --report hdr` to print percentiles in the layout
[HdrHistogram plotters](https://hdrhistogram.github.io/HdrHistogram/plotFiles.html) read.

## Exchange Vegeta results

Use `--from-format vegeta-json`, `vegeta-csv`, or `vegeta-gob` with `report`, `plot`,
and `encode`. Use the same names with `encode --to` to export.

```bash
bloodload report --from-format vegeta-gob results.gob
bloodload plot --from-format vegeta-json results.json > latency.html
bloodload encode --to vegeta-json results.ndjson > results.json
bloodload encode --to vegeta-gob results.ndjson > results.gob
```

Vegeta JSON is newline-delimited and works with files and stdin. CSV and Gob use the
`vegeta` executable on PATH and require a file for input. Imported runs are summarized
with Bloodload's 2xx success rule. Vegeta formats carry completed attempts, so Bloodload
budgets and dropped arrivals are lost on export. Bloodload attacks record the URL,
including its query string, and byte counts. They omit response bodies and headers.
Imported Vegeta results retain these fields through Bloodload NDJSON re-encoding.

## Use HTTPS, HTTP/2, and proxies

Plain HTTP runs use Bloodload's own HTTP/1.1 transport. HTTPS URLs and the options below use
libcurl inside the Bloodload process. In a scenario, set them in the
[`[transport]` table](scenarios.md#transport).

Each worker keeps its connections open between requests on both paths. The first request on
a connection includes the TCP and TLS handshakes in its latency, so add `--warmup` to measure
only established connections. Pass `--no-keepalive` to open a connection, with a full TLS
handshake, for every request.

If a server drops a reused connection before replying, the attempt counts as a transport error.
Bloodload does not resend it.

The libcurl path needs libcurl 7.80 or later, loaded as `libcurl.so.4`. On Debian and Ubuntu,
installing the `curl` package provides it. Runs that stay on the native path do not need libcurl.

| Option | Behavior |
| --- | --- |
| `--http2` | Request HTTP/2 negotiation. HTTP/1.1 fallback is possible. |
| `--h2c` | Use cleartext HTTP/2 with prior knowledge. |
| `--cacert FILE` | Verify the server against a supplied CA bundle. HTTPS verifies certificates by default. |
| `--insecure` | Accept any server certificate. |
| `--cert FILE`, `--key FILE` | Present a client certificate and optional separate private key. |
| `--proxy URL` | Route through an explicit proxy. Environment proxy settings are ignored. |
| `--resolve HOST:PORT:ADDRESS` | Override name resolution for a host and port. Repeat for multiple hosts. |
| `--connect-to HOST:PORT:CONNECT_HOST:PORT` | Connect somewhere else for a host and port. Repeat for multiple hosts. |
| `--host HOST` | Send a different Host header. |
| `--local-address IP` | Send from a local IP address. |
| `--proxy-header 'Name: value'` | Send a header to the proxy only. Repeat for more. |
| `--unix-socket PATH` | Connect through a local Unix socket. |
| `--redirects COUNT` | Follow up to 20 redirects on GET or HEAD without custom headers or a client certificate. HTTPS redirects stay on HTTPS. |
| `--compressed` | Request and decode compressed responses. |

```bash
bloodload attack -n 100 -c 8 --http2 --cacert dev-ca.pem https://localhost:8443/healthz
```

## Scrape live metrics

Pass `--prometheus-port 9464` to `attack` or `run` to serve metrics at
`http://127.0.0.1:9464/metrics` during the run. Use port `0` to pick a free port.
Bloodload prints the address to stderr and closes the listener when the run exits.

The endpoint exposes started and completed requests, errors, timeouts, dropped arrivals,
worker count, in-flight requests, and a histogram of successful request latency in seconds.
It binds to loopback. Point a Prometheus process on the same machine at the printed address.

```yaml
scrape_configs:
  - job_name: bloodload
    scrape_interval: 1s
    static_configs:
      - targets: ['127.0.0.1:9464']
```
