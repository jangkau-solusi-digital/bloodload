#!/usr/bin/env bash
# Install the pinned Blood and Clang toolchain on a GitHub Actions runner.
#
# Usage: bash scripts/install-toolchain.sh
#
# Supports Linux x86-64, Linux arm64, and macOS arm64. Adds Blood to GITHUB_PATH and sets
# BLOOD_CC in GITHUB_ENV. Exits 2 on any other platform.
# Needs curl, tar with xz support, and sha256sum.
set -euo pipefail

readonly BLOOD_VERSION=0.0.28
readonly MISE_VERSION=2026.12.16

select_archives() {
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)
      blood_platform=linux-x86_64
      blood_checksum=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b
      mise_platform=linux-x64
      mise_checksum=f3830b2dfbab0b7cf2c8272c7c3ab1ba0978e6fee0e23d34f674dd903b7fd4bf
      ;;
    Linux-aarch64)
      blood_platform=linux-arm64
      blood_checksum=657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce
      mise_platform=linux-arm64
      mise_checksum=d0a22afb7d2be72cbdeb796dfe5de92c41a8d2515d37fcfeea45e7a85c6ed29a
      ;;
    Darwin-arm64)
      blood_platform=macos-arm64
      blood_checksum=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1
      mise_platform=macos-arm64
      mise_checksum=0c1d488f8868b22feb41f5e246402d6c6286ed660af0eb9b3d09903016027980
      ;;
    *)
      printf 'No pinned toolchain for %s %s\n' "$(uname -s)" "$(uname -m)" >&2
      return 2
      ;;
  esac
}

download() {
  local url=$1 checksum=$2 destination=$3
  curl --fail --silent --show-error --location --retry 3 --output "$destination" "$url"
  printf '%s  %s\n' "$checksum" "$destination" | sha256sum --check
}

install_blood() {
  local install_dir=$1 archive="blood-$BLOOD_VERSION-$blood_platform.tar.gz"
  download "https://github.com/anomalyco/blood/releases/download/v$BLOOD_VERSION/$archive" \
    "$blood_checksum" "$install_dir/$archive"
  tar -xzf "$install_dir/$archive" -C "$install_dir"
  rm -- "${install_dir:?}/${archive:?}"
  printf '%s\n' "$install_dir" >> "$GITHUB_PATH"
}

install_clang() {
  local install_dir=$1 archive="mise-v$MISE_VERSION-$mise_platform.tar.xz"
  download "https://github.com/jdx/mise/releases/download/v$MISE_VERSION/$archive" \
    "$mise_checksum" "$install_dir/$archive"
  tar -xJf "$install_dir/$archive" -C "$install_dir" --strip-components=2 mise/bin/mise
  rm -- "${install_dir:?}/${archive:?}"

  "$install_dir/mise" trust
  "$install_dir/mise" install clang
  local clang
  clang="$("$install_dir/mise" which clang)"
  printf 'BLOOD_CC=%s\n' "$clang" >> "$GITHUB_ENV"
}

main() {
  local install_dir=$RUNNER_TEMP/blood-toolchain
  export MISE_CACHE_DIR=$RUNNER_TEMP/mise-cache
  mkdir -p "$install_dir"
  select_archives
  install_blood "$install_dir"
  install_clang "$install_dir"
}

main "$@"
