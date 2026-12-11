#!/bin/bash
# AntigravityBar installer — Google Antigravity & agy CLI dashboard for the MacBook Pro Touch Bar.
#
#   curl -fsSL https://raw.githubusercontent.com/DouglasTeyh/antigravity-touch-bar/main/install.sh | bash
#
# Options:  --no-hooks      don't add Antigravity hooks (Agy still tracks sessions passively)
#           --from-source   build with swiftc instead of downloading the release
set -euo pipefail

REPO="DouglasTeyh/antigravity-touch-bar"
DEST="$HOME/Applications/AntigravityBar.app"
DATA="$HOME/.antigravitybar"
PLIST="$HOME/Library/LaunchAgents/com.antigravitybar.touchbar.plist"
NO_HOOKS=0; FROM_SOURCE=0
for a in "$@"; do case "$a" in --no-hooks) NO_HOOKS=1 ;; --from-source) FROM_SOURCE=1 ;; esac; done

say() { printf '\033[38;5;75m✦\033[0m %s\n' "$*"; }
die() { printf '\033[31m✗\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "AntigravityBar is a macOS app."
pgrep -q TouchBarServer 2>/dev/null || say "Heads up: no Touch Bar detected on this Mac — installing Notch Island mode."

HERE=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/build.sh" ]; then
  HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
if [ -n "$HERE" ] && { [ "$FROM_SOURCE" = 1 ] || command -v swiftc >/dev/null; }; then
  say "Building from source…"
  (cd "$HERE" && ./build.sh)
  APP_SRC="$HERE/build/AntigravityBar.app"
elif [ "$FROM_SOURCE" = 1 ]; then
  command -v git >/dev/null || die "git is required for --from-source"
  say "Cloning and building…"
  git clone --depth 1 "https://github.com/$REPO.git" "$TMP/src" >/dev/null
  (cd "$TMP/src" && ./build.sh)
  APP_SRC="$TMP/src/build/AntigravityBar.app"
else
  say "Downloading the latest release…"
  curl -fsSL "https://github.com/$REPO/releases/latest/download/AntigravityBar.zip" -o "$TMP/AntigravityBar.zip" || die "Download failed"
  if curl -fsSL "https://github.com/$REPO/releases/latest/download/AntigravityBar.zip.sha256" -o "$TMP/sum" 2>/dev/null; then
    (cd "$TMP" && [ "$(shasum -a 256 AntigravityBar.zip | cut -d' ' -f1)" = "$(cut -d' ' -f1 sum)" ]) || die "Checksum mismatch — download corrupted, aborting."
    say "Checksum verified"
  fi
  ditto -x -k "$TMP/AntigravityBar.zip" "$TMP"
  APP_SRC="$TMP/AntigravityBar.app"
fi
[ -d "$APP_SRC" ] || die "Build/download didn't produce AntigravityBar.app"

say "Installing to $DEST"
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
pkill -x AntigravityBar 2>/dev/null || true
mkdir -p "$HOME/Applications" "$DATA/sessions"
rm -rf "$DEST"
ditto "$APP_SRC" "$DEST"
cp "$DEST/Contents/Resources/scripts/hook.sh" "$DATA/hook.sh"
chmod +x "$DATA/hook.sh"

if [ "$NO_HOOKS" = 0 ]; then
  HOOKS="$HOME/.gemini/config/hooks.json"
  mkdir -p "$HOME/.gemini/config"
  [ -f "$HOOKS" ] && cp "$HOOKS" "$HOOKS.bak-antigravitybar"
  /usr/bin/python3 - "$HOOKS" <<'PY'
import json, os, sys
path = sys.argv[1]
s = json.load(open(path)) if os.path.exists(path) and os.path.getsize(path) > 0 else {}
hook = os.path.expanduser("~/.antigravitybar/hook.sh")
s["antigravitybar"] = {
    "SessionStart": [{"type": "command", "command": f"{hook} SessionStart", "timeout": 5}],
    "PreInvocation": [{"type": "command", "command": f"{hook} PreInvocation", "timeout": 5}],
    "PreToolUse": [{"matcher": "ask_question", "hooks": [{"type": "command", "command": f"{hook} PreToolUse", "timeout": 5}]}],
    "PostToolUse": [{"matcher": "*", "hooks": [{"type": "command", "command": f"{hook} PostToolUse", "timeout": 5}]}],
    "PostInvocation": [{"type": "command", "command": f"{hook} PostInvocation", "timeout": 5}],
    "Stop": [{"type": "command", "command": f"{hook} Stop", "timeout": 5}],
}
json.dump(s, open(path, "w"), indent=2)
PY
  say "Hooked into Antigravity (~/.gemini/config/hooks.json)"
fi

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.antigravitybar.touchbar</string>
    <key>ProgramArguments</key><array><string>$DEST/Contents/MacOS/AntigravityBar</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
    <key>ThrottleInterval</key><integer>5</integer>
    <key>ProcessType</key><string>Interactive</string>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
PL
launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || launchctl load "$PLIST" 2>/dev/null || open "$DEST"

say "AntigravityBar is running — look down at your Touch Bar 👇"
say "Customize: ~/.antigravitybar/config.json  (menu bar Agy → Customize…)"
