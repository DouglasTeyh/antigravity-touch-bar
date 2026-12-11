# Changelog

## [1.0.0] - 2026-12-10
### Added
- Native macOS Touch Bar & Notch Dynamic Island dashboard for Google Antigravity (`agy` CLI, Antigravity 2.0, Antigravity IDE).
- 8-bit pixel **Agy** cosmic mascot with 15 animated moods and hard-hat startup build animation.
- `scripts/hook.sh` lifecycle hook for `~/.gemini/config/hooks.json` (`SessionStart`, `PreInvocation`, `PreToolUse`, `PostToolUse`, `PostInvocation`, `Stop`).
- `QuotaService` integrating `agy usage --json` for Gemini and Claude/GPT 5-hour & weekly quotas.
- `UsageMonitor` incremental multi-surface `transcript.jsonl` scanner.
- 49 Touch Bar widgets, 5 full-width expanded panels, and native SwiftUI `Customizer` window.
- Universal `arm64` + `x86_64` build, `install.sh` / `uninstall.sh`, `--selftest` suite, and GitHub Actions CI.
