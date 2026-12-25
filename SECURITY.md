# Security & Privacy Policy

## Zero Credential Access

- QuotaBar never asks for account passwords, never reads browser cookies or databases, and never extracts OAuth tokens from macOS Keychain.
- Quota data is read strictly from Claude Code's documented local `statusLine` hook and the official local `agy usage --json` CLI.

## Zero Outbound Networking by Default

- By default, QuotaBar makes zero outbound HTTP requests.
- The optional **Tailscale Relay** feature is off by default and pushes sanitized quota percentages only to the self-hosted URL and bearer token explicitly configured by the user.

## File Permissions

- Local settings, Claude hook backups, and snapshots inside `~/Library/Application Support/QuotaBar/` are created with owner-only permissions (`0700` directories, `0600` files).

## Reporting a Vulnerability

Please open a private security advisory on GitHub at https://github.com/mryoshq/quotabar/security/advisories/new.
