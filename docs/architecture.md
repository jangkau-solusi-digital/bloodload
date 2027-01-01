# Architecture

This page is for people changing Bloodload. It is a Blood workspace pinned to one toolchain and
dependency lockfile.

| Member | Responsibility |
| --- | --- |
| `apps/bloodload` | Parse and validate TOML, resolve the target, schedule the workers, and render reports. |
| `pkg/core` | Compute latency statistics from measured outcomes. |
| `pkg/http` | Drive one HTTP/1.1 connection pool per worker. |
| `pkg/curl` | Drive one libcurl client per worker for HTTPS, HTTP/2, and the other transport options. |
| `apps/fixture` | Serve loopback health and seeded fault responses for the demo and tests. |

Each worker opens its transport before warmup. A barrier keeps measured requests from starting
until every worker finishes warmup. Both phases claim request slots from shared counters. A
worker reuses its connection across attempts, while the measured counter gives each request
a stable ordinal regardless of which worker claims it.

The workers run as tasks while the main thread waits for signals. The first Ctrl+C sets a flag that
workers read before they claim another slot. The second cancels the requests in flight.

Ramps are lists of linear stages. A rate ramp computes each slot's due time from the area under
the rate curve, so the schedule never depends on when earlier requests finished. A worker ramp
parks each worker outside its active periods.

The transport uses Blood's reactor core directly because the higher-level client can replay
requests after a stale pooled connection drops. The reactor adapter submits each request once,
consumes the whole body, and aborts a failed or cancelled body before the worker continues.

`pkg/curl` holds the workspace's only C code, a shim that loads libcurl when a run first needs it.
Release binaries therefore link only libc. libcurl also replays requests after a stale connection
drops. The shim refuses any send beyond the first, except one for each redirect followed.
