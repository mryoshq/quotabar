<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/quotabar-horizontal-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/brand/quotabar-horizontal-light-transparent.png">
    <img alt="QuotaBar" src="assets/brand/quotabar-horizontal-dark.png" width="460">
  </picture>
</p>

<p align="center">
  <strong>Native macOS menu bar tracker for Claude Code and Google Antigravity quotas, reset countdowns, and active sessions.</strong>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Zero Dependencies" src="https://img.shields.io/badge/Dependencies-0-0EA5E9?style=flat-square">
  <img alt="License MIT" src="https://img.shields.io/badge/License-MIT-22C55E?style=flat-square">
</p>

---

## Overview

**QuotaBar** sits quietly in your macOS menu bar (`LSUIElement`, no Dock icon) and surfaces live remaining capacity, rolling reset timers, and active coding session telemetry for **Claude Code** and **Google Antigravity** — built in pure Swift with zero third-party dependencies, zero credential storage, and zero extra token consumption.

### Key Capabilities

| Area | Details |
| :--- | :--- |
| **Native Footprint** | Pure Swift 6 (`Foundation`, `AppKit`, `SwiftUI`, `ServiceManagement`). Compiles cleanly with Apple Command Line Tools (`~2 MB` `.app` bundle, no Electron or runtime bloat). |
| **Menu Bar Display** | CodexBar-inspired dual stacked micro-bars (top = 5-hour session, bottom = 7-day weekly) across `Bars + %`, `Bars`, `Text`, or minimal `Logo`-only mode (shows the QuotaBar Q-gauge only when usage bars are hidden). |
| **Color Alerts** | Per-bar semantic thresholds: green (`> 50%`), orange (`21% - 50%`), and red (`<= 20%`) remaining, switchable between `Remaining` and `Used` views. |
| **Claude Code Integration** | Official `statusLine` telemetry bridge capturing `five_hour` / `seven_day` rate limits, active model, context window %, workspace, and session cost with automatic `~/.claude/settings.json` backup and chaining of any existing statusline. Includes an opt-in manual `/usage` PTY probe. |
| **Antigravity Integration** | Auto-discovers `agy` (including bundled app helpers) and polls official `agy usage --json` on a configurable schedule. Groups Gemini and third-party model pools cleanly and handles Google Workspace informational tiers. |
| **Menu Bar Manager Safe** | Persistent `autosaveName`, deduplicated pre-rasterized `2x` Retina icon rendering, and `Command`-drag passthrough for seamless use with **Ice** and native macOS reordering. |
| **Companion CLI** | Bundles `quotabar-cli` for terminal dashboards, tmux/statuslines, JSON export, and hook lifecycle management. |

---

## Quick Start

### Requirements
- macOS 14 (Sonoma) or newer
- Apple Command Line Tools (`xcode-select --install`) or Xcode with Swift 6+

### Build & Install

```bash
git clone https://github.com/mryoshq/quotabar.git
cd quotabar
./scripts/build-app.sh --install
open ~/Applications/QuotaBar.app
```

Running from `~/Applications/QuotaBar.app` also unlocks **Launch QuotaBar at login** inside Settings.

---

## Provider Setup

### 1. Claude Code (Zero Token Burn)
1. Click QuotaBar in your menu bar and open **Settings** (gear icon) -> **Install Bridge** (or run `quotabar-cli install-claude-hook`).
2. QuotaBar backs up `~/.claude/settings.json` to `~/Library/Application Support/QuotaBar/backups/`, installs `~/.claude/quotabar-statusline.sh`, and preserves/chains any existing `statusLine` command.
3. Start a new `claude` terminal session — every response streams live 5-hour/7-day limits and session metadata into QuotaBar automatically.
4. Optional: click the terminal icon in the Claude card header to run an on-demand local PTY `/usage` check without waiting for a turn.

### 2. Google Antigravity (`agy` CLI)
QuotaBar automatically detects `agy` on your `PATH`, Homebrew, `~/.local/bin`, or bundled app helpers (`/Applications/Gemini.app/Contents/Helpers/agy`, `/Applications/Antigravity.app/...`).

If `agy` is not installed yet:
```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy
```

---

## Companion CLI (`quotabar-cli`)

`quotabar-cli` is bundled inside `QuotaBar.app/Contents/MacOS/quotabar-cli`:

```bash
# Human-readable status for both providers
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli status

# Unified JSON output (ideal for scripts, Raycast, or tmux)
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli status --json

# Probe individual providers directly
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli probe-agy --json
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli probe-claude --json

# Manage the non-destructive Claude Code statusLine bridge
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli install-claude-hook
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli uninstall-claude-hook

# Print discovered CLI binaries and data paths
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli paths
```

---

## Architecture

```text
quotabar/
├── Package.swift                  # SwiftPM multi-target manifest (0 external deps)
├── Sources/
│   ├── QuotaBarCore/              # Shared Sendable models, providers, parsers & hook manager
│   │   ├── Models/                # QuotaModels, AppPaths, SettingsStore
│   │   ├── Providers/             # AntigravityProvider, ClaudeSnapshotProvider, ClaudePTYProbe, ProviderCoordinator
│   │   └── Setup/                 # ClaudeHookManager (atomic install, backup & command chaining)
│   ├── QuotaBarApp/               # Native macOS menu bar agent (AppKit + SwiftUI)
│   │   ├── BrandAssets.swift      # Cached Retina icon & brand mark loader
│   │   ├── MenuBarIconRenderer.swift
│   │   ├── AppDelegate.swift
│   │   ├── PopoverView.swift
│   │   ├── ProviderCardViews.swift
│   │   └── SettingsView.swift
│   └── QuotaBarCLI/               # Companion CLI executable (`quotabar-cli`)
├── Tests/QuotaBarCoreTests/       # Swift Testing unit suite
├── assets/brand/                  # macOS .icns, light/dark wordmarks, OG banner & SVGs
└── scripts/build-app.sh           # Release build, .app packaging & ad-hoc codesigning
```

## Privacy & Security

- **Zero credential storage**: QuotaBar never stores passwords, never reads browser cookies, and never extracts OAuth tokens from macOS Keychain.
- **Zero network calls**: All provider telemetry comes strictly from your local `agy` CLI and Claude Code's official `statusLine` hook.
- **Owner-only local state**: Configuration and snapshots live under `~/Library/Application Support/QuotaBar/` (`0700` directory, `0600` atomic snapshots).

## Development & Testing

```bash
swift test
./scripts/build-app.sh
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines. Licensed under the [MIT License](LICENSE).
