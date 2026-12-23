import Foundation

public enum ClaudeStatusLineParser {
    public static func parse(
        data: Data,
        fetchedAt: Date = Date()
    ) -> ProviderSnapshot {
        let rawString = String(data: data, encoding: .utf8) ?? ""
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderSnapshot(
                provider: .claude,
                status: .error,
                sourceLabel: "StatusLine Live",
                statusMessage: "Invalid JSON in Claude statusLine snapshot.",
                fetchedAt: fetchedAt,
                rawDiagnostic: rawString
            )
        }

        let effectiveTime = extractCapturedAt(from: root) ?? fetchedAt
        var windows: [QuotaWindow] = []

        if let rateLimits = root["rate_limits"] as? [String: Any] {
            if let fiveHour = rateLimits["five_hour"] as? [String: Any],
               let usedPct = extractDouble(from: fiveHour, keys: ["used_percentage", "usedPercentage"]) {
                windows.append(QuotaWindow(
                    id: "five_hour",
                    label: "5-Hour Session",
                    kind: .session,
                    usedFraction: usedPct / 100.0,
                    resetsAt: extractResetDate(from: fiveHour)
                ))
            }

            if let sevenDay = rateLimits["seven_day"] as? [String: Any],
               let usedPct = extractDouble(from: sevenDay, keys: ["used_percentage", "usedPercentage"]) {
                windows.append(QuotaWindow(
                    id: "seven_day",
                    label: "7-Day Weekly",
                    kind: .weekly,
                    usedFraction: usedPct / 100.0,
                    resetsAt: extractResetDate(from: sevenDay)
                ))
            }
        }

        let modelDict = root["model"] as? [String: Any]
        let modelName = (modelDict?["display_name"] as? String)
            ?? (modelDict?["id"] as? String)
            ?? (root["model"] as? String)

        let contextDict = root["context_window"] as? [String: Any]
        let contextPct = contextDict.flatMap { extractDouble(from: $0, keys: ["used_percentage", "usedPercentage"]) }
        let contextSize = contextDict.flatMap { ($0["context_window_size"] as? NSNumber)?.intValue }

        let costDict = root["cost"] as? [String: Any]
        let costUSD = costDict.flatMap { extractDouble(from: $0, keys: ["total_cost_usd", "totalCostUsd"]) }

        let workspaceDict = root["workspace"] as? [String: Any]
        let workspacePath = (workspaceDict?["current_dir"] as? String)
            ?? (workspaceDict?["project_dir"] as? String)
            ?? (root["cwd"] as? String)
        let workspaceName = workspacePath.map { URL(fileURLWithPath: $0).lastPathComponent }

        let sessionId = root["session_id"] as? String

        let hasSessionData = modelName != nil || contextPct != nil || costUSD != nil || workspaceName != nil
        let session: ActiveSessionInfo? = hasSessionData ? ActiveSessionInfo(
            sessionId: sessionId,
            modelName: modelName,
            contextUsedPercent: contextPct,
            contextWindowTokens: contextSize,
            totalCostUSD: costUSD,
            workspaceName: workspaceName,
            workspacePath: workspacePath,
            updatedAt: effectiveTime
        ) : nil

        let statusMessage: String? = windows.isEmpty
            ? "Session telemetry active. Subscription rate limits populate after the first response (Pro/Max plans only)."
            : nil

        return ProviderSnapshot(
            provider: .claude,
            status: .ready,
            sourceLabel: "StatusLine Live",
            planLabel: windows.isEmpty ? "Claude Code" : "Claude Subscription",
            statusMessage: statusMessage,
            windows: windows,
            session: session,
            fetchedAt: effectiveTime,
            rawDiagnostic: rawString
        )
    }

    private static func extractCapturedAt(from root: [String: Any]) -> Date? {
        if let num = root["_quotabar_captured_at"] as? NSNumber {
            return Date(timeIntervalSince1970: num.doubleValue)
        }
        return nil
    }

    private static func extractDouble(from dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let num = dict[key] as? NSNumber { return num.doubleValue }
            if let str = dict[key] as? String, let val = Double(str) { return val }
        }
        return nil
    }

    private static func extractResetDate(from dict: [String: Any]) -> Date? {
        if let num = dict["resets_at"] as? NSNumber {
            let val = num.doubleValue
            return Date(timeIntervalSince1970: val > 10_000_000_000 ? val / 1000.0 : val)
        }
        if let str = dict["resets_at"] as? String {
            if let date = AntigravityUsageParser.parseISO8601(str) { return date }
            if let val = Double(str) {
                return Date(timeIntervalSince1970: val > 10_000_000_000 ? val / 1000.0 : val)
            }
        }
        return nil
    }
}

public struct ClaudeSnapshotProvider: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func readSnapshot() -> ProviderSnapshot {
        let now = Date()
        let snapshotURL = paths.claudeStatusLineSnapshotFile

        if let data = try? Data(contentsOf: snapshotURL), !data.isEmpty {
            let mtime = (try? snapshotURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            return ClaudeStatusLineParser.parse(data: data, fetchedAt: mtime)
        }

        if ClaudeHookManager.isInstalled(paths: paths) {
            return ProviderSnapshot(
                provider: .claude,
                status: .awaitingActivity,
                sourceLabel: "StatusLine Bridge",
                statusMessage: "Bridge installed — send a message in Claude Code (or click Refresh /usage) to load live limits.",
                fetchedAt: now
            )
        }

        return ProviderSnapshot(
            provider: .claude,
            status: .notConfigured,
            sourceLabel: "Setup Needed",
            statusMessage: "Enable the zero-token StatusLine bridge in Settings, or use manual Refresh /usage.",
            fetchedAt: now
        )
    }
}

public final class DirectoryChangeWatcher: @unchecked Sendable {
    private let directoryURL: URL
    private let queue = DispatchQueue(label: "com.quotabar.dirwatcher", qos: .utility)
    private var fileDescriptor: CInt = -1
    private var source: DispatchSourceFileSystemObject?
    private var pendingDebounce: DispatchWorkItem?
    private let onChange: @Sendable () -> Void

    public init(directoryURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.directoryURL = directoryURL
        self.onChange = onChange
    }

    public func start() {
        stop()
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        fileDescriptor = open(directoryURL.path, O_EVTONLY)
        guard fileDescriptor >= 0 else { return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor,
            eventMask: [.write, .rename, .attrib, .extend],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.pendingDebounce?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.onChange()
            }
            self.pendingDebounce = work
            self.queue.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        let fd = fileDescriptor
        src.setCancelHandler {
            close(fd)
        }
        self.source = src
        src.resume()
    }

    public func stop() {
        pendingDebounce?.cancel()
        pendingDebounce = nil
        if let source {
            source.cancel()
            self.source = nil
            self.fileDescriptor = -1
        } else if fileDescriptor >= 0 {
            close(fileDescriptor)
            fileDescriptor = -1
        }
    }

    deinit {
        stop()
    }
}
