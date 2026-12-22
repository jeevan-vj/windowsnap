#!/usr/bin/env bash
set -euo pipefail

# Run only after release.sh has verified the stapled production ZIP.
: "${SPARKLE_PRIVATE_KEY:?Missing Sparkle private key}" "${SPARKLE_PUBLIC_KEY:?Missing Sparkle public key}"
private_key="$SPARKLE_PRIVATE_KEY"
unset SPARKLE_PRIVATE_KEY
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/sparkle.sh"
signer="${1:-$root/.build/artifacts/sparkle/Sparkle/bin/sign_update}"
[[ -x "$signer" ]] || { echo 'Missing Sparkle sign_update tool.' >&2; exit 1; }
cd "$root/dist/production"
plist='WindowSnap.app/Contents/Info.plist'
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
build="$(plutil -extract CFBundleVersion raw "$plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ && "$minimum" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]
[[ "${TAG:-v$version}" == "v$version" ]]
[[ "$(plutil -extract SUFeedURL raw "$plist")" == "$SPARKLE_FEED_URL" ]]
public_key="$(plutil -extract SUPublicEDKey raw "$plist")"
valid_sparkle_public_key "$public_key" && [[ "$public_key" == "$SPARKLE_PUBLIC_KEY" ]] || {
  echo 'Sparkle public key does not match the verified app.' >&2
  exit 1
}
zip="WindowSnap-$version-macOS-notarized.zip"
shasum -a 256 -c "$zip.sha256"
umask 077
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
printf '%s\n' "$private_key" > "$tmp/key"
unset private_key
signed="$("$signer" --ed-key-file "$tmp/key" "$zip")"
signature="$(awk -F'"' '/sparkle:edSignature=/ {print $2}' <<< "$signed")"
[[ "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]]
"$signer" --ed-key-file "$tmp/key" --verify "$zip" "$signature"
rm -f "$tmp/key"
# Verification with the signing key alone does not prove the app trusts it.
swift "$root/scripts/verify-sparkle-signature.swift" "$zip" "$signature" "$public_key"
cat > "$tmp/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>WindowSnap</title>
    <item>
      <title>WindowSnap $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/jeevan-vj/windowsnap/releases/download/v$version/$zip"
        length="$(stat -f %z "$zip")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
EOF
xmllint --noout "$tmp/appcast.xml"
mv "$tmp/appcast.xml" appcast.xml
