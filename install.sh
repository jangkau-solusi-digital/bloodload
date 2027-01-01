#!/usr/bin/env bash
# Install the Bloodload release binaries for this machine.
#
# Usage: bash install.sh
#
# Environment:
#   BLOODLOAD_VERSION      Release to install. Defaults to DEFAULT_VERSION below.
#   BLOODLOAD_INSTALL_DIR  Where the binaries go. Defaults to ~/.local/bin.
#   BLOODLOAD_BASE_URL     Directory URL of a release mirror. Defaults to GitHub Releases.
#
# Supports Linux x86-64, Linux arm64, and macOS arm64. Exits 1 when a download or its checksum
# fails, 2 on an unsupported platform or a bad version. Needs curl, tar, and sha256sum or shasum.
set -euo pipefail

readonly DEFAULT_VERSION=0.1.0
readonly RELEASES=https://github.com/jangkau-solusi-digital/bloodload/releases/download

detect_platform() {
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) printf 'linux-x86_64\n' ;;
    Linux-aarch64 | Linux-arm64) printf 'linux-arm64\n' ;;
    Darwin-arm64) printf 'macos-arm64\n' ;;
    *)
      printf 'No Bloodload release for %s %s. Build it from source instead.\n' \
        "$(uname -s)" "$(uname -m)" >&2
      return 2
      ;;
  esac
}

fetch() {
  local url=$1 destination=$2
  curl --fail --silent --show-error --location --retry 2 --output "$destination" "$url"
}

file_checksum() {
  local file=$1
  if command -v sha256sum > /dev/null; then
    sha256sum "$file" | cut -d ' ' -f 1
  else
    shasum -a 256 "$file" | cut -d ' ' -f 1
  fi
}

verify_checksum() {
  local archive_path=$1 checksum_path=$2
  local expected actual
  read -r expected _ < "$checksum_path"
  actual="$(file_checksum "$archive_path")"
  if [[ ! "$expected" =~ ^[0-9a-f]{64}$ || "$actual" != "$expected" ]]; then
    printf 'Checksum mismatch for %s\n' "${archive_path##*/}" >&2
    return 1
  fi
}

main() {
  local version=${BLOODLOAD_VERSION:-$DEFAULT_VERSION}
  local install_dir=${BLOODLOAD_INSTALL_DIR:-"$HOME/.local/bin"}
  if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Invalid Bloodload version: %s\n' "$version" >&2
    return 2
  fi
  local platform
  platform="$(detect_platform)"
  local package_name="bloodload-$version-$platform"
  local base_url=${BLOODLOAD_BASE_URL:-"$RELEASES/v$version"}

  scratch="$(mktemp -d)"
  trap 'rm -rf -- "${scratch:?}"' EXIT
  fetch "${base_url%/}/$package_name.tar.gz" "$scratch/$package_name.tar.gz"
  fetch "${base_url%/}/$package_name.tar.gz.sha256" "$scratch/checksum"
  verify_checksum "$scratch/$package_name.tar.gz" "$scratch/checksum"
  tar -xzf "$scratch/$package_name.tar.gz" -C "$scratch"

  mkdir -p -- "$install_dir"
  install -m 0755 "$scratch/$package_name/bloodload" "$scratch/$package_name/bloodload-fixture" \
    "$install_dir/"
  printf 'Installed Bloodload %s in %s\n' "$version" "$install_dir"
  case ":$PATH:" in
    *":$install_dir:"*) ;;
    *) printf 'Add %s to your PATH to run bloodload.\n' "$install_dir" ;;
  esac
}

main "$@"
