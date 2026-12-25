# Changelog

All notable changes to **QuotaBar** are documented in this file.

## [1.2.0] - 2026-12-25
### Added
- **Active Claude Session Relay**: Streams active Claude Code model name, workspace folder basename (never full paths), context window `%`, and session cost to the optional Tailscale Relay for live viewing on iPhone.
- **Early Burn-Pace Warnings (`paceWarning`)**: Detects when current usage pace will exhaust a rolling 5-hour or 7-day window >= 30 minutes before reset (prior to hitting the 20% critical threshold), deduplicated strictly once per reset window for macOS and private `ntfy` alerts.
- **Local Persistent Code Signing**: `scripts/build-app.sh` now supports automatic trusted Login Keychain signing and `--install-applications` while keeping public GitHub Releases cleanly ad-hoc signed.

## [1.1.0] - 2026-12-24
### Added
- Opt-in **Tailscale Relay** publisher (`QuotaBarRelayPublisher` + compact Settings UI) streaming live Claude Code and Google Antigravity limits and low-quota/reset alerts to the self-hosted Vitals iPhone PWA and private `ntfy` stack.

## [1.0.1] - 2026-12-24
### Changed
- Filtered Antigravity pools to native Gemini models by default (with optional Settings toggle for third-party pools) and refined menu bar icon rendering + semantic thresholds (`<= 50%` orange, `<= 20%` red).

## [1.0.0] - 2026-12-23
### Added
- Initial clean-room Swift 6 release with Claude Code `statusLine` zero-token-burn bridge + bounded PTY `/usage` fallback, official `agy usage --json` Antigravity tracking, burn-rate pace ETA, companion `quotabar-cli`, and Homebrew Cask distribution.
