#!/bin/bash
#
# WindowSnap Text Expander feature test
#
# Fires each trigger in TextEdit and asserts the replacement WindowSnap
# produced. It drives TextEdit and reads results with AppleScript (osascript),
# but types the trigger with a tiny Swift key poster.
#
# Why a Swift poster and not AppleScript keystrokes:
#   WindowSnap detects triggers with a CGEventTap on the session event tap.
#   Keystrokes injected by `osascript ... keystroke` are delivered straight to
#   the focused app and never pass through that tap, so AppleScript can type
#   text but can NEVER trigger an expansion. CGEvents posted to the HID tap
#   (what real hardware uses) are seen by the tap and do trigger expansions.
#
# Permissions (both required):
#   * WindowSnap: Accessibility, and Text Expander enabled
#     (menu bar > Text Expander > Enable Text Expander).
#   * The terminal running THIS script (Terminal.app / iTerm / etc.):
#     Accessibility, so its child process may post CGEvents. Without it the
#     typed characters never reach any app and the preflight below fails.
#
# Run:  ./test_textexpander.sh
# Exit: 0 when every case passes, non-zero otherwise.

set -uo pipefail

BUNDLE_ID="com.jeevanwijerathna.windowsnap"
POSTER_SRC="$(mktemp /tmp/windowsnap_te_poster.XXXXXX.swift)"
EXPANSION_WAIT=1.3   # seconds to wait for an async expansion to land
PASS=0
FAIL=0

cleanup() { rm -f "$POSTER_SRC"; }
trap cleanup EXIT

# --- Swift key poster -------------------------------------------------------
# Types each character of $1 as a unicode CGEvent on the HID tap, then posts
# Tab (pass a second argument to skip the Tab).
cat > "$POSTER_SRC" <<'SWIFT'
import Cocoa
let args = CommandLine.arguments
let text = args.count > 1 ? args[1] : String()
let skipTab = args.count > 2
let src = CGEventSource(stateID: .hidSystemState)
func postUnicode(_ ch: Character) {
    var u = Array(String(ch).utf16)
    let d = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)!
    d.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
    d.post(tap: .cghidEventTap); usleep(35000)
    let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)!
    up.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
    up.post(tap: .cghidEventTap); usleep(35000)
}
func postKey(_ k: CGKeyCode) {
    let d = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: true)!
    d.post(tap: .cghidEventTap); usleep(35000)
    let up = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false)!
    up.post(tap: .cghidEventTap); usleep(35000)
}
for ch in text { postUnicode(ch) }
if !skipTab { usleep(300000); postKey(48) }
SWIFT

post_keys() { /usr/bin/swift "$POSTER_SRC" "$@"; }

# --- AppleScript helpers ----------------------------------------------------
osa() { osascript "$@"; }

te_setup() {
  open -a TextEdit
  sleep 1.5
  osa <<'EOF' >/dev/null 2>&1
tell application "System Events" to tell process "TextEdit"
	set frontmost to true
	keystroke "n" using command down
	delay 1
	keystroke "t" using {command down, shift down}
	delay 0.4
end tell
EOF
}

te_clear() {
  osa <<'EOF' >/dev/null 2>&1
tell application "System Events" to tell process "TextEdit"
	set frontmost to true
	keystroke "a" using command down
	key code 51
end tell
EOF
  sleep 0.3
}

te_read() {
  osa -e 'tell application "System Events" to tell process "TextEdit" to return value of text area 1 of scroll area 1 of window 1'
}

# --- Preflight --------------------------------------------------------------
preflight() {
  if ! pgrep -x WindowSnap >/dev/null 2>&1; then
    echo "FAIL: WindowSnap is not running. Launch /Applications/WindowSnap.app first." >&2
    exit 2
  fi

  local enabled
  enabled="$(/usr/bin/python3 - "$BUNDLE_ID" <<'PY' 2>/dev/null
import sys, subprocess, plistlib, json
bid = sys.argv[1]
out = subprocess.run(["defaults", "export", bid, "-"], capture_output=True).stdout
try:
    pl = plistlib.loads(out)
    print(json.loads(pl["WindowSnap_TextExpanderSettings"].decode()).get("isEnabled"))
except Exception:
    print("unknown")
PY
)"
  if [ "$enabled" != "True" ]; then
    echo "FAIL: Text Expander is not enabled (isEnabled=$enabled)." >&2
    echo "      Enable it: WindowSnap menu bar > Text Expander > Enable Text Expander." >&2
    exit 2
  fi

  te_setup

  # Posting self-test: type a probe (no Tab) and confirm it reaches the field.
  te_clear
  post_keys "wsprobe" skiptab
  sleep 0.5
  local probe; probe="$(te_read)"
  if [ -z "$probe" ]; then
    echo "FAIL: Synthetic keystrokes are not reaching apps." >&2
    echo "      Grant Accessibility access to the terminal running this test" >&2
    echo "      (System Settings > Privacy & Security > Accessibility), then re-run." >&2
    exit 3
  fi
}

# --- Assertion --------------------------------------------------------------
# check <trigger> <expected> <exact|contains|notLiteral>
check() {
  local trigger="$1" expected="$2" mode="$3"
  te_clear
  post_keys "$trigger"
  sleep "$EXPANSION_WAIT"
  local actual; actual="$(te_read)"
  local shown; shown="$(printf '%s' "$actual" | tr '\n' '~' | tr '\t' '>')"

  local ok=0
  case "$mode" in
    exact)      [ "$actual" = "$expected" ] && ok=1 ;;
    contains)   case "$actual" in *"$expected"*) ok=1 ;; esac ;;
    notLiteral) if [ -n "$actual" ] && ! printf '%s' "$actual" | grep -qF -- "$trigger"; then ok=1; fi ;;
  esac

  if [ "$ok" = 1 ]; then
    PASS=$((PASS + 1))
    printf 'PASS  %-7s -> [%s]\n' "$trigger" "$shown"
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  %-7s expected(%s) [%s]  got [%s]\n' "$trigger" "$mode" "$expected" "$shown"
  fi
}

# --- Run --------------------------------------------------------------------
echo "WindowSnap Text Expander test"
echo "============================="
preflight

check ":ty"   "Thank you"  exact
check ":arr"  "→"          exact
check ":gst"  "git status" exact
check ":todo" "// TODO:"   contains
check ":date" ":date"      notLiteral

echo "----------------------------------------"
TOTAL=$((PASS + FAIL))
if [ "$FAIL" -eq 0 ]; then
  echo "RESULT: PASS ($PASS/$TOTAL)"
  exit 0
else
  echo "RESULT: FAIL ($FAIL of $TOTAL cases failed)"
  exit 1
fi
