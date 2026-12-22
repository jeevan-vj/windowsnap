#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset WINDOWSNAP_APP_STORE WINDOWSNAP_SPARKLE
baseline=scripts/strict-concurrency-baseline.tsv
work=.build/strict-concurrency
mkdir -p "$work"
scratch="$(mktemp -d "$work/build.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# A warm SwiftPM build can emit no diagnostics even when warnings remain.
echo "Building release with complete concurrency checking. See $work/build.log."
if ! swift build --package-path WindowSnap --scratch-path "$PWD/$scratch" \
    --manifest-cache none --no-color-diagnostics -c release \
    -Xswiftc -strict-concurrency=complete >"$work/build.log" 2>&1; then
  cat "$work/build.log" >&2
  exit 1
fi

# Count primary Swift diagnostics, not the compiler's echoed source lines.
awk -v prefix="$PWD/WindowSnap/" '
  /\.swift:[0-9]+:[0-9]+: warning: / {
    sub(/:[0-9]+:[0-9]+: warning:.*/, "")
    if (index($0, prefix) == 1) $0 = substr($0, length(prefix) + 1)
    counts[$0]++
  }
  END { for (file in counts) print file "\t" counts[file] }
' "$work/build.log" | LC_ALL=C sort > "$work/current.tsv"

awk -F '\t' '
  FILENAME == ARGV[1] { allowed[$1] = $2; ceiling += $2; next }
  {
    total += $2
    if ($2 > allowed[$1] + 0) {
      printf "%s: %d warnings, allowed %d\n", $1, $2, allowed[$1]
      failed = 1
    }
  }
  END {
    printf "Strict release: %d Swift warnings (baseline %d).\n", total, ceiling
    exit failed
  }
' "$baseline" "$work/current.tsv" || {
  awk '/\.swift:[0-9]+:[0-9]+: warning: /' "$work/build.log" >&2
  exit 1
}

if [[ "${1:-}" == --update ]]; then
  cp "$work/current.tsv" "$baseline"
elif ! cmp -s "$baseline" "$work/current.tsv"; then
  diff -u "$baseline" "$work/current.tsv" || true
  echo "Warnings dropped. Run make update-concurrency-baseline with Xcode 27.2 and include the lower counts." >&2
  exit 1
fi
