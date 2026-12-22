# Configure Sparkle updates for macOS releases

Enable [Sparkle](https://sparkle-project.org/documentation/) for direct downloads by configuring both repository settings. Leave both unset to distribute the same universal ZIP and disk image without an updater. Mac App Store builds exclude Sparkle.

## Configure the signing pair

Use the existing WindowSnap Ed25519 signing pair if one exists. Replacing it without a migration plan can prevent installed copies from accepting updates.

1. For a new channel only, resolve the pinned Sparkle package and run its Keychain setup from the repository root:

   ```bash
   cd WindowSnap
   WINDOWSNAP_SPARKLE=1 swift package resolve
   ./scripts/generate-sparkle-keys.sh
   ```

2. In GitHub, open **Settings → Secrets and variables → Actions**. Create a repository variable named `SPARKLE_PUBLIC_KEY` with the base64 public key. Paste only the value, without XML or whitespace.
3. Create a repository secret named `SPARKLE_PRIVATE_KEY` with the matching Sparkle private key export. Use the export contents, not a filename or a second base64 encoding. Follow [Sparkle’s export instructions](https://sparkle-project.org/documentation/#eddsa-ed25519-signatures) on a trusted Mac. Keep any temporary export outside the repository and delete it after transfer.
4. Keep the Apple Developer ID and notarization settings from the [distribution guide](../../DISTRIBUTION_GUIDE.md). Sparkle signs the update archive separately.

## Verify a release candidate

Run **Release macOS** on `main` with **dry_run** selected. The workflow still signs and notarizes the candidate. It does not publish a release.

1. Check that the workflow accepts the configuration. A single setting or a malformed public key stops the build before certificate import.
2. Inspect the verified artifacts. The app, ZIP and disk image must include the same public key, feed and universal Sparkle framework. The builder writes `SUPublicEDKey` and `SUFeedURL` only to the bundled `Info.plist`.
3. Check `appcast.xml` in `SHA256SUMS`. This update feed references the notarized ZIP and uses `CFBundleVersion` as the build number. The workflow verifies the ZIP signature against the app’s embedded key. A mismatched pair fails before publication.
4. Follow the signed tag and release checks in the distribution guide. Use the workflow for publication. `scripts/release.sh` alone does not generate or upload a feed. A failed publishing run can leave a draft that reserves the tag.

Keep the pair configured for subsequent releases. The [stable feed](https://github.com/jeevan-vj/windowsnap/releases/latest/download/appcast.xml) points to the latest release. Publishing a newer release without `appcast.xml` breaks checks for existing installations.

## Test an installed copy

Install the first Sparkle release manually. Older builds without the framework cannot discover it. After publishing a newer build, open the older Sparkle copy from Applications and choose **Check for Updates…**. Verify the new build number after relaunch. Sparkle manages consent and scheduling. Use Console to inspect the `Updates` category for startup errors.
