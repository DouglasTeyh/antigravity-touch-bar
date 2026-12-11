<div align="center">

<img src="docs/img/icon.png" width="120" alt="AntigravityBar app icon: pixel Agy">

# AntigravityBar: Antigravity & `agy` CLI on your Touch Bar (or your notch)

**Make your MacBook's Touch Bar — or the notch on newer MacBooks — a live mission control for Google Antigravity.**
An 8-bit **Agy** cosmic mascot lives on it and reacts to what `agy` CLI, Antigravity 2.0, and Antigravity IDE are doing. Around him sit your exact Gemini & Claude/GPT quotas, music, battery, brightness, volume and more.

Free · open source · 100% local (no extra APIs, no tracking) · universal (`arm64` + `x86_64`)

[Install](#install) · [Antigravity Integration](#antigravity-integration) · [Tap to Expand](#tap-anything-to-expand-it) · [Notch Macs](#no-touch-bar-the-notch-becomes-a-dynamic-island) · [All 49 Widgets](#all-49-widgets) · [Security](SECURITY.md)

![When your Mac starts, Agy puts on a hard hat and hammers your widgets into place](docs/img/intro.gif)

![AntigravityBar on a MacBook Pro Touch Bar: Agy working, celebrating when done, and alerting when input is needed](docs/img/antigravitybar.gif)

</div>

## What it does

- 🟦 **Agy shows what Antigravity is doing across all surfaces (`agy` CLI, Antigravity 2.0, Antigravity IDE):**
  - He walks while an agent is running tools or thinking.
  - He jumps and cheers when your task finishes.
  - He waves a red **!** when `ask_question` or `enter_plan_mode` needs your input.
  - He naps when things are quiet.
- ✅ **Know the moment Antigravity finishes.** The bar flashes green: `✓ Done · project · 1m 27s`. Tap to jump straight back to the exact Terminal/iTerm2 tab, Antigravity 2.0, or Antigravity IDE window.
- 📊 **Real 5-hour & weekly quotas (`agy usage --json`):**
  - Displays both **Gemini Models** and **Claude & GPT models** quota windows with exact reset times.
  - Combines live quota data with incremental token & prompt scanning across `~/.gemini/{antigravity-cli,antigravity,antigravity-ide}/brain/**/transcript.jsonl`.
- 🎵 **Now playing, from any app:** YouTube Music, YouTube in your browser, Spotify, Apple Music, Podcasts — with spinning vinyl, DJ deck, and browser-tab jump.
- 👆 **Tap anything to expand it:** Antigravity sessions become live cards, usage becomes a dual-group quota + hourly sparkline panel, now playing becomes a DJ deck, clock shows live seconds & battery health.
- ✨ **49 widgets in all:** focus timer, world clock, next calendar event, CPU graph, Wi-Fi, dark mode, mic mute, F-keys, custom scripts, and more.

## Install

Open **Terminal** and run:

```bash
git clone https://github.com/DouglasTeyh/antigravity-touch-bar.git
cd antigravity-touch-bar
./install.sh --from-source
```

To uninstall (restores your normal Touch Bar and removes the `antigravitybar` entry from `~/.gemini/config/hooks.json`):

```bash
./uninstall.sh
```

## Antigravity Integration

| Surface | Detection | Jump-to-session |
|---|---|---|
| **Antigravity CLI (`agy`)** | `~/.gemini/config/hooks.json` + `~/.gemini/antigravity-cli/brain/` | Focuses exact Terminal / iTerm2 tab via TTY |
| **Antigravity 2.0 (`Antigravity.app`)** | `~/.gemini/config/hooks.json` + `~/.gemini/antigravity/brain/` | Activates `com.google.antigravity` |
| **Antigravity IDE (`Antigravity IDE.app`)** | `~/.gemini/config/hooks.json` + `~/.gemini/antigravity-ide/brain/` | Activates `com.google.antigravity-ide` |

## Tap anything to expand it

| Tap… | You get |
|---|---|
| **✦ Antigravity status** | ![Antigravity panel](docs/img/panel-antigravity.png) |
| **📊 Plan limits or usage** | ![Usage panel](docs/img/panel-usage.png) |
| **🎵 Now playing** (or hold Volume) | ![DJ board](docs/img/panel-dj.png) |
| **🕐 Clock, date or battery** | ![Time panel](docs/img/panel-time.png) |
| **CPU, memory, storage** | ![System panel](docs/img/panel-system.png) |

### Meet Agy

![Every Agy mood](docs/img/agy-moods.png)

## No Touch Bar? The notch becomes a Dynamic Island

![AntigravityBar notch island](docs/img/island.png)

## All 49 widgets

![Music widgets](docs/img/music.gif)
![Media gallery](docs/img/gallery-media.png)
![Focus gallery](docs/img/gallery-focus.png)
![Custom gallery](docs/img/gallery-custom.png)

| Category | Widgets |
|---|---|
| **Antigravity** | `antigravity` · `agy-avatar` · `agy-usage` · `agy-limits` · `agy-sessions` · `agy-app` · `agy-ide` · `agy-new` |
| **Music** | `now-playing` · `media-controls` · `visualizer` · `output-device` |
| **Controls** | `brightness` · `volume` · `mute` · `mic-mute` · `night-shift` · `keyboard-light` · `caffeinate` · `dark-mode` · `lock` · `screenshot` · `sleep-display` · `esc` · `fkeys` · `key` · `app-keys` |
| **Info** | `clock` · `battery` · `stats` · `cpu` · `cpu-graph` · `memory` · `network` · `disk` · `uptime` · `wifi` · `date` · `world-clock` · `pomodoro` · `stopwatch` · `calendar` |
| **Shortcuts** | `dock` · `app` · `button` · `script` · `text` · `page` · `spacer` |

## Credits

Inspired by [ClaudeBar](https://github.com/DanielIbraev/claude-touch-bar) by Daniel Ibraev (MIT License), redesigned and rebuilt for Google Antigravity and `agy` CLI.

MIT License — see [LICENSE](LICENSE).
