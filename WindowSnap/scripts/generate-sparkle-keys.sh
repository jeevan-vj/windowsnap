#!/usr/bin/env bash
set -euo pipefail

# Operator-only setup. Sparkle stores the private key in the login Keychain.
root="$(cd "$(dirname "$0")/.." && pwd)"
tool="$root/.build/artifacts/sparkle/Sparkle/bin/generate_keys"
if [[ ! -x "$tool" ]]; then
  echo 'Resolve Sparkle first: WINDOWSNAP_SPARKLE=1 swift package resolve (from WindowSnap/)' >&2
  exit 1
fi
exec "$tool" "$@"
