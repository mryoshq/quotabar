import Foundation

public struct AppPaths: Sendable {
    public let appSupportDirectory: URL
    public let claudeSettingsFile: URL
    public let claudeBackupDirectory: URL

    public init(
        appSupportDirectory: URL? = nil,
        claudeSettingsFile: URL? = nil
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaultSupport = home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("QuotaBar", isDirectory: true)

        self.appSupportDirectory = appSupportDirectory ?? defaultSupport
        self.claudeSettingsFile = claudeSettingsFile ?? home
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.json", isDirectory: false)
        self.claudeBackupDirectory = (appSupportDirectory ?? defaultSupport)
            .appendingPathComponent("backups", isDirectory: true)
    }

    public var settingsFile: URL {
        appSupportDirectory.appendingPathComponent("settings.json", isDirectory: false)
    }

    public var claudeStatusLineSnapshotFile: URL {
        appSupportDirectory.appendingPathComponent("claude-statusline.json", isDirectory: false)
    }

    public var claudeBridgeScriptFile: URL {
        claudeSettingsFile
            .deletingLastPathComponent()
            .appendingPathComponent("quotabar-statusline.sh", isDirectory: false)
    }

    public var antigravityStatusLineSnapshotFile: URL {
        appSupportDirectory.appendingPathComponent("antigravity-statusline.json", isDirectory: false)
    }

    public var claudeProbeDirectory: URL {
        appSupportDirectory.appendingPathComponent("claude-probe-cwd", isDirectory: true)
    }

    public func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportDirectory, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: appSupportDirectory.path)
        try fm.createDirectory(at: claudeBackupDirectory, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: claudeBackupDirectory.path)
    }
}

public enum SettingsStore {
    public static func load(paths: AppPaths = AppPaths()) -> QuotaBarSettings {
        guard let data = try? Data(contentsOf: paths.settingsFile) else {
            return QuotaBarSettings()
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(QuotaBarSettings.self, from: data)) ?? QuotaBarSettings()
    }

    public static func save(_ settings: QuotaBarSettings, paths: AppPaths = AppPaths()) throws {
        try paths.ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: paths.settingsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.settingsFile.path)
    }
}
