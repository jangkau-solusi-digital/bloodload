# Contributing to Bloodload

Bug reports, fixes, documentation, and test ideas are welcome. Everyone taking part follows the
[code of conduct](CODE_OF_CONDUCT.md).

Open an issue before you change the scenario format, the report format, or how requests are
scheduled. People's CI jobs depend on those. Small fixes can go straight to a pull request.

## Set up

You need Linux x86-64 or arm64, or macOS on Apple silicon.

1. Follow [Build from source](README.md#build-from-source). It installs the toolchain and puts
   both binaries in `dist/`.
2. Install `jq`, `curl`, and [Node.js](https://nodejs.org/). The command-line tests use them.

## Run the checks

CI runs these on every pull request.

```bash
blood --frozen check
blood --frozen lint
blood --frozen test
```

After you rebuild the binaries, run the tests that drive them.

```bash
bash tests/cli.sh
bash tests/tls.sh
bash tests/ramp.sh
```

| Test | Covers |
| --- | --- |
| `tests/cli.sh` | Scenarios, attacks, reports, Vegeta formats, interrupts, and Prometheus metrics |
| `tests/tls.sh` | HTTPS, HTTP/2, connection reuse, and transport options |
| `tests/ramp.sh` | Rate and worker ramps |
| `tests/install.sh` | The installer, after `scripts/package-release.sh` has built an archive |

Run `shellcheck install.sh scripts/*.sh tests/*.sh` if you changed a shell script.

## Find your way around

| Path | Contents |
| --- | --- |
| `apps/bloodload` | The command-line tool |
| `apps/fixture` | The test server used by the demo and the tests |
| `pkg/core`, `pkg/http`, `pkg/curl` | Statistics, the HTTP/1.1 transport, and the libcurl transport |
| `benchmarks` | The comparison with hey, Vegeta, and k6 |
| `web` | The project website |

[Architecture](docs/architecture.md) explains how the pieces work together.

To try a change by hand, start the test server and send it some traffic.

```bash
./dist/bloodload-fixture --port 8080
```

```bash
./dist/bloodload attack -n 1000 http://127.0.0.1:8080/healthz
```

## Open a pull request

- Use a Conventional Commit title for the pull request, such as `fix(cli): report timeouts`.
- Put Blood tests next to the code they cover. A change to scheduling, timing, or budgets needs a
  test that fails without it.
- Update `docs/` and the `Unreleased` section of the [changelog](CHANGELOG.md) when users will
  notice the change.
- Explain what changes for the user and why. The template asks for the rest.

Contributions are released under the project's [MIT license](LICENSE).

## Run CI locally

With [act](https://nektosact.com/) and Docker or Podman, run the Linux x86-64 job before you push.

```bash
act pull_request -W .github/workflows/ci.yml -j verify --matrix platform:linux-x86_64 \
  -P ubuntu-24.04=ghcr.io/catthehacker/ubuntu:act-24.04 \
  --container-architecture linux/amd64
```

## Report a problem

Use the [issue forms](https://github.com/jangkau-solusi-digital/bloodload/issues/new/choose).
Report security problems [privately](SECURITY.md).
