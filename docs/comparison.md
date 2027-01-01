# Coming from hey or Vegeta

Most hey and Vegeta options have a direct match in `bloodload attack`. This page lists each one
and what Bloodload leaves out.

## From hey

| hey | Bloodload |
| --- | --- |
| `-n`, `-c`, `-z`, `-q` | The same flags. The default is 10 workers, where hey uses 50. |
| `-m`, `-H`, `-A`, `-T`, `-d`, `-D`, `-a`, `-t` | The same flags. |
| `-o csv` | `--report ndjson`, then [`bloodload encode`](cli.md#save-report-and-plot) |
| `-x` | `--proxy` |
| `-h2` | `--http2` |
| `-host` | `--host` |
| `-disable-keepalive` | `--no-keepalive` |
| `-disable-compression` | The default. Use `--compressed` to ask for compression. |
| `-disable-redirects` | The default. Use `--redirects COUNT` to follow them. |
| `-cpus` | No match. Limit the process with `taskset` or a container. |

Two behaviors differ. hey accepts any HTTPS certificate, while Bloodload verifies them unless you
pass `--insecure`. hey rounds `-n` down to a multiple of `-c`, while Bloodload sends exactly `-n`.

## From Vegeta

### `vegeta attack`

| Vegeta | Bloodload |
| --- | --- |
| `-rate` | `--arrival-rate`, including forms such as `50/1m` |
| `-rate=0 -max-workers=N` | Leave out `--arrival-rate` and set `-c N` |
| `-duration` | `-z`, up to one hour |
| `-workers`, `-max-workers` | `-c`, `--max-workers`, up to 240 |
| `-targets`, `-format` | `--targets`, `--format` |
| `-header`, `-body`, `-timeout` | `-H`, `-D`, `-t` |
| `-http2`, `-h2c` | `--http2`, `--h2c` |
| `-root-certs`, `-cert`, `-key`, `-insecure` | `--cacert`, `--cert`, `--key`, `--insecure` |
| `-keepalive=false` | `--no-keepalive` |
| `-redirects` | `--redirects` |
| `-connect-to`, `-laddr`, `-unix-socket` | `--connect-to`, `--local-address`, `--unix-socket` |
| `-proxy-header` | `--proxy-header` |
| `-prometheus-addr` | `--prometheus-port`, on loopback only |
| `-output` | `--report ndjson > results.ndjson` |
| `-connections`, `-max-connections` | No match. Each worker holds one connection. |

### `vegeta report`, `plot`, and `encode`

| Vegeta | Bloodload |
| --- | --- |
| `report -type=text`, `json`, `hdrplot` | `report --report text`, `json`, `hdr` |
| `report -type='hist[0,1ms,10ms]'`, `-buckets` | `report --buckets 0,1ms,10ms` |
| `plot -title` | `plot --title` |
| `encode -to` | `encode --to` |

Bloodload also [reads and writes Vegeta's result files](cli.md#exchange-vegeta-results), so you can
switch one step of a pipeline at a time.

## What Bloodload does not do

- Run without an end. Every run has a request count or a duration of up to one hour.
- Use more than 240 workers, or send more than 10,000,000 requests in one run.
- Save response bodies or headers, as Vegeta's `-max-body` does.
- Send chunked request bodies, as Vegeta's `-chunked` does.
- Read targets while the attack runs, as Vegeta's `-lazy` does.
- Change DNS caching, resolvers, or TLS session tickets, as Vegeta's `-dns-ttl`, `-resolvers`, and
  `-session-tickets` do.
- Name an attack (`-name`), repeat a report on a timer (`-every`), or limit plotted points
  (`-threshold`).
- Write CPU or memory profiles, as both tools' `-profile` does.
