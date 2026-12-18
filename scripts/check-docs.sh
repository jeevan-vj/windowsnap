#!/usr/bin/env bash
# Guard against scratch-doc sprawl at the repo root and in docs/.
#
# Historical fix-logs, status snapshots, scratch test notes and superseded
# plans are the markdown that an agent burns tokens reading without payoff.
# This guard fails CI when such a file is committed, so they stay out of the
# tree. Living docs (README, PRODUCT, release notes, specs, runbooks) and
# everything under WindowSnap/docs/ are untouched.
#
# Run from anywhere; it resolves the repo root itself.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

# Banned filename globs, matched only at the repo root and the top level of
# docs/. Patterns target reliably-identifiable scratch artifacts; one-off
# narrative docs are left to review, not pattern-matched.
banned_globs=(
  'FIXES_APPLIED.md'
  '*_FIX.md'
  '*_STATUS.md'
  '*_SUMMARY.md'
  '*_PLAN.md'
  'test_*.md'
)

# Directories to police (top level only, no recursion into subdirs).
scoped_dirs=('.' 'docs')

offenders=()
for dir in "${scoped_dirs[@]}"; do
  for glob in "${banned_globs[@]}"; do
    # git ls-files so only tracked/staged files are checked, matching CI.
    while IFS= read -r file; do
      [[ -n "$file" ]] && offenders+=("$file")
    done < <(git ls-files --cached --others --exclude-standard -- "$dir/$glob" 2>/dev/null)
  done
done

if ((${#offenders[@]} > 0)); then
  printf 'Scratch-doc guard failed. Remove or relocate these files:\n' >&2
  printf '  %s\n' "${offenders[@]}" | sort -u >&2
  cat >&2 <<'EOF'

These names match disposable scratch patterns (fix-logs, status snapshots,
scratch test notes, superseded plans). Keep durable docs under
WindowSnap/docs/ or fold the content into README/release notes instead.
EOF
  exit 1
fi

echo "Scratch-doc guard passed: no banned markdown at repo root or docs/."
