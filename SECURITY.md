# Security & Privacy

AntigravityBar is a local-only macOS menu-bar app.

## What it reads
- `~/.gemini/antigravity-cli/brain/**/transcript.jsonl`, `~/.gemini/antigravity/brain/**/transcript.jsonl`, `~/.gemini/antigravity-ide/brain/**/transcript.jsonl` — read-only, incremental byte-offset scan for token/prompt counts and live step status.
- `agy usage --json` — local CLI invocation to read your 5-hour and weekly quota percentages and reset times.
- `~/.antigravitybar/*` — your `config.json`, hook events (`events.jsonl`), session files (`sessions/*.json`), and caches.
- System Now Playing info (via `/usr/bin/perl` + `NowPlayingAdapter.dylib`), IOKit battery registry, and macOS hardware sensors.

## What it changes
- `~/.gemini/config/hooks.json` — adds the `"antigravitybar"` lifecycle hook entry (backed up to `hooks.json.bak-antigravitybar`; removed cleanly by `./uninstall.sh`).
- `~/Library/LaunchAgents/com.antigravitybar.touchbar.plist` — starts AntigravityBar at login.
- Brightness, volume, mic mute, Night Shift, keyboard backlight, and Touch Bar dimming only when you interact with those controls.
