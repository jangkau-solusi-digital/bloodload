#!/usr/bin/env bash
# Install the packaged archive from a local mirror and check that a bad checksum is refused.
# Requires the archive from scripts/package-release.sh.
# Usage: bash tests/install.sh
set -euo pipefail

run_installer() {
  local mirror=$1 target=$2
  BLOODLOAD_BASE_URL="file://$mirror" BLOODLOAD_INSTALL_DIR="$target" bash install.sh
}

verify_install() {
  run_installer "$PWD/dist" "$scratch/bin dir" > "$scratch/installed"
  grep -Fq "Installed Bloodload" "$scratch/installed"
  test "$("$scratch/bin dir/bloodload" --version)" = "$(./dist/bloodload --version)"
  test -x "$scratch/bin dir/bloodload-fixture"
}

verify_bad_checksum() {
  mkdir "$scratch/mirror"
  cp dist/bloodload-*.tar.gz dist/bloodload-*.tar.gz.sha256 "$scratch/mirror/"
  for archive in "$scratch/mirror"/*.tar.gz; do
    printf 'tampered' >> "$archive"
  done
  local status=0
  run_installer "$scratch/mirror" "$scratch/refused" 2> "$scratch/refused.log" || status=$?
  test "$status" -eq 1
  grep -Fq 'Checksum mismatch' "$scratch/refused.log"
  test ! -e "$scratch/refused"
}

main() {
  scratch="$(mktemp -d)"
  trap 'rm -rf -- "${scratch:?}"' EXIT
  verify_install
  verify_bad_checksum
}

main "$@"
