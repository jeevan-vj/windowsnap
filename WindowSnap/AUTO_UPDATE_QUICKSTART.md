# Test the optional macOS updater

WindowSnap excludes Sparkle by default. To test an updater bundle, use the public key from the [release configuration](docs/AUTO_UPDATE_SETUP.md). Local bundle builds do not need the private update key.

1. Export `SPARKLE_PUBLIC_KEY` in your shell. Use the base64 value from the repository variable.
2. Build the universal app from the repository root:

   ```bash
   WINDOWSNAP_SPARKLE=1 WindowSnap/scripts/build-universal-bundle.sh
   ```

3. Open `WindowSnap/dist/WindowSnap.app`. Check the menu bar for **Check for Updates…**. A bare Swift executable has no update configuration.
4. For an installation test, use two notarized releases with increasing build numbers. Follow the [release verification steps](docs/AUTO_UPDATE_SETUP.md#verify-a-release-candidate).

Leave `WINDOWSNAP_SPARKLE` unset to build without Sparkle. `WINDOWSNAP_APP_STORE=1` excludes Sparkle even when you request it.
