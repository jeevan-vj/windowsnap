#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS_DIR="$ROOT_DIR/scripts"
failures=0

pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s\n' "$1" >&2; failures=$((failures + 1)); }

assert_contains() {
  local file="$1" pattern="$2" description="$3"
  if grep -Eq -- "$pattern" "$file"; then pass "$description"; else fail "$description"; fi
}

assert_not_contains() {
  local file="$1" pattern="$2" description="$3"
  if grep -Eq -- "$pattern" "$file"; then fail "$description"; else pass "$description"; fi
}

assert_executable() {
  local file="$1" description="$2"
  if [[ -x "$file" ]]; then pass "$description"; else fail "$description"; fi
}

workflow_run_blocks_contain() {
  local file="$1" pattern="$2"
  # Read all of awk's output. With pipefail, an early grep exit can turn a match into a SIGPIPE failure.
  awk '
    /^[[:space:]]+run:[[:space:]]*\|[[:space:]]*$/ {
      in_run = 1
      match($0, /^[[:space:]]*/)
      run_indent = RLENGTH
      next
    }
    in_run {
      if ($0 ~ /^[[:space:]]*$/) {
        print
        next
      }
      match($0, /^[[:space:]]*/)
      if (RLENGTH <= run_indent) {
        in_run = 0
        next
      }
      print
    }
  ' "$file" | grep -E -- "$pattern" > /dev/null
}

assert_workflow_run_not_contains() {
  local file="$1" pattern="$2" description="$3"
  if workflow_run_blocks_contain "$file" "$pattern"; then fail "$description"; else pass "$description"; fi
}

assert_publish_preflight_fails_with() {
  local repo="$1" expected="$2" description="$3"
  local output
  if output="$(cd "$repo" && env -u CODESIGN_ID -u NOTARY_PROFILE ./scripts/release.sh --publish 2>&1)"; then
    fail "$description"
  elif grep -Fq -- "$expected" <<<"$output"; then
    pass "$description"
  else
    printf 'Expected error containing: %s\nActual output:\n%s\n' "$expected" "$output" >&2
    fail "$description"
  fi
}

assert_executable "$SCRIPTS_DIR/release.sh" "canonical release command is executable"
assert_executable "$SCRIPTS_DIR/sign-nested-components.sh" "explicit nested signing helper exists"
assert_executable "$SCRIPTS_DIR/verify-release.sh" "release artifact verifier exists"
assert_executable "$SCRIPTS_DIR/resolve-developer-id.sh" "Developer ID resolver exists"

assert_not_contains "$SCRIPTS_DIR/release.sh" 'skip-notarize|SKIP_NOTARIZE' "production release cannot skip notarization"
assert_not_contains "$SCRIPTS_DIR/release.sh" 'codesign[^\n]*--deep|--deep[^\n]*codesign' "production release does not use codesign --deep"
assert_not_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'codesign[^\n]*--deep|--deep[^\n]*codesign' "notarization path does not use codesign --deep"
assert_not_contains "$SCRIPTS_DIR/build-universal-bundle.sh" '^[[:space:]]*--deep([[:space:]]|$)' "universal bundle signing does not use --deep"

assert_contains "$SCRIPTS_DIR/release.sh" 'Developer ID Application' "release requires a Developer ID Application identity"
assert_contains "$SCRIPTS_DIR/resolve-developer-id.sh" 'Developer ID Application' "signing fingerprints are restricted to Developer ID Application identities"
assert_contains "$SCRIPTS_DIR/release.sh" 'NOTARY_PROFILE' "release requires a Keychain notarization profile"
assert_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'sign-nested-components\.sh' "release signing stage explicitly signs nested code"
assert_contains "$SCRIPTS_DIR/release.sh" 'verify-release\.sh' "release delegates final artifact verification"
assert_contains "$SCRIPTS_DIR/release.sh" '--publish' "publishing is an explicit release action"

assert_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'notarytool submit' "app notarization uses notarytool"
assert_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'status:[[:space:]]*Accepted|--output-format[[:space:]]+json' "notarization acceptance is checked deterministically"
assert_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'stapler validate' "app stapling is validated"

assert_contains "$SCRIPTS_DIR/verify-release.sh" 'codesign --verify --strict --verbose=2' "app signature is verified strictly"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'lipo.*arm64' "arm64 architecture is required"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'lipo.*x86_64' "x86_64 architecture is required"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'lipo[[:space:]]+"\$executable"[[:space:]]+-verify_arch[[:space:]]+arm64' "arm64 verifier uses valid lipo argument order"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'lipo[[:space:]]+"\$executable"[[:space:]]+-verify_arch[[:space:]]+x86_64' "x86_64 verifier uses valid lipo argument order"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'spctl.*candidate' "Gatekeeper assesses the app"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'spctl.*DMG_PATH' "Gatekeeper assesses the DMG"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'stapler validate' "stapled tickets are validated"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'CFBundleShortVersionString' "artifact versions are compared"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'CFBundleVersion' "artifact build numbers are compared"
assert_not_contains "$SCRIPTS_DIR/verify-release.sh" 'grep -q.*Runtime Version|grep -q.*Timestamp=' "signature detail checks do not false-fail under pipefail"

assert_not_contains "$ROOT_DIR/WindowSnap.entitlements" 'system-extension\.install|application-groups' "default app signature excludes restricted extension entitlements"
assert_contains "$ROOT_DIR/WindowSnapVirtualCameraHost.entitlements" 'system-extension\.install' "virtual camera host keeps its system-extension entitlement"
assert_contains "$ROOT_DIR/WindowSnapVirtualCameraHost.entitlements" 'application-groups' "virtual camera host keeps its shared app group"
assert_contains "$SCRIPTS_DIR/build-universal-bundle.sh" 'WindowSnapVirtualCameraHost\.entitlements' "virtual camera bundles select host-specific entitlements"
assert_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'WindowSnapVirtualCameraHost\.entitlements' "notarization preserves host-specific entitlements when requested"
assert_contains "$SCRIPTS_DIR/build-universal-bundle.sh" 'WindowSnapVirtualCameraExtension\.entitlements' "bundle signing passes generated extension entitlements"
assert_contains "$SCRIPTS_DIR/sign-and-notarize.sh" 'WindowSnapVirtualCameraExtension\.entitlements' "notarization preserves generated extension entitlements"
assert_contains "$SCRIPTS_DIR/sign-nested-components.sh" 'WINDOWSNAP_ALLOW_DEVELOPMENT_ENTITLEMENTS' "source extension entitlements require an explicit development opt-in"

assert_contains "$SCRIPTS_DIR/build-adhoc-release.sh" 'local-only' "ad-hoc artifacts are isolated as local-only"
assert_not_contains "$SCRIPTS_DIR/build-adhoc-release.sh" 'GitHub Release|ready for GitHub|gh release' "ad-hoc artifacts are not presented as publishable"
assert_not_contains "$SCRIPTS_DIR/build-universal-bundle.sh" 'PlistBuddy[^\n]*"\$PLIST_SOURCE"' "bundle build never mutates the source Info.plist"
assert_contains "$SCRIPTS_DIR/build-virtual-camera-extension.sh" 'lipo.*-create' "virtual camera extension is built as a universal binary"

assert_not_contains "$ROOT_DIR/../README.md" 'xattr[[:space:]]+-d|Open Anyway|bypass Gatekeeper|isn.t notarized' "README does not instruct users to bypass Gatekeeper"
assert_contains "$ROOT_DIR/../DISTRIBUTION_GUIDE.md" 'scripts/release\.sh' "distribution guide names one canonical command"
assert_contains "$ROOT_DIR/../DISTRIBUTION_GUIDE.md" 'clean-machine|Clean-machine' "distribution guide includes a clean-machine smoke test"
assert_not_contains "$ROOT_DIR/../DISTRIBUTION_GUIDE.md" '--password[[:space:]]+"?[^[:space:]]+|APP_SPECIFIC_PASSWORD' "distribution guide never places notarization passwords in command arguments"
assert_contains "$ROOT_DIR/../DISTRIBUTION_GUIDE.md" 'interactive|prompt' "distribution guide uses interactive Keychain credential setup"
assert_contains "$ROOT_DIR/../DISTRIBUTION_GUIDE.md" 'immutable|tag protection' "distribution guide recommends immutable release tags"

WORKFLOW="$ROOT_DIR/../.github/workflows/release-macos.yml"
assert_not_contains "$WORKFLOW" 'notarize-dist\.sh|softprops/action-gh-release' "live workflow has no retired or duplicate release path"
assert_contains "$WORKFLOW" 'scripts/release\.sh[[:space:]]+--publish' "live workflow delegates publishing to the canonical release command"
assert_contains "$WORKFLOW" 'notarytool store-credentials' "live workflow creates the canonical notarytool Keychain profile"
assert_workflow_run_not_contains "$WORKFLOW" '\$\{\{[[:space:]]*(github\.event\.inputs\.tag|github\.ref)[[:space:]]*\}\}' "untrusted GitHub context is never interpolated directly into run scripts"
assert_contains "$WORKFLOW" 'REQUESTED_TAG:[[:space:]]*\$\{\{[[:space:]]*github\.event\.inputs\.tag[[:space:]]*\}\}' "manual tag input enters the shell only through an environment variable"
assert_contains "$WORKFLOW" 'TRIGGER_REF:[[:space:]]*\$\{\{[[:space:]]*github\.ref[[:space:]]*\}\}' "push ref enters the shell only through an environment variable"
assert_contains "$WORKFLOW" '\^v\[0-9\]\+\\\.\[0-9\]\+\\\.\[0-9\]\+\$' "workflow strictly validates release tags as vX.Y.Z"

source "$SCRIPTS_DIR/sparkle.sh"
fixture_key="$(printf '%043d=' 0)"
if [[ "$(sparkle_release_mode '' false)" == 0 && "$(sparkle_release_mode "$fixture_key" true)" == 1 ]]; then
  pass "Sparkle is opt-in with both configuration values"
else
  fail "Sparkle is opt-in with both configuration values"
fi
if sparkle_release_mode '' true 2>/dev/null || sparkle_release_mode "$fixture_key" false 2>/dev/null ||
   sparkle_release_mode malformed true 2>/dev/null || sparkle_release_mode "${fixture_key%0=}B=" true 2>/dev/null; then
  fail "Sparkle rejects missing counterparts and malformed public keys"
else
  pass "Sparkle rejects missing counterparts and malformed public keys"
fi
if WINDOWSNAP_SPARKLE=1 WINDOWSNAP_APP_STORE=0 sparkle_enabled &&
   ! WINDOWSNAP_SPARKLE=1 WINDOWSNAP_APP_STORE=1 sparkle_enabled &&
   ! WINDOWSNAP_SPARKLE=0 WINDOWSNAP_APP_STORE=0 sparkle_enabled; then
  pass "Sparkle packaging excludes default and App Store builds"
else
  fail "Sparkle packaging excludes default and App Store builds"
fi
if output="$(WINDOWSNAP_SPARKLE=1 WINDOWSNAP_APP_STORE=0 SPARKLE_PUBLIC_KEY=invalid ALLOW_ADHOC=1 \
    "$SCRIPTS_DIR/build-universal-bundle.sh" 2>&1)"; then
  fail "Sparkle bundle rejects malformed configuration before signing"
elif [[ "$output" == *'requires a base64'* ]]; then
  pass "Sparkle bundle rejects malformed configuration before signing"
else
  fail "Sparkle bundle rejects malformed configuration before signing"
fi
assert_contains "$WORKFLOW" 'vars.SPARKLE_PUBLIC_KEY' "workflow reads the public key from a repository variable"
assert_contains "$WORKFLOW" 'secrets.SPARKLE_PRIVATE_KEY != ' "configuration preflight receives only private key presence"
assert_contains "$WORKFLOW" 'WINDOWSNAP_SPARKLE:.*steps.sparkle.outputs.enabled' "workflow passes the validated mode to the release"
assert_contains "$WORKFLOW" 'generate-appcast.sh' "workflow signs the verified ZIP with the pinned tool"
assert_contains "$WORKFLOW" '\[\[ -s appcast.xml \]\]' "configured releases require an appcast in the verified inventory"
assert_contains "$SCRIPTS_DIR/generate-appcast.sh" 'verify-sparkle-signature.swift' "archive verification uses the embedded public key"
assert_contains "$SCRIPTS_DIR/verify-release.sh" 'verify_sparkle "\$candidate"' "app, ZIP and DMG all undergo Sparkle checks"
assert_contains "$SCRIPTS_DIR/sign-nested-components.sh" 'preserve-metadata=entitlements' "Sparkle downloader keeps its entitlements"
assert_not_contains "$SCRIPTS_DIR/sign-nested-components.sh" '--deep' "nested components use explicit signing"
assert_not_contains "$ROOT_DIR/WindowSnap/App/Info.plist" 'SUFeedURL|SUPublicEDKey' "the source plist has no updater configuration"

workflow_mutant="$(mktemp)"
cp "$WORKFLOW" "$workflow_mutant"
sed 's/tag="\$REQUESTED_TAG"/tag="${{ github.event.inputs.tag }}"/' "$WORKFLOW" > "$workflow_mutant"
if workflow_run_blocks_contain "$workflow_mutant" '\$\{\{[[:space:]]*github\.event\.inputs\.tag[[:space:]]*\}\}'; then
  pass "workflow injection mutation is detected by the policy test"
else
  fail "workflow injection mutation is detected by the policy test"
fi
rm -f "$workflow_mutant"

assert_contains "$SCRIPTS_DIR/release.sh" 'git .*status --porcelain' "publish requires a clean working tree"
assert_contains "$SCRIPTS_DIR/release.sh" 'git .*ls-remote' "publish verifies the release tag on origin"
assert_contains "$SCRIPTS_DIR/release.sh" '--verify-tag' "GitHub release creation refuses to invent a missing tag"
assert_contains "$SCRIPTS_DIR/release.sh" 'EXPECTED_RELEASE_COMMIT' "publish preserves the initially verified release commit"
assert_contains "$SCRIPTS_DIR/release.sh" 'revalidate_publish_source' "publish revalidates source provenance after building"
assert_contains "$SCRIPTS_DIR/release.sh" 'BASH_SOURCE\[0\].*\$0' "release functions can be sourced for behavioral tests without running the build"

preflight_tmp="$(mktemp -d)"
remote_repo="$preflight_tmp/remote.git"
work_repo="$preflight_tmp/work"
git init --bare "$remote_repo" >/dev/null
git init "$work_repo" >/dev/null
git -C "$work_repo" config user.name "WindowSnap Test"
git -C "$work_repo" config user.email "windowsnap-test@example.invalid"
mkdir -p "$work_repo/scripts"
cp "$SCRIPTS_DIR/release.sh" "$work_repo/scripts/release.sh"
chmod +x "$work_repo/scripts/release.sh"
printf '9.8.7\n' > "$work_repo/VERSION"
git -C "$work_repo" add VERSION scripts/release.sh
git -C "$work_repo" commit -m "release fixture" >/dev/null
release_commit="$(git -C "$work_repo" rev-parse HEAD)"
git -C "$work_repo" tag -a v9.8.7 -m "release fixture tag"
release_tag_object="$(git -C "$work_repo" rev-parse v9.8.7)"
git -C "$work_repo" remote add origin "$remote_repo"
git -C "$work_repo" push origin HEAD:refs/heads/main refs/tags/v9.8.7 >/dev/null

printf 'dirty\n' >> "$work_repo/untracked.txt"
assert_publish_preflight_fails_with "$work_repo" "clean working tree" "publish rejects untracked or modified files"
rm -f "$work_repo/untracked.txt"

printf '\n# tracked mutation\n' >> "$work_repo/scripts/release.sh"
assert_publish_preflight_fails_with "$work_repo" "clean working tree" "publish rejects a modified tracked file"
git -C "$work_repo" checkout -- scripts/release.sh

git --git-dir="$remote_repo" update-ref -d refs/tags/v9.8.7
assert_publish_preflight_fails_with "$work_repo" "Remote tag v9.8.7 does not exist" "publish rejects a missing remote release tag without network access"
git --git-dir="$remote_repo" update-ref refs/tags/v9.8.7 "$release_tag_object"
assert_publish_preflight_fails_with "$work_repo" "Set CODESIGN_ID" "publish accepts a clean checkout at the exact annotated remote tag commit"

git --git-dir="$remote_repo" update-ref refs/tags/v9.8.7 "$release_commit"
assert_publish_preflight_fails_with "$work_repo" "Set CODESIGN_ID" "publish accepts a lightweight remote tag at the exact HEAD commit"
git --git-dir="$remote_repo" update-ref refs/tags/v9.8.7 "$release_tag_object"

printf 'alternate\n' > "$work_repo/ALTERNATE"
git -C "$work_repo" add ALTERNATE
git -C "$work_repo" commit -m "alternate release commit" >/dev/null
alternate_commit="$(git -C "$work_repo" rev-parse HEAD)"
git -C "$work_repo" push origin HEAD:refs/heads/test-alternate >/dev/null
git -C "$work_repo" reset --hard "$release_commit" >/dev/null

mock_gh_log="$preflight_tmp/mock-gh.log"
run_mocked_publish() {
  local mutation="${1:-none}"
  (
    # shellcheck disable=SC1090
    source "$work_repo/scripts/release.sh"
    ROOT_DIR="$work_repo"
    VERSION="9.8.7"
    EXPECTED_RELEASE_COMMIT=""
    DRAFT=false
    PRODUCTION_DIR="$work_repo/dist/production"
    ZIP_NAME="WindowSnap-9.8.7-macOS-notarized.zip"
    DMG_NAME="WindowSnap-9.8.7-macOS-notarized.dmg"
    gh() { printf '%s\n' "$*" > "$mock_gh_log"; }

    validate_publish_source
    case "$mutation" in
      dirty) printf 'changed during build\n' > "$work_repo/build-mutation.txt" ;;
      head)
        printf 'head changed\n' > "$work_repo/HEAD-CHANGED"
        git -C "$work_repo" add HEAD-CHANGED
        git -C "$work_repo" commit -m "change head during build" >/dev/null
        ;;
      remote-delete) git --git-dir="$remote_repo" update-ref -d refs/tags/v9.8.7 ;;
      remote-move) git --git-dir="$remote_repo" update-ref refs/tags/v9.8.7 "$alternate_commit" ;;
    esac
    publish_verified_release
  )
}

if grep -Eq '^publish_verified_release\(\)' "$work_repo/scripts/release.sh" && \
    run_mocked_publish none && \
    grep -Eq '^release create v9\.8\.7 --verify-tag([[:space:]]|$)' "$mock_gh_log"; then
  pass "mocked GitHub publishing actually invokes release create with --verify-tag"
else
  fail "mocked GitHub publishing actually invokes release create with --verify-tag"
fi

rm -f "$mock_gh_log"
if output="$(run_mocked_publish dirty 2>&1)"; then
  fail "publish revalidation rejects a worktree changed during build"
elif grep -Fq "clean working tree" <<<"$output" && [[ ! -e "$mock_gh_log" ]]; then
  pass "publish revalidation rejects a worktree changed during build"
else
  fail "publish revalidation rejects a worktree changed during build"
fi
rm -f "$work_repo/build-mutation.txt" "$mock_gh_log"

if output="$(run_mocked_publish head 2>&1)"; then
  fail "publish revalidation rejects HEAD changed during build"
elif grep -Fq "HEAD changed during release" <<<"$output" && [[ ! -e "$mock_gh_log" ]]; then
  pass "publish revalidation rejects HEAD changed during build"
else
  fail "publish revalidation rejects HEAD changed during build"
fi
git -C "$work_repo" reset --hard "$release_commit" >/dev/null
rm -f "$mock_gh_log"

if output="$(run_mocked_publish remote-delete 2>&1)"; then
  fail "publish revalidation rejects a release tag deleted during build"
elif grep -Fq "does not exist" <<<"$output" && [[ ! -e "$mock_gh_log" ]]; then
  pass "publish revalidation rejects a release tag deleted during build"
else
  fail "publish revalidation rejects a release tag deleted during build"
fi
git --git-dir="$remote_repo" update-ref refs/tags/v9.8.7 "$release_tag_object"
rm -f "$mock_gh_log"

if output="$(run_mocked_publish remote-move 2>&1)"; then
  fail "publish revalidation rejects a release tag moved during build"
elif grep -Fq "Remote tag v9.8.7 changed during release" <<<"$output" && [[ ! -e "$mock_gh_log" ]]; then
  pass "publish revalidation rejects a release tag moved during build"
else
  fail "publish revalidation rejects a release tag moved during build"
fi
git --git-dir="$remote_repo" update-ref refs/tags/v9.8.7 "$release_tag_object"
rm -f "$mock_gh_log"

printf 'next\n' > "$work_repo/NEXT"
git -C "$work_repo" add NEXT
git -C "$work_repo" commit -m "commit after tag" >/dev/null
assert_publish_preflight_fails_with "$work_repo" "HEAD must exactly match remote tag v9.8.7" "publish rejects HEAD when it differs from the remote tag commit"
rm -rf "$preflight_tmp"

assert_not_contains "$ROOT_DIR/../README.md" 'scripts/(build_bundle|sign-and-notarize|distribute|package_dmg)\.sh|right-click method' "README contains no legacy distribution or Gatekeeper-bypass instructions"
assert_not_contains "$SCRIPTS_DIR/package_dmg.sh" 'hdiutil create|codesign.*continuing|NOTARIZE_DMG_STEPS' "legacy package_dmg route cannot create unverified artifacts"
assert_contains "$SCRIPTS_DIR/package_dmg.sh" 'release\.sh' "legacy package_dmg route delegates users to the canonical release"
assert_not_contains "$SCRIPTS_DIR/windowsnap.sh" 'distribute\.sh|package_dmg\.sh|build_bundle\.sh' "management console exposes no unsafe distribution routes"
assert_contains "$SCRIPTS_DIR/windowsnap.sh" 'release\.sh' "management console delegates production candidates to canonical release"
assert_contains "$SCRIPTS_DIR/windowsnap.sh" 'build-adhoc-release\.sh' "management console delegates local packages to local-only build"

if env -u CODESIGN_ID -u NOTARY_PROFILE "$SCRIPTS_DIR/release.sh" --skip-notarize >/dev/null 2>&1; then
  fail "removed skip-notarize option is rejected"
else
  pass "removed skip-notarize option is rejected"
fi

if env -u CODESIGN_ID -u NOTARY_PROFILE "$SCRIPTS_DIR/release.sh" >/dev/null 2>&1; then
  fail "production release fails before building without signing credentials"
else
  pass "production release fails before building without signing credentials"
fi

if (( failures > 0 )); then
  printf '\n%d release policy test(s) failed.\n' "$failures" >&2
  exit 1
fi

printf '\nAll release policy tests passed.\n'
