#!/usr/bin/env bash
# Package the built binaries for this machine's platform, with the docs, examples, and notices.
#
# Usage: bash scripts/package-release.sh
#
# Writes dist/bloodload-VERSION-PLATFORM.tar.gz and its .sha256 file. Exits 2 when the platform
# or version is not supported. Needs both release binaries in dist/, blood on PATH, GNU tar, and
# sha256sum.
set -euo pipefail

detect_platform() {
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) printf 'linux-x86_64\n' ;;
    Linux-aarch64) printf 'linux-arm64\n' ;;
    Darwin-arm64) printf 'macos-arm64\n' ;;
    *)
      printf 'No release platform for %s %s\n' "$(uname -s)" "$(uname -m)" >&2
      return 2
      ;;
  esac
}

read_version() {
  local version
  version="$(./dist/bloodload --version)"
  version="${version#bloodload }"
  if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Invalid release version: %s\n' "$version" >&2
    return 2
  fi
  printf '%s\n' "$version"
}

stage_files() {
  local package_dir=$1
  mkdir -p "$package_dir/notices"
  cp dist/bloodload dist/bloodload-fixture LICENSE README.md CHANGELOG.md "$package_dir/"
  cp -R docs examples "$package_dir/"

  local blood_binary toolchain_dir
  blood_binary="$(readlink -f "$(command -v blood)")"
  toolchain_dir="$(dirname "$blood_binary")"
  cp "$toolchain_dir/LICENSE" "$package_dir/notices/Blood-LICENSE"
  cp "$toolchain_dir/THIRD-PARTY-NOTICES.md" "$toolchain_dir/UNICODE-LICENSE.txt" "$package_dir/notices/"
}

write_archive() {
  local package_name=$1
  local tar_command=tar
  if command -v gtar > /dev/null; then
    tar_command=gtar
  fi
  "$tar_command" --create --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
    -C "$staging" "$package_name" | gzip -n > "dist/$package_name.tar.gz"
  (
    cd dist
    sha256sum "$package_name.tar.gz" > "$package_name.tar.gz.sha256"
  )
}

main() {
  local version platform
  version="$(read_version)"
  platform="$(detect_platform)"
  local package_name="bloodload-$version-$platform"

  staging="$(mktemp -d)"
  trap 'rm -rf -- "${staging:?}"' EXIT
  stage_files "$staging/$package_name"
  write_archive "$package_name"
  printf 'dist/%s.tar.gz\n' "$package_name"
}

main "$@"
