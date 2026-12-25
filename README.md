<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/brand/quotabar-horizontal-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/brand/quotabar-horizontal-light-transparent.png">
  <img alt="QuotaBar" src="assets/brand/quotabar-horizontal-dark.png" width="400">
</picture>

<h3>Your Claude Code &amp; Google Antigravity limits, always one glance away.</h3>

<p>
  A native macOS menu bar tracker inspired by <a href="https://github.com/steipete/CodexBar">CodexBar</a> — built clean-room in pure Swift with zero dependencies, zero credential storage, and zero token burn.
</p>

<p>
  <a href="https://github.com/mryoshq/quotabar/releases/latest"><img alt="Release v1.2.0" src="https://img.shields.io/badge/Release-v1.2.0-0ea5e9?style=flat-square"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0f172a?style=flat-square&logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6.0-f05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Zero Dependencies" src="https://img.shields.io/badge/Dependencies-0-06b6d4?style=flat-square">
  <img alt="App Size" src="https://img.shields.io/badge/Bundle-~2%20MB-6366f1?style=flat-square">
  <img alt="License MIT" src="https://img.shields.io/badge/License-MIT-22c55e?style=flat-square">
</p>

<p>
  <a href="#showcase">Showcase</a> &middot;
  <a href="#menu-bar-styles">Menu Bar Styles</a> &middot;
  <a href="#quick-start">Quick Start</a> &middot;
  <a href="#provider-setup">Provider Setup</a> &middot;
  <a href="#companion-cli">CLI</a> &middot;
  <a href="#privacy--security">Privacy</a>
</p>

</div>

---

## Showcase

<div align="center">
  <img alt="QuotaBar Dashboard, Settings, and live macOS menu bar" src="assets/screenshots/hero-showcase.png" width="880">
</div>

<br>

<table>
  <tr>
    <td width="50%" valign="top">
      <strong>Native &amp; Featherweight</strong><br>
      Pure Swift 6 (<code>AppKit</code> + <code>SwiftUI</code>) with zero third-party packages. Compiles in seconds with Apple Command Line Tools into a <code>~2 MB</code> menu bar agent with no Dock icon and no Electron overhead.
    </td>
    <td width="50%" valign="top">
      <strong>Zero Token Burn &amp; Zero Passwords</strong><br>
      Streams live limits from Claude Code's official <code>statusLine</code> hook and polls Antigravity's official <code>agy usage --json</code>. Never scrapes browser cookies or extracts Keychain credentials.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <strong>Instant Color Alerts, Pace ETA &amp; Notifications</strong><br>
      Every meter tints independently by remaining capacity — <strong>green</strong> (&gt;50%), <strong>orange</strong> (21–50%), and <strong>red</strong> (&le;20%) — with live countdowns, burn-rate pace ETA, automatic rollover, and opt-in macOS alerts on low quota or resets.
    </td>
    <td width="50%" valign="top">
      <strong>Built for Notched Bars &amp; Klean / Ice</strong><br>
      Persistent <code>autosaveName</code>, deduplicated pre-rasterized <code>2x</code> Retina icons, and <code>Command</code>-drag passthrough ensure smooth reordering in native macOS and menu bar managers like <a href="https://github.com/mryoshq/klean"><strong>Klean</strong></a> and <strong>Ice</strong>.
    </td>
  </tr>
</table>

---

## Menu Bar Styles

Pick how much information lives in your menu bar — from full dual-window telemetry to a single minimal Q-gauge icon:

<div align="center">
  <img alt="QuotaBar Menu Bar Styles: Bars + %, Bars, Text, and Logo" src="assets/screenshots/menubar-styles.png" width="880">
</div>

<br>

| Style | What Shows in the Menu Bar | Best For |
| :--- | :--- | :--- |
| **`Bars + %`** | Stacked dual micro-bars (top = 5h session, bottom = 7d weekly) + primary `%` | Instant numeric & visual awareness across both providers |
| **`Bars`** | Stacked dual micro-bars only (no text, no logo) | Crowded notched MacBook menu bars |
| **`Text`** | Compact tabular percentages (`C 92% \| A 18%`) | Minimal numeric readout |
| **`Logo`** | Centered Retina Q-gauge icon only (auto-tints orange/red on low quota) | Zero visual clutter; also activates automatically if both provider toggles are off |

---

## Quick Start

Requires **macOS 14 (Sonoma)+** (Apple Silicon).

### Install via Homebrew (Recommended)

```bash
brew install --cask mryoshq/tap/quotabar
```

This installs `/Applications/QuotaBar.app` and links `quotabar-cli` into your `PATH`.

*(If Homebrew prompts about third-party tap trust, run `brew trust mryoshq/tap` first. Because QuotaBar is open-source and ad-hoc signed, if macOS Gatekeeper flags first launch, clear quarantine once with `xattr -dr com.apple.quarantine /Applications/QuotaBar.app`.)*

You can also download `QuotaBar-1.2.0-arm64.dmg` directly from [GitHub Releases](https://github.com/mryoshq/quotabar/releases/latest).

### Build From Source

Requires Apple Command Line Tools (`xcode-select --install`) — no Xcode IDE needed:

```bash
git clone https://github.com/mryoshq/quotabar.git
cd quotabar
./scripts/build-app.sh --install
open ~/Applications/QuotaBar.app
```

> **Tip**: Running from `/Applications/QuotaBar.app` or `~/Applications/QuotaBar.app` enables the **Launch QuotaBar at login** toggle in Settings (`SMAppService`).

---

## Provider Setup

### Claude Code
1. Open QuotaBar -> **Settings** (gear icon) -> click **Install Bridge** (or run `quotabar-cli install-claude-hook`).
2. QuotaBar backs up `~/.claude/settings.json` automatically, writes `~/.claude/quotabar-statusline.sh`, and **chains any existing `statusLine` command** so your current terminal bar keeps working untouched.
3. Open a fresh `claude` terminal session — every turn streams live `five_hour` & `seven_day` limits, active model, context window %, workspace, and session cost into QuotaBar at zero extra cost.
4. Need a refresh before sending a message? Click the **terminal icon** on the Claude card for an opt-in, bounded local PTY `/usage` check.

### Google Antigravity
QuotaBar auto-discovers `agy` across `PATH`, Homebrew, `~/.local/bin`, and bundled app helpers (`/Applications/Gemini.app/Contents/Helpers/agy`, `/Applications/Antigravity.app/...`), focusing cleanly on native **Gemini Models** by default (with an optional Settings toggle if you also want to display third-party Claude/GPT pools inside Antigravity).

If `agy` is not installed yet:
```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy
```

---

### Tailscale Relay & Private `ntfy` Alerts (Optional)
QuotaBar pairs with the self-hosted [Vitals Tailscale Relay](https://github.com/mryoshq/vitals/tree/master/relay) so you can view live Claude & Antigravity limits plus your active Claude session strip on your iPhone and receive actionable private `ntfy` push notifications on early burn-pace warnings, low quota (<= 20%), or window resets. Open **QuotaBar -> Settings -> Tailscale Relay**, enable **Push to relay**, and enter the same Relay URL and `VITALS_INGEST_TOKEN` configured in Vitals.

---

## Companion CLI

`quotabar-cli` ships inside the app bundle for scripts, tmux bars, Raycast, and debugging:

```bash
# Unified dashboard in your terminal
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli status

# Machine-readable JSON output for both providers
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli status --json

# Probe providers individually or inspect discovered paths
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli probe-agy --json
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli probe-claude --json
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli paths

# Install / cleanly uninstall the Claude statusLine bridge
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli install-claude-hook
~/Applications/QuotaBar.app/Contents/MacOS/quotabar-cli uninstall-claude-hook
```

---

## Privacy & Security

- **Zero credentials handled**: QuotaBar never asks for passwords, never touches browser cookies, and never reads OAuth tokens from macOS Keychain.
- **Zero outbound networking by default**: QuotaBar makes zero outbound HTTP requests unless you explicitly enable the opt-in **Tailscale Relay** in Settings to push snapshots to your own self-hosted relay URL.
- **Locked-down local files**: Settings, backups, and snapshots are stored atomically inside `~/Library/Application Support/QuotaBar/` (`0700` directory, `0600` files).

---

<details>
<summary><strong>Architecture &amp; Project Structure</strong></summary>

<br>

```text
quotabar/
├── Package.swift                  # SwiftPM manifest (macOS 14+, Swift 6, 0 external deps)
├── Sources/
│   ├── QuotaBarCore/              # Shared Sendable engine for App + CLI
│   │   ├── Models/                # QuotaModels, AppPaths, SettingsStore
│   │   ├── Providers/             # AntigravityProvider, ClaudeSnapshotProvider, ClaudePTYProbe, ProviderCoordinator
│   │   └── Setup/                 # ClaudeHookManager (atomic install, backup & chaining)
│   ├── QuotaBarApp/               # Native menu bar agent (AppKit + SwiftUI)
│   │   ├── BrandAssets.swift      # Cached Retina Q-gauge & wordmark loader
│   │   ├── MenuBarIconRenderer.swift
│   │   ├── AppDelegate.swift
│   │   ├── PopoverView.swift
│   │   ├── ProviderCardViews.swift
│   │   └── SettingsView.swift
│   └── QuotaBarCLI/               # Companion CLI (`quotabar-cli`)
├── Tests/QuotaBarCoreTests/       # Swift Testing unit suite (parsers, rollover, hook chaining)
├── assets/
│   ├── brand/                     # QuotaBar.icns, wordmarks, transparent marks, OG preview & SVGs
│   └── screenshots/               # Retina showcase renders
└── scripts/build-app.sh           # Release build, .app packaging & ad-hoc codesigning
```

</details>

<details>
<summary><strong>Development &amp; Testing</strong></summary>

<br>

```bash
# Run the Swift Testing suite
swift test

# Build dist/QuotaBar.app locally (without overwriting ~/Applications)
./scripts/build-app.sh
open dist/QuotaBar.app

# Build and install to ~/Applications/QuotaBar.app
./scripts/build-app.sh --install

# Package DMG, ZIP, SHA256SUMS.txt, and Homebrew Cask (dist/release/)
./scripts/release.sh 1.2.0
```

See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md), [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md), and [SECURITY.md](SECURITY.md) for engineering guidelines, upstream inspiration ([CodexBar](https://github.com/steipete/CodexBar)), and privacy guarantees.

</details>

---

<div align="center">
  <img alt="QuotaBar Mark" src="assets/brand/quotabar-mark-256px.png" width="32"><br>
  <sub>Released under the <a href="LICENSE">MIT License</a>.</sub>
</div>
