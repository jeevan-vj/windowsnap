# Verify Intel and Apple silicon support

WindowSnap requires macOS 13 or later. Release bundles must run natively on Intel (`x86_64`) and Apple silicon (`arm64`). Check both architectures before distribution.

## Build the universal app

Run the bundle builder from the repository root. It builds each architecture from the Swift package root and combines the executables with `lipo`.

```bash
WindowSnap/scripts/build-universal-bundle.sh
app=WindowSnap/dist/WindowSnap.app/Contents
lipo "$app/MacOS/WindowSnap" -verify_arch arm64 &&
  lipo "$app/MacOS/WindowSnap" -verify_arch x86_64
```

Check each architecture separately. The command pair exits with status zero only if the executable contains both architectures. `scripts/build_bundle.sh` delegates to the same universal builder.

## Check a Sparkle build

Follow the [updater setup](../AUTO_UPDATE_QUICKSTART.md) to build with `WINDOWSNAP_SPARKLE=1` and `SPARKLE_PUBLIC_KEY`. The Swift package defines `ENABLE_SPARKLE` only for opted-in builds outside the Mac App Store.

Verify the embedded framework in the same shell:

```bash
lipo "$app/Frameworks/Sparkle.framework/Sparkle" -verify_arch arm64 &&
  lipo "$app/Frameworks/Sparkle.framework/Sparkle" -verify_arch x86_64
```

The [release pipeline](../../DISTRIBUTION_GUIDE.md) checks both executable slices for framework linkage and the bundle runpath. It also checks the framework and its helpers in the staged app, ZIP and disk image. Test launch and update installation on both processor families before distribution.
