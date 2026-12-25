# Acknowledgments & Inspiration

## Inspiration

**QuotaBar** is an original clean-room Swift 6 implementation inspired by **[CodexBar](https://github.com/steipete/CodexBar)** by Peter Steinberger and the broader macOS menu bar utility ecosystem.

While QuotaBar shares no source code with CodexBar, CodexBar pioneered the clean menu-bar AI quota tracking workflow that motivated building a zero-dependency native tracker tailored for **Claude Code** and **Google Antigravity**.

## Integrated Local Tools & Companion Suite

- **Claude Code** (`statusLine` hook and local PTY `/usage` output) — Anthropic
- **Google Antigravity** (`agy usage --json`) — Google
- **[Vitals](https://github.com/mryoshq/vitals)** — Companion macOS telemetry app and optional self-hosted Tailscale relay / private `ntfy` stack
- **[Klean](https://github.com/mryoshq/klean)** — Companion macOS menu bar manager (forked from [Ice](https://github.com/jordanbaird/Ice))
