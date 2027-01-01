<div align="center">

![Bloodload](web/assets/banner.png)

**HTTP load testing for your terminal and your CI.**

[![CI](https://img.shields.io/github/actions/workflow/status/jangkau-solusi-digital/bloodload/ci.yml?branch=main&label=CI&logo=githubactions)](https://github.com/jangkau-solusi-digital/bloodload/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/jangkau-solusi-digital/bloodload?logo=github)](https://github.com/jangkau-solusi-digital/bloodload/releases/latest)
[![Written in Blood](https://img.shields.io/badge/Blood-0.0.28-b52237)](https://blood-lang.org/)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Quick start](#quick-start) | [Install](#install) | [Benchmarks](#benchmarks) | [Documentation](docs/README.md)

</div>

Bloodload sends HTTP traffic to a service and shows how fast it answers. Use it the way you use
[hey](https://github.com/rakyll/hey) or [Vegeta](https://github.com/tsenart/vegeta): one command,
one binary, a summary when it finishes. Give it a latency or error budget and it fails the CI job
when a change makes your API slower.

It is written in [Blood](https://blood-lang.org/). Version 0.1 is the first release, so expect some
rough edges, and check the [changelog](CHANGELOG.md) before you upgrade.

## Intro

https://github.com/user-attachments/assets/b96f20fa-44af-4288-b871-8be40ba2b079

[Download the 56-second intro](web/assets/intro.mp4).

## Quick start

[Install Bloodload](#install), then start the small test server that comes with it.

```bash
bloodload-fixture --port 8080
```

In a second terminal, send it 10,000 requests from 16 workers.

```bash
bloodload attack -n 10000 -c 16 http://127.0.0.1:8080/healthz
```

```text
bloodload
10000 requests, 10000 successful, 0 errors
175.535 ms elapsed | 56968 req/s | 0.0% errors
29.3 KiB received | 0 B sent
10000 scheduled | 0 dropped | 16 peak workers

Latency (successful requests)
  p50 0.234 ms   p95 0.479 ms   p99 0.688 ms
      <1 ms | ######################## 9960
     1-5 ms | # 40
    5-10 ms |  0
   10-50 ms |  0
  50-250 ms |  0
   >=250 ms |  0

Responses
  HTTP 200   10000
  Timeouts   0
  Transport  0
```

Test only systems you own or have permission to test.

## What you can do

### Hold a steady request rate

Closed-loop tools slow down when the server does, which hides the problem. With `--arrival-rate`,
Bloodload keeps to the schedule and reports every request it could not start.

```bash
bloodload attack --arrival-rate 500 -z 30s -c 16 --max-workers 64 http://127.0.0.1:8080/healthz
```

### Find the point where a service slows down

Ramp the load in stages and read the p95 for each one.

```bash
bloodload attack --rate-stage 30s:200 --rate-stage 30s:1000 --max-workers 64 \
  http://127.0.0.1:8080/healthz
```

### Fail a pull request that makes an API slower

Keep a scenario with its budgets in your repository.

```toml
url = "http://127.0.0.1:8080/healthz"
requests = 1000
concurrency = 8
deadline_ms = 1000
p95_ms = 50
error_basis_points = 100
```

```bash
bloodload run api.toml
```

Bloodload exits 1 when p95 goes over 50 ms or more than 1% of requests fail. Copy the
[GitHub Actions example](examples/pull-request.yml) to run it on every pull request.

### Keep the results

Record every request, then summarize the file, plot it as a web page, or hand it to Vegeta.

```bash
bloodload attack -n 10000 --report ndjson http://127.0.0.1:8080/healthz > results.ndjson
bloodload plot results.ndjson > latency.html
bloodload encode --to vegeta-json results.ndjson > vegeta.json
```

The [command-line guide](docs/cli.md) also covers HTTPS, HTTP/2, proxies, client certificates,
target lists, and live Prometheus metrics. [Scenarios](docs/scenarios.md) covers login steps.

## Install

The installer picks the release for your machine, checks its SHA-256 checksum, and puts the
binaries in `~/.local/bin`.

```bash
curl -fsSLo install-bloodload.sh https://raw.githubusercontent.com/jangkau-solusi-digital/bloodload/main/install.sh
bash install-bloodload.sh
```

| Platform | Status |
| --- | --- |
| Linux x86-64 | Supported |
| Linux arm64 | Experimental |
| macOS on Apple silicon | Experimental |
| Windows | Unavailable |

HTTPS, HTTP/2, and proxies need libcurl 7.80 or later. Recent macOS versions include it. On Debian and Ubuntu,
installing `curl` provides it. Plain HTTP needs nothing else.

Set `BLOODLOAD_INSTALL_DIR` to install somewhere else, or `BLOODLOAD_VERSION` to choose a version.

### Build from source

Install [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28) and
[mise](https://mise.jdx.dev/), which provides the right version of Clang. Then clone the repository
and run:

```bash
mise trust
mise install
BLOOD_CC="$(mise which clang)"
export BLOOD_CC
blood pkg fetch
mkdir -p dist
blood --frozen build --release bloodload.main -o dist/bloodload
blood --frozen build --release bloodload_fixture.main -o dist/bloodload-fixture
```

## Benchmarks

Bloodload sent 50,000 requests over four connections in 1.03 s. hey took 1.38 s, Vegeta 1.52 s, and k6
2.00 s. It also finished first with 50 workers, 4 KiB uploads, HTTPS, HTTP/2, and a server that is
sometimes slow or failing.

![Bar charts of the time Bloodload, hey, Vegeta, and k6 take to finish six workloads](docs/assets/benchmarks.svg)

These are medians of seven trials on one laptop, over loopback. Over a real network the differences
are smaller. The [benchmark page](benchmarks/README.md) has the method, the CPU and fixed-rate
results, and the raw data.

## How it compares

| | Bloodload | hey | Vegeta | k6 |
| --- | :---: | :---: | :---: | :---: |
| One-line load test | Yes | Yes | Yes | |
| Fixed arrival rate | Yes | | Yes | Yes |
| Ramps | Yes | | | Yes |
| Latency budgets that fail CI | Yes | | | Yes |
| Login steps before the test | Yes | | | Yes |
| Live Prometheus metrics | Yes | | Yes | Yes |
| Scripted user journeys | | | | Yes |
| Windows builds | | Yes | Yes | Yes |

Choose k6 when a test needs scripted users. If you use hey or Vegeta today, the
[migration guide](docs/comparison.md) maps each option and lists what Bloodload leaves out.

## Get involved

Read the [contribution guide](CONTRIBUTING.md) to set up a build, or [ask for help](SUPPORT.md).
Report security problems [privately](SECURITY.md).

## License

[MIT](LICENSE)
