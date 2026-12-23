# Contributing to QuotaBar

Contributions, parser updates for newer CLI schemas, and macOS polish improvements are welcome.

## Local Setup

```bash
swift test
./scripts/build-app.sh
open dist/QuotaBar.app
```

## Engineering Guidelines

- **Zero external dependencies**: Keep `Package.swift` free of third-party packages unless strictly necessary.
- **Swift 6 strict concurrency**: All shared models and providers in `QuotaBarCore` must stay cleanly `Sendable`.
- **Privacy first**: Never read browser cookies, Keychain credentials, or private undocumented endpoints. Use official documented CLI/hook surfaces only.
- **Parser tests**: Any update to `AntigravityUsageParser`, `ClaudeStatusLineParser`, `ClaudeUsageTextParser`, or `ClaudeHookManager` must include unit tests in `Tests/QuotaBarCoreTests/QuotaBarCoreTests.swift`.
- **Menu bar safety**: Avoid unnecessary `NSStatusItem` redraws and preserve `Command`-drag passthrough so menu bar managers (such as Ice) remain responsive.
