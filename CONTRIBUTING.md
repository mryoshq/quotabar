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
- **Parser & relay tests**: Any update to `AntigravityUsageParser`, `ClaudeStatusLineParser`, `ClaudeUsageTextParser`, `ClaudeHookManager`, or `QuotaBarRelayPublisher` must include unit tests in `Tests/QuotaBarCoreTests/QuotaBarCoreTests.swift`.
- **Menu bar safety**: Avoid unnecessary `NSStatusItem` redraws and preserve `Command`-drag passthrough so menu bar managers (such as [Klean](https://github.com/mryoshq/klean) and [Ice](https://github.com/jordanbaird/Ice)) remain responsive.

## Attribution & Security

- See [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md) for project inspiration ([CodexBar](https://github.com/steipete/CodexBar)) and ecosystem credits.
- See [SECURITY.md](SECURITY.md) for privacy and disclosure policies.
