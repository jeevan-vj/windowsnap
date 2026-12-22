#!/usr/bin/env bash
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

APP_PATH="${1:-}"
ZIP_PATH="${2:-}"
DMG_PATH="${3:-}"
EXPECTED_VERSION="${4:-}"
EXPECTED_BUILD="${5:-}"

[[ -d "$APP_PATH" ]] || die "App bundle missing: $APP_PATH"
[[ -f "$ZIP_PATH" ]] || die "ZIP missing: $ZIP_PATH"
[[ -f "$DMG_PATH" ]] || die "DMG missing: $DMG_PATH"
[[ -n "$EXPECTED_VERSION" && -n "$EXPECTED_BUILD" ]] || die "Expected version and build are required"

source "$(dirname "$0")/sparkle.sh"

verify_sparkle() {
  local app="$1" label="$2" plist framework executable arch linked runpaths team component details binary
  plist="$app/Contents/Info.plist"
  framework="$app/Contents/Frameworks/Sparkle.framework"
  executable="$app/Contents/MacOS/WindowSnap"
  for arch in arm64 x86_64; do
    linked="$(otool -arch "$arch" -L "$executable")"
    if sparkle_enabled; then
      [[ "$linked" == *'@rpath/Sparkle.framework/Versions/B/Sparkle '* ]] || die "$label lacks Sparkle linkage ($arch)"
      runpaths="$(otool -arch "$arch" -l "$executable" | awk '$1 == "cmd" {rpath = ($2 == "LC_RPATH")} rpath && $1 == "path" {print $2}')"
      grep -Fx '@executable_path/../Frameworks' <<< "$runpaths" >/dev/null || die "$label lacks the Frameworks runpath ($arch)"
    else
      [[ "$linked" != *Sparkle.framework/* ]] || die "$label unexpectedly links Sparkle ($arch)"
    fi
  done

  if ! sparkle_enabled; then
    [[ ! -e "$framework" && ! -L "$framework" ]] || die "$label unexpectedly embeds Sparkle"
    if plutil -extract SUFeedURL raw "$plist" >/dev/null 2>&1 || plutil -extract SUPublicEDKey raw "$plist" >/dev/null 2>&1; then
      die "$label unexpectedly configures Sparkle"
    fi
    return 0
  fi

  valid_sparkle_public_key "${SPARKLE_PUBLIC_KEY:-}" || die 'Invalid SPARKLE_PUBLIC_KEY'
  [[ "$(plutil -extract SUFeedURL raw "$plist")" == "$SPARKLE_FEED_URL" ]] || die "$label has the wrong Sparkle feed"
  [[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$SPARKLE_PUBLIC_KEY" ]] || die "$label has the wrong Sparkle key"
  [[ -x "$framework/Sparkle" && -x "$framework/Versions/B/Sparkle" ]] || die "$label lacks Sparkle.framework"
  team="$(codesign -dv --verbose=4 "$app" 2>&1 | awk -F= '/^TeamIdentifier=/ {print $2}')"
  [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || die "$label lacks a signing team"
  for component in "${SPARKLE_COMPONENTS[@]}" .; do
    local path="$framework/$component"
    if [[ "$component" == . ]]; then path="$framework"; fi
    codesign --verify --strict --verbose=2 "$path"
    details="$(codesign -dv --verbose=4 "$path" 2>&1)"
    grep -Fx "TeamIdentifier=$team" <<< "$details" >/dev/null || die "$label: signing team mismatch in $path"
    [[ "$details" == *Timestamp=* && "$details" == *runtime* ]] || die "$label: invalid runtime or timestamp in $path"
    binary="$(awk '/^Executable=/ {sub(/^Executable=/, ""); print}' <<< "$details")"
    lipo "$binary" -verify_arch arm64 || die "$label: $path lacks arm64"
    lipo "$binary" -verify_arch x86_64 || die "$label: $path lacks x86_64"
  done
}

verify_app() {
  local candidate="$1" label="$2" executable architectures version build
  executable="$candidate/Contents/MacOS/WindowSnap"
  [[ -x "$executable" ]] || die "$label executable is missing"
  architectures="$(/usr/bin/lipo -archs "$executable")"
  /usr/bin/lipo "$executable" -verify_arch arm64 || die "$label lacks arm64 ($architectures)"
  /usr/bin/lipo "$executable" -verify_arch x86_64 || die "$label lacks x86_64 ($architectures)"
  /usr/bin/codesign --verify --strict --verbose=2 "$candidate"
  /usr/bin/codesign -d --verbose=4 "$candidate" 2>&1 | grep 'Runtime Version' >/dev/null || die "$label lacks Hardened Runtime"
  /usr/bin/codesign -d --verbose=4 "$candidate" 2>&1 | grep 'Timestamp=' >/dev/null || die "$label lacks a secure timestamp"
  verify_sparkle "$candidate" "$label"
  /usr/bin/xcrun stapler validate "$candidate"
  /usr/sbin/spctl -a -t execute -vv "$candidate"
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$candidate/Contents/Info.plist")"
  build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$candidate/Contents/Info.plist")"
  [[ "$version" == "$EXPECTED_VERSION" ]] || die "$label version $version != $EXPECTED_VERSION"
  [[ "$build" == "$EXPECTED_BUILD" ]] || die "$label build $build != $EXPECTED_BUILD"
}

tmp_dir="$(mktemp -d -t windowsnap-release-verify.XXXXXX)"
mount_dir="$tmp_dir/dmg"
mounted=false
cleanup() {
  if [[ "$mounted" == true ]]; then /usr/bin/hdiutil detach "$mount_dir" -quiet || true; fi
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

verify_app "$APP_PATH" "staged app"

mkdir -p "$tmp_dir/zip"
/usr/bin/ditto -x -k "$ZIP_PATH" "$tmp_dir/zip"
verify_app "$tmp_dir/zip/WindowSnap.app" "ZIP app"

mkdir -p "$mount_dir"
/usr/bin/hdiutil attach "$DMG_PATH" -nobrowse -readonly -mountpoint "$mount_dir" -quiet
mounted=true
verify_app "$mount_dir/WindowSnap.app" "DMG app"
/usr/bin/codesign --verify --strict --verbose=2 "$DMG_PATH"
/usr/bin/xcrun stapler validate "$DMG_PATH"
/usr/sbin/spctl -a -t open --context context:primary-signature -vv "$DMG_PATH"

echo "Verified version $EXPECTED_VERSION ($EXPECTED_BUILD) in the app, ZIP, and DMG."
