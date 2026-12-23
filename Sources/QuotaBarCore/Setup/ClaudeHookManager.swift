import Foundation

public struct HookInstallResult: Sendable {
    public let backupPath: URL?
    public let bridgeScriptPath: URL
    public let chainedCommand: String?
}

public enum ClaudeHookManager {
    public static func chainedCommandFile(paths: AppPaths = AppPaths()) -> URL {
        paths.appSupportDirectory.appendingPathComponent("claude-chained-statusline.txt", isDirectory: false)
    }

    public static func isInstalled(paths: AppPaths = AppPaths()) -> Bool {
        guard let command = currentStatusLineCommand(paths: paths) else {
            return false
        }
        return command.contains("quotabar-statusline.sh") || command.contains("claude-statusline-bridge.sh")
    }

    public static func needsPathMigration(paths: AppPaths = AppPaths()) -> Bool {
        guard let command = currentStatusLineCommand(paths: paths) else {
            return false
        }
        return command.contains("claude-statusline-bridge.sh")
    }

    public static func currentStatusLineCommand(paths: AppPaths = AppPaths()) -> String? {
        guard let data = try? Data(contentsOf: paths.claudeSettingsFile),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let statusLine = json["statusLine"] as? [String: Any] else {
            return nil
        }
        return statusLine["command"] as? String
    }

    public static func bridgeScriptContents(paths: AppPaths = AppPaths()) -> String {
        let supportDir = paths.appSupportDirectory.path.replacingOccurrences(of: "\"", with: "\\\"")
        let snapshotPath = paths.claudeStatusLineSnapshotFile.path.replacingOccurrences(of: "\"", with: "\\\"")
        let chainPath = chainedCommandFile(paths: paths).path.replacingOccurrences(of: "\"", with: "\\\"")

        return """
        #!/usr/bin/env bash
        set -eo pipefail

        PAYLOAD="$(cat || true)"
        OUT_DIR="\(supportDir)"
        SNAPSHOT_FILE="\(snapshotPath)"
        CHAIN_FILE="\(chainPath)"

        if [ -n "$PAYLOAD" ]; then
          mkdir -p "$OUT_DIR"
          chmod 700 "$OUT_DIR" 2>/dev/null || true

          TMP_FILE="$OUT_DIR/.claude-statusline.json.$$.tmp"
          printf '%s' "$PAYLOAD" > "$TMP_FILE"
          chmod 600 "$TMP_FILE" 2>/dev/null || true
          mv -f "$TMP_FILE" "$SNAPSHOT_FILE"
        fi

        if [ -f "$CHAIN_FILE" ]; then
          CHAIN_CMD="$(cat "$CHAIN_FILE")"
          if [ -n "$CHAIN_CMD" ]; then
            printf '%s' "$PAYLOAD" | /bin/sh -c "$CHAIN_CMD" || true
            exit 0
          fi
        fi

        if command -v /usr/bin/python3 >/dev/null 2>&1; then
          printf '%s' "$PAYLOAD" | /usr/bin/python3 -c '
        import json, sys
        try:
            d = json.load(sys.stdin)
        except Exception:
            sys.exit(0)
        parts = []
        m = (d.get("model") or {}).get("display_name")
        if m: parts.append(str(m))
        ctx = (d.get("context_window") or {}).get("used_percentage")
        if ctx is not None: parts.append(f"Ctx {ctx:.0f}%")
        rl = d.get("rate_limits") or {}
        fh = (rl.get("five_hour") or {}).get("used_percentage")
        if fh is not None: parts.append(f"5h {max(0, 100 - fh):.0f}% left")
        if parts:
            sys.stdout.write(" | ".join(parts))
        ' 2>/dev/null || true
        fi
        """
    }

    public static func install(paths: AppPaths = AppPaths()) throws -> HookInstallResult {
        try paths.ensureDirectories()
        let fm = FileManager.default

        // 1. Ensure ~/.claude directory exists & write executable bridge script (0700) with no spaces in path.
        let claudeDir = paths.claudeSettingsFile.deletingLastPathComponent()
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)

        let scriptText = bridgeScriptContents(paths: paths)
        try scriptText.write(to: paths.claudeBridgeScriptFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.claudeBridgeScriptFile.path)

        // 2. Back up settings.json if present.
        var backupURL: URL?
        var root: [String: Any] = [:]

        if fm.fileExists(atPath: paths.claudeSettingsFile.path) {
            let existingData = try Data(contentsOf: paths.claudeSettingsFile)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let destBackup = paths.claudeBackupDirectory.appendingPathComponent("claude-settings-\(stamp).json")
            try existingData.write(to: destBackup, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destBackup.path)
            backupURL = destBackup

            if let parsed = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
                root = parsed
            }
        }

        // 3. Preserve any pre-existing custom statusLine command by chaining it.
        var chainedCommand: String?
        if let existingStatusLine = root["statusLine"] as? [String: Any],
           let existingCmd = existingStatusLine["command"] as? String,
           !existingCmd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !existingCmd.contains("quotabar-statusline.sh"),
           !existingCmd.contains("claude-statusline-bridge.sh") {
            chainedCommand = existingCmd
            try existingCmd.write(to: chainedCommandFile(paths: paths), atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: chainedCommandFile(paths: paths).path)
        } else if let existingChain = try? String(contentsOf: chainedCommandFile(paths: paths), encoding: .utf8),
                  !existingChain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chainedCommand = existingChain
        }

        // 4. Update only the statusLine block cleanly (plain unquoted path without spaces).
        root["statusLine"] = [
            "type": "command",
            "command": paths.claudeBridgeScriptFile.path
        ]

        let updatedData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try updatedData.write(to: paths.claudeSettingsFile, options: .atomic)

        // Update persisted settings with chained command metadata.
        var appSettings = SettingsStore.load(paths: paths)
        appSettings.chainedClaudeStatusLineCommand = chainedCommand
        try? SettingsStore.save(appSettings, paths: paths)

        return HookInstallResult(
            backupPath: backupURL,
            bridgeScriptPath: paths.claudeBridgeScriptFile,
            chainedCommand: chainedCommand
        )
    }

    public static func uninstall(paths: AppPaths = AppPaths()) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.claudeSettingsFile.path) else { return }

        let data = try Data(contentsOf: paths.claudeSettingsFile)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        if let existingChain = try? String(contentsOf: chainedCommandFile(paths: paths), encoding: .utf8),
           !existingChain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            root["statusLine"] = [
                "type": "command",
                "command": existingChain
            ]
        } else if let statusLine = root["statusLine"] as? [String: Any],
                  let cmd = statusLine["command"] as? String,
                  (cmd.contains("quotabar-statusline.sh") || cmd.contains("claude-statusline-bridge.sh")) {
            root.removeValue(forKey: "statusLine")
        }

        let updatedData = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try updatedData.write(to: paths.claudeSettingsFile, options: .atomic)

        try? fm.removeItem(at: chainedCommandFile(paths: paths))
        var appSettings = SettingsStore.load(paths: paths)
        appSettings.chainedClaudeStatusLineCommand = nil
        try? SettingsStore.save(appSettings, paths: paths)
    }

    public static func manualSettingsSnippet(paths: AppPaths = AppPaths()) -> String {
        """
        {
          "statusLine": {
            "type": "command",
            "command": "\(paths.claudeBridgeScriptFile.path)"
          }
        }
        """
    }
}
