# WindowSnap

[![PR Validation](https://github.com/jeevan-vj/windowsnap/actions/workflows/pr-validation.yml/badge.svg)](https://github.com/jeevan-vj/windowsnap/actions/workflows/pr-validation.yml)

A native macOS window management application that allows you to quickly arrange application windows using keyboard shortcuts, similar to window management features in Alfred.

## Features

- **Fast Window Positioning**: Snap windows to predefined grid positions using keyboard shortcuts
- **Launch at Login**: Smart auto-start with first-run prompt and user choice respect
- **Menu Bar Integration**: Lightweight status bar app with quick actions
- **Multi-Monitor Support**: Works seamlessly across multiple displays
- **Accessibility Compliant**: Uses macOS Accessibility APIs for reliable window management
- **Customizable**: Preferences window for personalization
- **Native Performance**: Built with Swift and AppKit for optimal performance

## Window Positioning Options

### Halves
- **Left Half** (`⌘⇧←`): Position window to left 50% of screen
- **Right Half** (`⌘⇧→`): Position window to right 50% of screen  
- **Top Half** (`⌘⇧↑`): Position window to top 50% of screen
- **Bottom Half** (`⌘⇧↓`): Position window to bottom 50% of screen

### Quarters
- **Top Left** (`⌘⌥1`): Position window to top-left 25% of screen
- **Top Right** (`⌘⌥2`): Position window to top-right 25% of screen
- **Bottom Left** (`⌘⌥3`): Position window to bottom-left 25% of screen
- **Bottom Right** (`⌘⌥4`): Position window to bottom-right 25% of screen

### Thirds
- **Left Third** (`⌘⌥←`): Position window to left 33% of screen
- **Right Third** (`⌘⌥→`): Position window to right 33% of screen

### Two-Thirds
- **Left Two-Thirds** (`⌘⌥↑`): Position window to left 66% of screen
- **Right Two-Thirds** (`⌘⌥↓`): Position window to right 66% of screen

### Special
- **Maximize** (`⌘⇧M`): Fill entire screen (excluding menu bar/dock)
- **Center** (`⌘⇧C`): Center window at original size

## Requirements

- **macOS**: 13.0 (Ventura) or later
- **Architecture**: Intel x64 or Apple Silicon (ARM64)
- **Permissions**: Accessibility access (required)

## Installation

### Download Pre-Built App

Download the latest ZIP or DMG from [GitHub Releases](https://github.com/jeevan-vj/windowsnap/releases).
Public artifacts are universal (Apple Silicon and Intel), Developer ID signed, and notarized by Apple.
If macOS rejects a downloaded release, stop and report the release filename and macOS version in a GitHub issue.

### Build from Source

Building from source ensures you trust the code:

1. **Clone the repository:**
   ```bash
   git clone https://github.com/jeevan-vj/windowsnap.git
   cd windowsnap
   ```

2. **Build a local-only app bundle:**
   ```bash
   cd WindowSnap
   bash scripts/build-adhoc-release.sh
   ```

3. **Install to Applications:**
   ```bash
   cp -R dist/local-only/WindowSnap.app /Applications/
   ```

4. **Launch:**
   ```bash
   open /Applications/WindowSnap.app
   ```

### Option 2: Xcode

1. Open `WindowSnap/Package.swift` in Xcode
2. Build and run the project (⌘R)
3. The app will appear in your menu bar

## Setup

### 1. Grant Accessibility Permissions

WindowSnap requires accessibility permissions to manage windows:

1. Open **System Preferences** → **Security & Privacy** → **Privacy** → **Accessibility**
2. Click the lock icon and enter your password
3. Click the **"+"** button and add WindowSnap to the list
4. Ensure WindowSnap is checked/enabled

### 2. Launch the Application

- Run WindowSnap (it will appear as an icon in your menu bar)
- The icon looks like a window grid (⊞)
- Right-click the icon to access the context menu

## Usage

### Keyboard Shortcuts

1. **Focus a window** you want to position
2. **Press the keyboard shortcut** for your desired position
3. **The window will snap** to the specified position instantly

### Menu Bar

- **Right-click** the WindowSnap icon in the menu bar
- **Select** a positioning option from the menu
- **Access Preferences** to customize settings

### Multi-Monitor

- WindowSnap automatically detects the screen containing the focused window
- Shortcuts work consistently across all connected displays
- Each monitor's visible area (excluding dock/menu bar) is calculated correctly

## Package structure

The `WindowSnap` executable owns AppKit windows, system permissions, keyboard events and live capture. Its four Swift Package Manager targets expose package APIs without depending on the executable or each other:

- `WindowSnapCore` calculates snap frames, cycles shortcuts and migrates workspace layouts.
- `WindowSnapClipboard` stores, filters and applies retention rules to clipboard history.
- `WindowSnapCapture` models regions and controls capture and virtual display state transitions.
- `WindowSnapExpansion` parses snippets, expands macros and tracks usage.

Keep platform side effects in the executable. Put deterministic decisions in `WindowSnap/Sources/<target>` and their tests in `WindowSnap/Tests/<target>Tests`. Use `WindowSnapTests` for integration with app controllers.

## Clipboard privacy

WindowSnap keeps clipboard history on this Mac. URL previews default to off. If you enable previews in Settings > Clipboard, WindowSnap requests copied web pages and icons from their sites. Pause monitoring before copying content you want to exclude. Resuming skips the current clipboard contents.

When you select an item, WindowSnap copies it first. If the intended app cannot regain focus, paste manually with ⌘V.

## Troubleshooting

### App Won't Start
- Check that you have macOS 13.0 or later
- Ensure accessibility permissions are granted
- Try rebuilding the project

### Shortcuts Not Working
- Verify accessibility permissions in System Preferences
- Check for conflicting keyboard shortcuts in other apps
- Restart WindowSnap after granting permissions

### Windows Not Moving
- Confirm the target application allows window manipulation
- Some apps (like System Preferences) may restrict window changes
- Try with standard apps like Safari, TextEdit, or Finder

### Menu Bar Icon Missing
- WindowSnap runs as a "UI Element" (background app)
- Look for the grid icon (⊞) in your menu bar
- If missing, the app may not have launched properly

## Development

Run `make check` from the repository root before submitting changes. For a focused test, run `swift test --filter GridCalculatorTests` from `WindowSnap/`.

Run the full suite from `WindowSnap/` in both configurations:

```bash
swift test --parallel
WINDOWSNAP_APP_STORE=1 swift test --parallel
```

The App Store configuration excludes private virtual display APIs and Sparkle. See [automatic updates](WindowSnap/docs/AUTO_UPDATE_SETUP.md) for signed distribution builds.

For manual checks, use a signed app bundle with the required permissions. Verify clipboard paste after a focus change, zone restoration after wake and snapping across displays.

## License

Copyright © 2025 WindowSnap. All rights reserved.

## Version History

- **v1.1.0** - Launch at Login feature with smart user prompting and system integration
- **v1.0** - Initial release with core window management functionality

---

*Built with ❤️ using Swift and AppKit*

## Distribution

### For Developers: Signing & Notarization

Public artifacts must use the canonical fail-closed release pipeline:

```bash
export CODESIGN_ID="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE="windowsnap-notary"
cd WindowSnap
./scripts/release.sh
```

**📖 For complete instructions, see:** [DISTRIBUTION_GUIDE.md](DISTRIBUTION_GUIDE.md)

The guide covers:
- Getting Apple Developer certificate
- Securely setting up a Keychain notarization profile
- Producing and verifying universal ZIP and DMG artifacts
- Running the clean-machine smoke test

### Local Testing Package

For testing on the development Mac only:

```bash
cd WindowSnap
./scripts/build-adhoc-release.sh
```

Local artifacts are isolated under `dist/local-only/` and must not be uploaded to a public release.

## Future Improvements
- Migrate deprecated `NSUserNotification` to `UNUserNotificationCenter` or custom HUD.
- Provide localization for menu items.
- Add preferences for custom grid sizes.
