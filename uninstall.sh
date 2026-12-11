#!/bin/bash
# Removes AntigravityBar and restores the normal Touch Bar.  Add --keep-config to keep ~/.antigravitybar/config.json.
set -uo pipefail
PLIST="$HOME/Library/LaunchAgents/com.antigravitybar.touchbar.plist"
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null
rm -f "$PLIST"
pkill -x AntigravityBar
rm -rf "$HOME/Applications/AntigravityBar.app"
/usr/bin/python3 - "$HOME/.gemini/config/hooks.json" <<'PY'
import json, os, sys
path = sys.argv[1]
if not os.path.exists(path): sys.exit()
s = json.load(open(path))
s.pop("antigravitybar", None)
if s:
    json.dump(s, open(path, "w"), indent=2)
else:
    os.remove(path)
PY
if [ "${1:-}" = "--keep-config" ]; then
  find "$HOME/.antigravitybar" -mindepth 1 ! -name config.json -delete 2>/dev/null
else
  rm -rf "$HOME/.antigravitybar"
fi
echo "AntigravityBar removed — your Touch Bar is back to normal."
