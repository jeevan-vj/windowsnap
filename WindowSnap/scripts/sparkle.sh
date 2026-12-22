#!/usr/bin/env bash
# Shared by the workflow, the bundle builder and the release verifier.
SPARKLE_FEED_URL='https://github.com/jeevan-vj/windowsnap/releases/latest/download/appcast.xml'
SPARKLE_COMPONENTS=(
  Versions/B/XPCServices/Installer.xpc
  Versions/B/XPCServices/Downloader.xpc
  Versions/B/Autoupdate
  Versions/B/Updater.app
)

sparkle_enabled() {
  [[ "${WINDOWSNAP_SPARKLE:-0}" == 1 && "${WINDOWSNAP_APP_STORE:-0}" != 1 ]]
}

valid_sparkle_public_key() {
  # 32 bytes as canonical base64: the last sextet has two zero padding bits.
  local LC_ALL=C
  [[ "$1" =~ ^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$ ]]
}

sparkle_release_mode() {
  local public_key="$1" has_private_key="$2"
  if [[ -z "$public_key" && "$has_private_key" == false ]]; then
    echo 0
  elif [[ "$has_private_key" == true ]] && valid_sparkle_public_key "$public_key"; then
    echo 1
  else
    echo 'Set both SPARKLE_PUBLIC_KEY (base64, 32 bytes) and SPARKLE_PRIVATE_KEY, or neither.' >&2
    return 1
  fi
}

embed_sparkle() {
  local root="$1" contents="$2" framework plist
  framework="$root/.build/universal/Sparkle.framework"
  plist="$contents/Info.plist"
  [[ -d "$framework" ]] || { echo "Missing staged framework: $framework" >&2; return 1; }
  mkdir -p "$contents/Frameworks"
  ditto "$framework" "$contents/Frameworks/Sparkle.framework"
  lipo "$contents/Frameworks/Sparkle.framework/Sparkle" -verify_arch arm64 || return 1
  lipo "$contents/Frameworks/Sparkle.framework/Sparkle" -verify_arch x86_64 || return 1
  plutil -insert SUFeedURL -string "$SPARKLE_FEED_URL" "$plist"
  plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$plist"
}
