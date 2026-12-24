import Foundation
import QuotaBarCore

@main
struct QuotaBarCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "status"
        let jsonOutput = args.contains("--json")
        let paths = AppPaths()
        let settings = SettingsStore.load(paths: paths)

        switch command {
        case "status":
            let claude = ClaudeSnapshotProvider(paths: paths).readSnapshot()
            let agy = await AntigravityProvider(paths: paths).fetch(customAgyPath: settings.customAgyPath).filtered(for: settings)
            let report = UnifiedStatusReport(claude: claude, antigravity: agy)
            if jsonOutput {
                printJSON(report)
            } else {
                printSnapshot(claude)
                print("")
                printSnapshot(agy)
            }

        case "probe-agy":
            let agy = await AntigravityProvider(paths: paths).fetch(customAgyPath: settings.customAgyPath)
            if jsonOutput {
                printJSON(agy)
            } else {
                printSnapshot(agy)
            }

        case "probe-claude":
            let claude = await ClaudePTYProbe(paths: paths).probe(customClaudePath: settings.customClaudePath)
            if jsonOutput {
                printJSON(claude)
            } else {
                printSnapshot(claude)
            }

        case "install-claude-hook":
            do {
                let result = try ClaudeHookManager.install(paths: paths)
                print("Installed Claude StatusLine bridge.")
                print("  Bridge script : \(result.bridgeScriptPath.path)")
                if let backup = result.backupPath {
                    print("  Settings backup: \(backup.path)")
                }
                if let chained = result.chainedCommand {
                    print("  Chained prior : \(chained)")
                }
            } catch {
                fputs("Error installing Claude hook: \(error.localizedDescription)\n", stderr)
                exit(1)
            }

        case "uninstall-claude-hook":
            do {
                try ClaudeHookManager.uninstall(paths: paths)
                print("Uninstalled Claude StatusLine bridge and restored prior settings.")
            } catch {
                fputs("Error uninstalling Claude hook: \(error.localizedDescription)\n", stderr)
                exit(1)
            }

        case "paths":
            let agyPath = CLIResolver.resolveAgy(customPath: settings.customAgyPath)?.path ?? "(not found)"
            let claudePath = CLIResolver.resolveClaude(customPath: settings.customClaudePath)?.path ?? "(not found)"
            print("App support dir : \(paths.appSupportDirectory.path)")
            print("Claude snapshot : \(paths.claudeStatusLineSnapshotFile.path)")
            print("Claude hook     : \(ClaudeHookManager.isInstalled(paths: paths) ? "installed" : "not installed")")
            print("Detected agy    : \(agyPath)")
            print("Detected claude : \(claudePath)")

        case "-h", "--help", "help":
            printHelp()

        default:
            fputs("Unknown command: \(command)\n\n", stderr)
            printHelp()
            exit(1)
        }
    }

    private static func printHelp() {
        print("""
        quotabar-cli — Unified Claude & Antigravity quota inspector

        Usage:
          quotabar-cli status [--json]            Show Claude snapshot + live Antigravity quota
          quotabar-cli probe-agy [--json]         Query `agy usage --json` directly
          quotabar-cli probe-claude [--json]      Run opt-in local PTY `/usage` check for Claude
          quotabar-cli install-claude-hook        Safely install Claude statusLine bridge (with backup)
          quotabar-cli uninstall-claude-hook      Remove bridge and restore previous statusLine
          quotabar-cli paths                      Show detected CLIs and local data paths
        """)
    }

    private static func printSnapshot(_ snapshot: ProviderSnapshot) {
        let now = Date()
        let plan = snapshot.planLabel.map { " (\($0))" } ?? ""
        print("[\(snapshot.provider.displayName)\(plan)]  status=\(snapshot.status.rawValue)  source=\(snapshot.sourceLabel)")
        for window in snapshot.windows {
            let rem = window.remainingPercent(at: now)
            let used = window.usedPercent(at: now)
            print("  - \(window.label): \(rem)% left (\(used)% used) | \(window.countdownText(at: now))")
        }
        if let session = snapshot.session {
            var bits: [String] = []
            if let model = session.modelName { bits.append(model) }
            if let ctx = session.contextUsedPercent { bits.append(String(format: "Ctx %.0f%%", ctx)) }
            if let cost = session.totalCostUSD { bits.append(String(format: "$%.2f", cost)) }
            if let ws = session.workspaceName { bits.append("ws:\(ws)") }
            if !bits.isEmpty {
                print("  Session: \(bits.joined(separator: " · "))")
            }
        }
        if let msg = snapshot.statusMessage, !msg.isEmpty {
            print("  Note: \(msg)")
        }
    }

    private static func printJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(value),
           let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    }
}
