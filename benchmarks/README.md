# Benchmarks

Bloodload finished every fixed-size workload first and kept the steadiest request rate. It
also used the least CPU in all but one: with HTTP/2, hey used slightly less.

![Bar charts of the time Bloodload, hey, Vegeta, and k6 take to finish six workloads](../docs/assets/benchmarks.svg)

## Time to finish

| Workload | Bloodload | hey | Vegeta | k6 |
| --- | ---: | ---: | ---: | ---: |
| 1 request | **6.7 ms** | 8.2 ms | 9.2 ms | 54.5 ms |
| 50,000 GET, 4 workers | **1.03 s** | 1.38 s | 1.52 s | 2.00 s |
| 50,000 GET, 50 workers | **0.48 s** | 0.60 s | 0.73 s | 0.94 s |
| 50,000 POST with 4 KiB, 4 workers | **1.15 s** | 1.67 s | 1.82 s | 2.58 s |
| 20,000 HTTPS GET, 4 workers | **0.51 s** | 0.62 s | 0.65 s | 0.91 s |
| 20,000 HTTP/2 GET, 4 workers | **0.77 s** | 1.01 s | 1.06 s | 1.02 s |
| 10,000 GET, 10% slow, 10% 503, 8 workers | **0.74 s** | 0.84 s | 0.78 s | 0.84 s |

These are median times for the whole command, including startup and printing the report.

## CPU time

A load generator competes with the service it tests when both share a machine, as they do in most
CI jobs. This is the CPU time each tool used across all cores.

| Workload | Bloodload | hey | Vegeta | k6 |
| --- | ---: | ---: | ---: | ---: |
| 50,000 GET, 4 workers | **2.27 s** | 3.70 s | 4.30 s | 6.53 s |
| 50,000 GET, 50 workers | **2.45 s** | 3.05 s | 4.13 s | 6.55 s |
| 50,000 POST with 4 KiB, 4 workers | **2.48 s** | 4.70 s | 5.53 s | 9.37 s |
| 20,000 HTTPS GET, 4 workers | **1.24 s** | 1.66 s | 1.80 s | 3.00 s |
| 20,000 HTTP/2 GET, 4 workers | 1.94 s | **1.86 s** | 2.22 s | 3.08 s |
| 10,000 GET, 10% slow, 10% 503, 8 workers | **0.42 s** | 0.78 s | 0.92 s | 1.34 s |

## Keeping a fixed rate

Each tool was asked for 2,000 requests per second for three seconds, with 16 workers.

| Tool | Requests received, of 6,000 | Worst 1% off schedule |
| --- | ---: | ---: |
| Bloodload | 6,000 | 0.06 ms |
| hey | 6,000 | 4.12 ms |
| Vegeta | 5,999 to 6,000 | 0.61 ms |
| k6 | 6,000 to 6,002 | 0.60 ms |

The server recorded when each request arrived. "Worst 1%" is how far the 99th percentile request was
from an evenly spaced schedule. hey has no overall rate, so each of its 16 workers was limited to
125 requests per second.

## How it was measured

- One laptop with an AMD Ryzen 5 5600U, running Linux. The server and the tool shared it.
- Seven trials per tool. The order of the tools changed every round, with a pause between trials.
- The target is a [small Go server](server/main.go), not Bloodload's own test server.
- After each trial, the server's own record had to match the workload: the number of requests, the
  protocol, and the bytes sent.
- The machine was in use. A trial was thrown away and repeated when other programs used more than
  10% of the CPU while it ran. The rule was the same for every tool, and `repeated` in the
  [raw data](measurements.json) counts how often it happened.

All four tools reused connections, skipped certificate checks, and followed no redirects.
Versions: Bloodload 0.1.0, hey 0.1.4, Vegeta 12.12.0, and k6 1.3.0.

## What this does not show

- Traffic crossed the loopback interface. Over a real network, the service and the network take most
  of the time, and the gap between tools shrinks.
- k6 runs a JavaScript function for every request. That costs time and buys scripting that the
  other tools do not have.
- Vegeta has no option for a fixed number of requests, so it read a target list of that length.
- The results come from one machine. Measure on yours before you rely on them.

## Repeat the measurements

You need Linux, Python 3, Go, and release builds in `dist/`. Put
[hey](https://github.com/rakyll/hey/releases/tag/v0.1.4),
[Vegeta](https://github.com/tsenart/vegeta/releases/tag/v12.12.0), and
[k6](https://github.com/grafana/k6/releases/tag/v1.3.0) on your `PATH`, and leave ports 18967 and
18968 free.

```bash
python3 benchmarks/compare.py
python3 benchmarks/chart.py
```

A full run takes about ten minutes on a quiet machine. To try one workload, add
`--workload get --trials 3 --output /tmp/measurements.json`.
