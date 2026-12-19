---
name: local-testing
description: Build, unit-test, property-test, run, and UI-drive WindowSnap locally on macOS, including granting permissions to dev builds and validating Accessibility-driven flows (clipboard paste, shortcuts, window snapping) with AppleScript/System Events. Use when testing WindowSnap locally, reproducing a bug by driving the UI, or validating an AppKit flow that needs Accessibility or Input Monitoring.
---

# Local testing (WindowSnap)

macOS AppKit app. Build and unit/property tests run headless; anything that posts
synthetic events (clipboard paste, global shortcuts, window snapping) needs a
signed-or-granted build and real UI driving.

## Build and tests

Agent shells often lack `dotnet` on PATH but `swift` is at `/usr/bin/swift`. From
`WindowSnap/`:

```bash
swift build
swift test                                   # full suite
swift test --filter ClipboardHistoryPasteFlowTests   # one suite
```

## Property-based tests

No external deps. Use a seeded `RandomNumberGenerator` (SplitMix64) so failures
reproduce, loop thousands of cases, and assert invariants. Pattern lives in
`Tests/WindowSnapTests/ClipboardHistoryPasteFlowTests.swift`. Property-test the
pure cores (planners, gates, filter models), not AppKit timing. Extract a pure
function when a behavior needs coverage.

## Running the app

| Build | Command | Permissions | Use for |
|-------|---------|-------------|---------|
| Bare debug binary | `.build/debug/WindowSnap` | none (TCC keyed per binary) | smoke-launch only; global shortcuts and paste will NOT work |
| Ad-hoc `.app` bundle | `bash scripts/quick-run.sh` -> `dist/WindowSnap.app` | ad-hoc, must grant manually | UI driving / validation |
| Installed app | `open -a /Applications/WindowSnap.app` | carries the Developer ID grants | user's real environment |

Restore the user's environment when done: `pkill -f 'dist/WindowSnap.app'` then
`open -a /Applications/WindowSnap.app`.

## Permissions (the main gotcha)

- TCC grants (Accessibility, Input Monitoring) are keyed to the binary's code
  signature. No Developer ID is available on dev machines (`security find-identity
  -v -p codesigning` -> 0 identities), so `quick-run.sh` signs **ad-hoc**.
- Every ad-hoc rebuild changes the cdhash and **drops the grant**. Grant
  Accessibility only after the final build, and do not rebuild before validating.
- Grant flow: `open -R dist/WindowSnap.app`, then
  `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"`,
  remove any stale WindowSnap entry, drag the bundle in, toggle on.
- The global `cmd+shift+v` hotkey uses Carbon `RegisterEventHotKey` and does **not
  fire reliably on ad-hoc builds**. Open Clipboard History from the status-bar
  menu instead (see UI driving). `previousApp` is still captured correctly from
  the menu path.
- Posting `Cmd+V` / key events needs Accessibility; without it macOS silently
  drops the app's synthetic events (copy succeeds, paste lands nowhere).

## Driving the UI (AppleScript / System Events)

Prefer the **System Events process bridge** (AX API). Do NOT use
`tell application "TextEdit" ...`: per-app Automation consent prompts block agent
shells with no way to dismiss them. The System Events process bridge needs only
the one-time Accessibility grant on the agent's host app.

Read a text area's value (no per-app prompt):

```bash
osascript -e 'tell application "System Events" to tell process "TextEdit" to get value of text area 1 of scroll area 1 of window 1'
```

Open Clipboard History via the status menu (hotkey unreliable on ad-hoc):

```applescript
tell application "System Events" to tell process "WindowSnap"
    click menu bar item 1 of menu bar 1
    delay 0.5
    click menu item "Clipboard History" of menu 1 of menu bar item 1 of menu bar 1
    delay 0.4
    click menu item "Show Clipboard History" of menu 1 of menu item "Clipboard History" of menu 1 of menu bar item 1 of menu bar 1
end tell
```

Borderless panels are not reported by `windows` of the app via Apple events, but
the System Events AX tree sees them. Get element geometry for clicks (AX uses
top-left origin points, same space as `click at`):

```applescript
tell application "System Events" to tell process "WindowSnap"
    set lst to item 1 of (UI elements of scroll area 1 of window 1 whose role is "AXList")
    get position of row 2 of lst   -- {x, y} top-left; center = {x+w/2, y+h/2}
end tell
```

Clicks and double-clicks:
- `click at {x, y}` selects a row but is a single click (`clickCount=1`); it does
  not trigger `NSTableView.doubleAction`.
- For a real double-click use `cliclick dc:x,y` (`/opt/homebrew/bin/cliclick`).
  cliclick needs its own Accessibility grant.
- Screenshots: `screencapture -x /tmp/shot.png`, then read the image to inspect
  state (watch for TCC prompts, "Updates Available" toasts, stacked windows).

## Validating async flows

Enum tests cannot see AppKit timing/activation. Add a temporary file logger,
rebuild, reproduce, read the log, then strip it before committing:

```swift
enum PasteFlowDebugLog {
    static func write(_ m: String) {
        let line = "\(Date().timeIntervalSince1970) \(m)\n"
        let url = URL(fileURLWithPath: "/tmp/ws_paste.log")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.data(using: .utf8)?.write(to: url) }
    }
}
```

The unified log does not persist `AppLog` debug/info by default, so
`log show --predicate 'process == "WindowSnap"'` is usually empty.

## End-to-end: clipboard paste-at-cursor

1. `printf 'MARKER' | pbcopy; sleep 1.4` (500ms monitor captures it as the top item)
2. `open -a TextEdit; sleep 1.8`; via System Events: `cmd+N`, type `AAAACCCC`,
   `key code 123` x4 to put the caret between `AAAA` and `CCCC`
3. Open Clipboard History (status menu path above)
4. Clear any stale search (`cmd+A`, `key code 51`), then `key code 36` (Return)
   — Return from the focused search field pastes the selected item
5. Read the doc value via the AX bridge; expect `AAAAMARKERCCCC`

## Cleanup checklist

- [ ] Strip temporary debug logging; `swift build` clean
- [ ] `swift test` green
- [ ] Stop dev build, relaunch installed app
- [ ] Remove `/tmp/ws_*` artifacts
