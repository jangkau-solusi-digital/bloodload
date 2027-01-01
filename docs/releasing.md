# Releasing

A version tag builds, tests, and packages Bloodload on every supported platform, then leaves a
draft release for a maintainer to publish.

1. Set the new version in `apps/bloodload/package.blood`, `apps/bloodload/main.blood`, and
   `DEFAULT_VERSION` in `install.sh`. In `examples/pull-request.yml`, set `version`.
2. In `CHANGELOG.md`, move the entries under `Unreleased` to a heading such as
   `## [0.2.0] - 2027-02-01`, and update the links at the bottom.
3. Check that the versions agree. This prints the release notes.

   ```bash
   bash scripts/check-version.sh v0.2.0
   ```

4. Merge the change, then tag it.

   ```bash
   git tag -a v0.2.0 -m "Bloodload 0.2.0"
   git push origin v0.2.0
   ```

5. Wait for the [release workflow](../.github/workflows/release.yml). It stops if a version
   disagrees or a test fails on any platform.
6. Open the draft on the releases page. Install from one of its archives, run the
   [quick start](../README.md#quick-start), and publish it.

## Build an archive yourself

Build both binaries, then package and install them from a local mirror.

```bash
bash scripts/package-release.sh
bash tests/install.sh
```

## Check where an archive came from

Archives built while the repository is public carry a signed provenance attestation.

```bash
gh attestation verify bloodload-0.2.0-linux-x86_64.tar.gz --repo jangkau-solusi-digital/bloodload
```
