#!/usr/bin/env bash
# Check that a release tag matches the version in the source, the installer, and the changelog.
#
# Usage: bash scripts/check-version.sh v0.1.0
#
# Prints the changelog section for the release, for use as release notes. Exits 1 when a file
# names another version, 2 when the tag is not vMAJOR.MINOR.PATCH.
set -euo pipefail

expect_text() {
  local file=$1 text=$2
  if ! grep -Fq -- "$text" "$file"; then
    printf '%s does not contain: %s\n' "$file" "$text" >&2
    return 1
  fi
}

# Prints the lines between this version's heading and the next one.
print_release_notes() {
  local version=$1
  awk -v heading="## [$version]" '
    index($0, heading) == 1 { found = 1; next }
    found && (/^## / || /^\[/) { exit }
    found { print }
  ' CHANGELOG.md
}

main() {
  local tag=${1:-}
  if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'usage: check-version.sh vMAJOR.MINOR.PATCH\n' >&2
    return 2
  fi
  local version=${tag#v}
  expect_text apps/bloodload/package.blood "version: \"$version\""
  expect_text apps/bloodload/main.blood "bloodload $version"
  expect_text install.sh "DEFAULT_VERSION=$version"
  expect_text CHANGELOG.md "## [$version]"
  print_release_notes "$version"
}

main "$@"
