#!/usr/bin/env bash
set -euo pipefail

tool="${1:?Specify swiftformat or swiftlint}"
shift
case "$tool" in
  swiftformat)
    repo=nicklockwood/SwiftFormat
    version=0.64.8
    archive=swiftformat.zip
    sha=0e72c4bbd35c795723fcb1d9baf672eecac1a9569fed1bd8afc2f79f0c0ce67b
    ;;
  swiftlint)
    repo=realm/SwiftLint
    version=0.65.1
    archive=portable_swiftlint.zip
    sha=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
    ;;
  *) echo "Unknown Swift tool: $tool" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
cache=".build/tools/${repo##*/}-$version"
mkdir -p "$cache"
tmp="$(mktemp -d "$cache/run.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# Cache only official archives. Verify the bytes again on every cache hit.
if [[ -f "$cache/$archive" ]]; then
  cp "$cache/$archive" "$tmp/$archive"
else
  curl -fsSL --proto '=https' --retry 3 \
    "https://github.com/$repo/releases/download/$version/$archive" -o "$tmp/$archive"
fi
if ! printf '%s  %s\n' "$sha" "$tmp/$archive" | shasum -a 256 -c --status; then
  echo "$tool $version checksum mismatch. Clear $cache and retry." >&2
  exit 1
fi
unzip -q "$tmp/$archive" "$tool" -d "$tmp"
mv -f "$tmp/$archive" "$cache/$archive"
"$tmp/$tool" "$@"
