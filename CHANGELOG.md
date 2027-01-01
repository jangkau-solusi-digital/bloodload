# Changelog

This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](https://semver.org/). Before 1.0, a minor release may change the scenario
or report format, and this file will say so.

## [Unreleased]

## [0.1.0]

First release.

### Added

- `bloodload attack` runs a load test from the command line with a fixed count, a duration, or a
  fixed arrival rate.
- `bloodload run` runs a TOML scenario and fails when p50, p95, p99, or the error rate exceeds
  its budget. Setup steps log in and capture cookies or headers first.
- Ramps change the arrival rate or the number of workers during a run.
- HTTPS, HTTP/2, proxies, client certificates, Unix sockets, and address overrides, through
  libcurl.
- Terminal summaries with histograms, JSON and NDJSON output, HDR percentiles, standalone HTML
  plots, and live Prometheus metrics.
- Reading and writing Vegeta results as JSON, CSV, and Gob.
- Ctrl+C stops sending, waits for active requests, and reports what finished.

[Unreleased]: https://github.com/jangkau-solusi-digital/bloodload/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/jangkau-solusi-digital/bloodload/releases/tag/v0.1.0
