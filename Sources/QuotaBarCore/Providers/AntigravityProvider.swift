import Foundation

public enum AntigravityUsageParser {
    private static let untouchedThreshold = Date(timeIntervalSince1970: 86_400 * 365) // 1971-01-01

    public static func parse(
        rawOutput: String,
        stderr: String = "",
        fetchedAt: Date = Date()
    ) -> ProviderSnapshot {
        let cleaned = TextSanitizer.stripANSI(rawOutput).trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedDiagnostic = [cleaned, TextSanitizer.stripANSI(stderr).trimmingCharacters(in: .whitespacesAndNewlines)]
            .filter { !$0.isEmpty }
            .joined(separator: "\n---\n")

        guard let jsonObject = extractJSONObject(from: cleaned) else {
            if let authIssue = detectAuthOrApiKeyIssue(cleaned: cleaned, stderr: stderr) {
                return ProviderSnapshot(
                    provider: .antigravity,
                    status: .authRequired,
                    sourceLabel: "agy CLI",
                    statusMessage: authIssue,
                    fetchedAt: fetchedAt,
                    rawDiagnostic: combinedDiagnostic
                )
            }
            if !cleaned.isEmpty {
                return ProviderSnapshot(
                    provider: .antigravity,
                    status: .error,
                    sourceLabel: "agy CLI",
                    statusMessage: "Could not parse JSON from `agy usage --json`. Inspect raw output in Diagnostics.",
                    fetchedAt: fetchedAt,
                    rawDiagnostic: combinedDiagnostic
                )
            }
            return ProviderSnapshot(
                provider: .antigravity,
                status: .error,
                sourceLabel: "agy CLI",
                statusMessage: summarizeErrorLine(stderr) ?? "Empty response from `agy usage --json`.",
                fetchedAt: fetchedAt,
                rawDiagnostic: combinedDiagnostic
            )
        }

        let payload = unwrapEnvelope(jsonObject)
        let planLabel = extractString(in: payload, keys: ["plan", "plan_name", "planName", "tier", "account_tier", "accountTier"])
            ?? extractString(in: jsonObject, keys: ["plan", "tier"])
        let infoMessage = extractString(in: payload, keys: ["message", "summary", "notice", "description"])
            ?? extractString(in: jsonObject, keys: ["message", "error"])

        if let commandObj = jsonObject["command"] as? [String: Any],
           let statusStr = commandObj["status"] as? String,
           statusStr.uppercased() != "SUCCESS" && statusStr.uppercased() != "OK" {
            let msg = infoMessage ?? "agy usage returned status: \(statusStr)"
            let lower = msg.lowercased()
            let status: ProviderStatus = (lower.contains("login") || lower.contains("auth") || lower.contains("sign in"))
                ? .authRequired
                : .error
            return ProviderSnapshot(
                provider: .antigravity,
                status: status,
                sourceLabel: "agy CLI",
                planLabel: planLabel,
                statusMessage: msg,
                fetchedAt: fetchedAt,
                rawDiagnostic: combinedDiagnostic
            )
        }

        let windows = extractWindows(from: payload)
        if !windows.isEmpty {
            return ProviderSnapshot(
                provider: .antigravity,
                status: .ready,
                sourceLabel: "agy CLI",
                planLabel: planLabel,
                statusMessage: nil,
                windows: windows,
                fetchedAt: fetchedAt,
                rawDiagnostic: combinedDiagnostic
            )
        }

        // Google Workspace Team / PAYG accounts return informational summaries without 5h/weekly consumer buckets.
        if let infoMessage, !infoMessage.isEmpty {
            return ProviderSnapshot(
                provider: .antigravity,
                status: .informational,
                sourceLabel: "agy CLI",
                planLabel: planLabel ?? "Workspace / Shared Quota",
                statusMessage: infoMessage,
                fetchedAt: fetchedAt,
                rawDiagnostic: combinedDiagnostic
            )
        }

        return ProviderSnapshot(
            provider: .antigravity,
            status: .informational,
            sourceLabel: "agy CLI",
            planLabel: planLabel,
            statusMessage: "No numeric quota buckets returned by `agy usage --json`. Check Diagnostics for the raw payload.",
            fetchedAt: fetchedAt,
            rawDiagnostic: combinedDiagnostic
        )
    }

    private static func summarizeErrorLine(_ stderr: String) -> String? {
        let lines = TextSanitizer.stripANSI(stderr)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let candidate = lines.last(where: { !$0.hasPrefix("|") && !$0.hasPrefix("Wraps:") && !$0.hasPrefix("--") }) ?? lines.last else {
            return nil
        }
        if candidate.count <= 160 {
            return candidate
        }
        return String(candidate.prefix(157)) + "…"
    }

    private static func detectAuthOrApiKeyIssue(cleaned: String, stderr: String) -> String? {
        let lower = (cleaned + "\n" + stderr).lowercased()
        if lower.contains("api key") && (lower.contains("unavailable") || lower.contains("not supported") || lower.contains("ai studio")) {
            return "Signed in with a raw Gemini API key. `agy usage` requires a Google account plan; check API-key quota in Google AI Studio."
        }
        if lower.contains("not logged in") || lower.contains("not authenticated") || lower.contains("sign in") || lower.contains("run `agy login`") {
            return "Not signed in to `agy`. Run `agy` in Terminal to authenticate with Google."
        }
        return nil
    }

    private static func extractJSONObject(from text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        let slice = String(text[start...end])
        guard let data = slice.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parsed
    }

    private static func unwrapEnvelope(_ root: [String: Any]) -> [String: Any] {
        if let command = root["command"] as? [String: Any] {
            if let data = command["data"] as? [String: Any] {
                return data
            }
            return command
        }
        if let data = root["data"] as? [String: Any] {
            return data
        }
        return root
    }

    private static func extractWindows(from payload: [String: Any]) -> [QuotaWindow] {
        var result: [QuotaWindow] = []

        if let groups = payload["groups"] as? [[String: Any]] {
            for (gIndex, group) in groups.enumerated() {
                let groupId = (group["id"] as? String) ?? "group-\(gIndex)"
                let rawGroupTitle = (group["name"] as? String)
                    ?? (group["label"] as? String)
                    ?? stripGroupPrefix(group["description"] as? String)
                    ?? groupId
                let groupLabel = cleanLabel(rawGroupTitle)

                if let buckets = group["buckets"] as? [[String: Any]] {
                    var groupWindows: [QuotaWindow] = []
                    for (bIndex, bucket) in buckets.enumerated() {
                        if let window = parseBucket(
                            bucket,
                            groupId: groupId,
                            groupLabel: groupLabel,
                            index: bIndex,
                            totalBuckets: buckets.count
                        ) {
                            groupWindows.append(window)
                        }
                    }
                    // Keep 5-Hour above Weekly inside each model group while preserving group order.
                    groupWindows.sort { windowSortRank($0.kind) < windowSortRank($1.kind) }
                    result.append(contentsOf: groupWindows)
                } else if let window = parseBucket(
                    group,
                    groupId: groupId,
                    groupLabel: groupLabel,
                    index: 0,
                    totalBuckets: 1
                ) {
                    result.append(window)
                }
            }
        }

        if result.isEmpty,
           let buckets = (payload["buckets"] as? [[String: Any]])
               ?? (payload["quotas"] as? [[String: Any]])
               ?? (payload["pools"] as? [[String: Any]])
               ?? (payload["models"] as? [[String: Any]]) {
            for (index, bucket) in buckets.enumerated() {
                if let window = parseBucket(
                    bucket,
                    groupId: "quota",
                    groupLabel: nil,
                    index: index,
                    totalBuckets: buckets.count
                ) {
                    result.append(window)
                }
            }
            result.sort { windowSortRank($0.kind) < windowSortRank($1.kind) }
        }

        return result
    }

    private static func windowSortRank(_ kind: WindowKind) -> Int {
        switch kind {
        case .session: return 0
        case .weekly: return 1
        case .pool: return 2
        case .credits: return 3
        }
    }

    private static func parseBucket(
        _ dict: [String: Any],
        groupId: String,
        groupLabel: String?,
        index: Int,
        totalBuckets: Int
    ) -> QuotaWindow? {
        guard let usedFraction = extractUsedFraction(from: dict) else {
            return nil
        }

        let bucketId = (dict["id"] as? String)
            ?? (dict["bucket_id"] as? String)
            ?? (dict["model_id"] as? String)
            ?? (dict["modelId"] as? String)
            ?? "bucket-\(index)"
        let windowHint = (dict["window"] as? String) ?? ""
        let rawBucketLabel = (dict["label"] as? String)
            ?? (dict["name"] as? String)
            ?? (dict["pool_name"] as? String)
            ?? (dict["poolName"] as? String)
            ?? (dict["model"] as? String)
            ?? (dict["description"] as? String)
            ?? bucketId

        let kind = inferKind(bucketId: bucketId, windowHint: windowHint, label: rawBucketLabel, groupLabel: groupLabel)
        let displayLabel = formatWindowLabel(
            groupLabel: groupLabel,
            bucketLabel: cleanLabel(rawBucketLabel),
            windowHint: windowHint,
            kind: kind,
            totalBuckets: totalBuckets
        )

        let parsedReset = extractDate(from: dict, keys: ["reset_time", "resetTime", "resets_at", "resetsAt"])
        let isUntouched: Bool
        let resetDate: Date?
        if let parsedReset, parsedReset < untouchedThreshold {
            isUntouched = true
            resetDate = nil
        } else if parsedReset == nil && usedFraction <= 0.0001 {
            isUntouched = true
            resetDate = nil
        } else {
            isUntouched = false
            resetDate = parsedReset
        }

        return QuotaWindow(
            id: "\(groupId):\(bucketId)",
            label: displayLabel,
            groupName: groupLabel,
            kind: kind,
            usedFraction: usedFraction,
            resetsAt: resetDate,
            isUntouched: isUntouched
        )
    }

    private static func extractUsedFraction(from dict: [String: Any]) -> Double? {
        if let remaining = extractDouble(from: dict, keys: ["remaining_fraction", "remainingFraction"]) {
            return clamp(1.0 - remaining)
        }
        if let used = extractDouble(from: dict, keys: ["used_fraction", "usedFraction"]) {
            return clamp(used)
        }
        if let remainingPct = extractDouble(from: dict, keys: ["remaining_percentage", "remainingPercentage", "remaining_percent"]) {
            return clamp(1.0 - (remainingPct / 100.0))
        }
        if let usedPct = extractDouble(from: dict, keys: ["used_percentage", "usedPercentage", "used_percent"]) {
            return clamp(usedPct / 100.0)
        }
        return nil
    }

    private static func inferKind(bucketId: String, windowHint: String, label: String, groupLabel: String?) -> WindowKind {
        let hint = windowHint.lowercased()
        if hint == "5h" || hint.contains("five") || hint.contains("session") { return .session }
        if hint == "weekly" || hint == "7d" || hint.contains("week") { return .weekly }

        let combined = "\(bucketId) \(label) \(groupLabel ?? "")".lowercased()
        if combined.contains("credit") { return .credits }
        if combined.contains("week") || combined.contains("7d") || combined.contains("7-day") || combined.contains("seven_day") || combined.contains("seven day") {
            return .weekly
        }
        if combined.contains("5h") || combined.contains("5-hour") || combined.contains("5 hour") || combined.contains("five_hour") || combined.contains("five hour") || combined.contains("session") || combined.contains("primary") || combined.contains("short") {
            return .session
        }
        return .pool
    }

    private static func formatWindowLabel(
        groupLabel: String?,
        bucketLabel: String,
        windowHint: String,
        kind: WindowKind,
        totalBuckets: Int
    ) -> String {
        let shortGroup = groupLabel.map { shortenGroupName($0) }
        if totalBuckets <= 1, let shortGroup, !shortGroup.isEmpty {
            return shortGroup
        }

        let lower = "\(windowHint) \(bucketLabel)".lowercased()
        let niceBucket: String
        if kind == .session || lower.contains("5h") || lower.contains("five hour") || lower.contains("five_hour") || lower.contains("primary") {
            niceBucket = "5-Hour"
        } else if kind == .weekly || lower.contains("week") || lower.contains("7d") || lower.contains("seven day") {
            niceBucket = "Weekly"
        } else {
            niceBucket = bucketLabel
        }

        // When grouped in UI, keep the bucket label concise ("5-Hour", "Weekly"); if ungrouped, include group name.
        if let shortGroup, !shortGroup.isEmpty {
            return niceBucket
        }
        return niceBucket
    }

    private static func stripGroupPrefix(_ text: String?) -> String? {
        guard var s = text?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        let prefixes = ["Models within this group:", "Models in this group:"]
        for prefix in prefixes {
            if s.lowercased().hasPrefix(prefix.lowercased()) {
                s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s.isEmpty ? nil : s
    }

    private static func shortenGroupName(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 26 { return trimmed }
        if let firstSegment = trimmed.split(separator: "(").first {
            let candidate = firstSegment.trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty && candidate.count <= 26 { return candidate }
        }
        return String(trimmed.prefix(25)) + "…"
    }

    private static func cleanLabel(_ text: String) -> String {
        text.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func extractDouble(from dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let num = dict[key] as? NSNumber {
                return num.doubleValue
            }
            if let str = dict[key] as? String, let val = Double(str) {
                return val
            }
        }
        return nil
    }

    private static func extractDate(from dict: [String: Any], keys: [String]) -> Date? {
        for key in keys {
            if let str = dict[key] as? String, !str.isEmpty {
                if let date = parseISO8601(str) { return date }
                if let num = Double(str) { return parseEpoch(num) }
            }
            if let num = dict[key] as? NSNumber {
                return parseEpoch(num.doubleValue)
            }
        }
        return nil
    }

    public static func parseISO8601(_ str: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: str) { return date }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: str)
    }

    private static func parseEpoch(_ value: Double) -> Date {
        // Handle milliseconds vs seconds
        let seconds = value > 10_000_000_000 ? value / 1000.0 : value
        return Date(timeIntervalSince1970: seconds)
    }

    private static func clamp(_ v: Double) -> Double {
        min(max(v, 0.0), 1.0)
    }
}

public struct AntigravityProvider: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
    }

    public func fetch(customAgyPath: String = "") async -> ProviderSnapshot {
        let now = Date()

        guard let agyURL = CLIResolver.resolveAgy(customPath: customAgyPath) else {
            // Check optional statusline snapshot fallback if user piped one externally.
            if let fallback = readLocalFallbackSnapshot(now: now) {
                return fallback
            }
            return ProviderSnapshot(
                provider: .antigravity,
                status: .cliMissing,
                sourceLabel: "agy CLI",
                statusMessage: "Antigravity CLI (`agy`) not found. Install it or set its path in Settings.",
                fetchedAt: now,
                rawDiagnostic: "Searched PATH, /opt/homebrew/bin, /usr/local/bin, ~/.local/bin, ~/.antigravity/bin, and /Applications."
            )
        }

        do {
            let result = try await ProcessRunner.run(
                executable: agyURL,
                arguments: ["usage", "--json"],
                timeout: 15.0
            )

            if result.timedOut {
                return ProviderSnapshot(
                    provider: .antigravity,
                    status: .error,
                    sourceLabel: "agy CLI",
                    statusMessage: "`agy usage --json` timed out after 15s.",
                    fetchedAt: now,
                    rawDiagnostic: "Binary: \(agyURL.path)\nStderr: \(result.stderrString)"
                )
            }

            let parsed = AntigravityUsageParser.parse(
                rawOutput: result.stdoutString,
                stderr: result.stderrString,
                fetchedAt: now
            )
            if result.exitCode != 0 && parsed.status == .error && parsed.rawDiagnostic == nil {
                return ProviderSnapshot(
                    provider: .antigravity,
                    status: .error,
                    sourceLabel: "agy CLI",
                    statusMessage: "`agy usage --json` exited with status \(result.exitCode).",
                    fetchedAt: now,
                    rawDiagnostic: "Binary: \(agyURL.path)\nStdout: \(result.stdoutString)\nStderr: \(result.stderrString)"
                )
            }
            return parsed
        } catch {
            return ProviderSnapshot(
                provider: .antigravity,
                status: .error,
                sourceLabel: "agy CLI",
                statusMessage: "Failed to launch `agy`: \(error.localizedDescription)",
                fetchedAt: now,
                rawDiagnostic: "Binary: \(agyURL.path)"
            )
        }
    }

    private func readLocalFallbackSnapshot(now: Date) -> ProviderSnapshot? {
        guard let data = try? Data(contentsOf: paths.antigravityStatusLineSnapshotFile),
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let mtime = (try? paths.antigravityStatusLineSnapshotFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
        let parsed = AntigravityUsageParser.parse(rawOutput: raw, fetchedAt: mtime)
        guard parsed.status == .ready || parsed.status == .informational else { return nil }
        return ProviderSnapshot(
            provider: .antigravity,
            status: parsed.status,
            sourceLabel: "Local Snapshot",
            planLabel: parsed.planLabel,
            statusMessage: parsed.statusMessage,
            windows: parsed.windows,
            session: parsed.session,
            fetchedAt: mtime,
            rawDiagnostic: parsed.rawDiagnostic
        )
    }
}
