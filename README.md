# QuotaBar

Native macOS menu bar tracker (inspired by CodexBar) for **Claude Code** and **Google Antigravity** remaining quotas, reset countdowns, and active session status.

## Highlights
- **Native Swift/AppKit/SwiftUI (`0` third-party dependencies)**: Runs quietly in the menu bar (`LSUIElement`), no Dock icon, low memory footprint.
- **CodexBar-style dual stacked micro-bars**: Top bar = 5-hour session, bottom bar = 7-day weekly (switchable between `Bars + %`, `Bars Only`, and `Compact Text`, plus `Remaining %` vs `Used %`).
- **Zero credential storage & zero token burn**:
  - **Claude**: Official Claude Code `statusLine` bridge streams `rate_limits.five_hour`, `rate_limits.seven_day`, model, context window %, workspace, and cost live to an owner-only (`0600`) snapshot. Includes automatic `~/.claude/settings.json` backup and chains any existing custom `statusLine`. Also includes an opt-in manual `/usage` PTY refresh button.
  - **Antigravity**: Queries official `agy usage --json` on a configurable schedule (handles consumer 5h/weekly pools, untouched windows, and Google Workspace informational summaries).
- **Companion CLI (`quotabar-cli`)**: Query unified JSON status or manage the Claude hook straight from your terminal.

## Build & Run
```bash
./scripts/build-app.sh
open dist/QuotaBar.app
```

Install into `~/Applications/QuotaBar.app` (enables Launch at Login):
```bash
./scripts/build-app.sh --install
open ~/Applications/QuotaBar.app
```

## CLI Usage
```bash
./dist/QuotaBar.app/Contents/MacOS/quotabar-cli status
./dist/QuotaBar.app/Contents/MacOS/quotabar-cli status --json
./dist/QuotaBar.app/Contents/MacOS/quotabar-cli install-claude-hook
./dist/QuotaBar.app/Contents/MacOS/quotabar-cli probe-claude
./dist/QuotaBar.app/Contents/MacOS/quotabar-cli paths
```

## Antigravity CLI (`agy`) Setup
If `agy` is not installed yet, install it via Google's official script and sign in:
```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
agy
```

## Run Tests
```bash
swift test
```
