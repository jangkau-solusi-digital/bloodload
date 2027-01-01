# Scenarios

A scenario is a TOML file that describes a request, how to send it, and the budgets it must meet.
Keep it in your repository and run it in CI to catch a change that makes an API slower.

`bloodload check <scenario.toml>` validates a scenario without network access.
`bloodload run <scenario.toml> [--report json]` validates and runs it.
Write one file for each endpoint you want to check on its own.

## Scenario fields

| Field | Meaning |
| --- | --- |
| `url` | Required HTTP or HTTPS URL. |
| `method` | `GET` by default, or `POST`. |
| `requests` | Measured attempts, from 1 to 10,000,000. Required unless the scenario has stages. |
| `concurrency` | Required maximum in-flight requests, from 1 to 240. |
| `arrival_rate` | Optional fixed arrivals per second, from 1 to 100,000. Omit for the closed-loop runner. |
| `max_workers` | Optional ceiling for on-demand worker growth. Requires `arrival_rate` or rate stages and must be between `concurrency` and 240. |
| `warmup` | Optional unmeasured attempts, from 0 to 10,000,000. Defaults to 0. |
| `deadline_ms` | Required deadline per attempt in milliseconds, from 1 to 3,600,000. |
| `p50_ms` | Optional median latency limit in milliseconds, from 1 to 3,600,000. |
| `p95_ms` | Required p95 limit in milliseconds, from 1 to 3,600,000. |
| `p99_ms` | Optional p99 limit in milliseconds, from 1 to 3,600,000. |
| `error_basis_points` | Required error-rate limit from 0 to 10,000. 500 is 5%. |
| `body` | Optional literal UTF-8 body for POST. |
| `headers` | Optional table of HTTP header names and string values. |
| `ordinal_header` | Optional header name for the zero-based index of each measured request. |

Unknown fields, malformed values, and headers managed by the transport are rejected.
The ordinal header is reserved for the runner when set and is absent during warmup. The seeded
fixture uses it to assign faults independent of the order requests reach the server.

## Stages

Use `[[stages]]` in place of `requests` to ramp the load. Every stage sets `duration_ms` and
either `arrival_rate` or `workers`, and all stages in a file use the same one. The ramp starts
from the top-level `arrival_rate`, or 0, for rates and from `concurrency` for workers.

```toml
arrival_rate = 20

[[stages]]
duration_ms = 5000
arrival_rate = 200

[[stages]]
duration_ms = 5000
arrival_rate = 200
```

Put stages after the top-level fields. See [examples/ramp.toml](../examples/ramp.toml) for a full
scenario and the [CLI reference](cli.md#ramp-the-load) for how ramps behave.

## Transport

Add a `[transport]` table to change how Bloodload connects. HTTPS URLs work without it. Apart from
`keep_alive`, these options need libcurl, as described in the
[CLI reference](cli.md#use-https-http2-and-proxies).

```toml
[transport]
http2 = true
cacert = "dev-ca.pem"
```

| Field | Type | Matching option |
| --- | --- | --- |
| `http2`, `h2c` | boolean | `--http2`, `--h2c` |
| `cacert`, `cert`, `key` | string | `--cacert`, `--cert`, `--key` |
| `insecure` | boolean | `--insecure` |
| `proxy` | string | `--proxy` |
| `proxy_headers` | array of strings | `--proxy-header` |
| `host` | string | `--host` |
| `resolve`, `connect_to` | array of strings | `--resolve`, `--connect-to` |
| `local_address`, `unix_socket` | string | `--local-address`, `--unix-socket` |
| `redirects` | integer | `--redirects` |
| `compressed` | boolean | `--compressed` |
| `keep_alive` | boolean, `true` by default | `--no-keepalive` turns it off |

## Setup steps

Use `[[setup]]` for ordered requests that run once before warmup. All setup URLs must use
the same origin as the measured URL. Setup responses must be 2xx. A failed request or
missing capture stops the scenario with exit status 2 and no metrics report.

```toml
[[setup]]
url = "http://127.0.0.1:8080/login"
method = "POST"
body_env = "BLOODLOAD_LOGIN_BODY"
capture_cookies = true

[setup.headers]
Content-Type = "application/json"

[setup.capture_headers]
Authorization = "X-Session-Token"
```

Set `BLOODLOAD_LOGIN_BODY` in the environment to the request body your login endpoint expects.
Without `body_env`, setup sends an empty body. Setup defaults to POST and a 2,000 ms deadline.
Set `method = "GET"` for a step without a body, or `deadline_ms` to change its deadline.
Over plain HTTP, use setup credentials only on loopback or a trusted test network.

In `capture_headers`, each key is an outgoing header and its value names the response
header to copy verbatim. Captures replace headers of the same name on subsequent setup
and measured requests. Enable `capture_cookies` on steps that set cookies. The cookie jar
applies domain, path, expiry, and Secure rules before forwarding cookies. Captured values
are omitted from output. The measured run reuses the setup result across workers.
See [examples/session.toml](../examples/session.toml) for login followed by a session check.

## Measurement and budgets

Fixed arrival rates schedule the measured count independently of request completion. See the
[CLI reference](cli.md#grow-workers-under-load) for worker growth and Prometheus.

The runner resolves the target before setup and dispatch. It completes all warmup attempts, keeps
reusable connections, and then dispatches the configured number of measured attempts. Each
worker handles one attempt at a time and drains the full response body. The per-attempt deadline
covers connection establishment through the final response byte. Requests are never retried, and
redirects are followed only when `redirects` allows them.

A fully received 2xx is a success. Other HTTP statuses, deadlines, and transport failures
count toward errors. Error rate divides errors by all measured attempts. Latency percentiles use nearest rank
over successful attempts from dispatch through full response receipt, using a monotonic clock.
A budget passes at equality. A run without successful samples fails every configured latency budget.

## JSON and exit status

`--report json` writes one object with `schema_version: 1`, total attempts, successes, errors,
timeouts, transport errors, HTTP status counts, and the number of successful latency samples.
The report includes scheduled and dropped counts, peak workers, p50, p95, and p99, their limits, and per-budget verdicts. Latency values are null
when no successful sample exists. Diagnostics go to stderr.

| Exit | Meaning |
| --- | --- |
| `0` | The scenario validated or all configured budgets passed. |
| `1` | The run completed and at least one budget failed. |
| `2` | Invalid input or a runner failure prevented completion. |
| `130` | The run was [stopped early](cli.md#stop-a-run-early) with Ctrl+C or SIGTERM. |
