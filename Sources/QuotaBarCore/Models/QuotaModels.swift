import Foundation

public enum ProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    public var shortCode: String {
        switch self {
        case .claude: return "C"
        case .antigravity: return "A"
        }
    }
}

public enum WindowKind: String, Codable, Sendable {
    case session
    case weekly
    case pool
    case credits
}

public struct QuotaWindow: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let groupName: String?
    public let kind: WindowKind
    /// Normalized fraction of quota used in `[0.0, 1.0]`.
    public let usedFraction: Double
    public let resetsAt: Date?
    /// Optional textual reset description when an exact Date is unavailable (e.g. TUI clock label).
    public let resetTextOverride: String?
    /// True when the provider reports a sentinel untouched timestamp (e.g. `1970-01-01T00:00:00Z`) or untouched 100% bucket.
    public let isUntouched: Bool

    public init(
        id: String,
        label: String,
        groupName: String? = nil,
        kind: WindowKind,
        usedFraction: Double,
        resetsAt: Date? = nil,
        resetTextOverride: String? = nil,
        isUntouched: Bool = false
    ) {
        self.id = id
        self.label = label
        self.groupName = groupName
        self.kind = kind
        self.usedFraction = min(max(usedFraction, 0.0), 1.0)
        self.resetsAt = resetsAt
        self.resetTextOverride = resetTextOverride
        self.isUntouched = isUntouched
    }

    public func isExpired(at now: Date = Date()) -> Bool {
        guard !isUntouched, let resetsAt else { return false }
        return now >= resetsAt
    }

    /// True when an Antigravity quota window belongs to third-party (Claude / GPT / OpenAI) models
    /// rather than native Gemini / Antigravity models.
    public var isThirdPartyAntigravityModel: Bool {
        let combined = "\(id) \(groupName ?? "") \(label)".lowercased()
        return combined.contains("3p-")
            || combined.contains("3p:")
            || combined.contains("third-party")
            || combined.contains("third party")
            || combined.contains("3rd-party")
            || combined.contains("3rd party")
            || combined.contains("claude")
            || combined.contains("gpt")
            || combined.contains("openai")
            || combined.contains("external")
    }

    public func effectiveRemainingFraction(at now: Date = Date()) -> Double {
        if isUntouched || isExpired(at: now) {
            return 1.0
        }
        return min(max(1.0 - usedFraction, 0.0), 1.0)
    }

    public func effectiveUsedFraction(at now: Date = Date()) -> Double {
        1.0 - effectiveRemainingFraction(at: now)
    }

    public func remainingPercent(at now: Date = Date()) -> Int {
        Int((effectiveRemainingFraction(at: now) * 100.0).rounded())
    }

    public func usedPercent(at now: Date = Date()) -> Int {
        Int((effectiveUsedFraction(at: now) * 100.0).rounded())
    }

    public func displayPercent(mode: MetricDisplayMode, at now: Date = Date()) -> Int {
        switch mode {
        case .remaining: return remainingPercent(at: now)
        case .used: return usedPercent(at: now)
        }
    }

    public func countdownText(at now: Date = Date()) -> String {
        if isUntouched {
            return "Full — starts on next use"
        }
        if let resetsAt {
            let delta = resetsAt.timeIntervalSince(now)
            if delta <= 0 {
                return "Window reset — awaiting refresh"
            }
            return "Resets in \(Self.formatDuration(delta))"
        }
        if let resetTextOverride, !resetTextOverride.isEmpty {
            return resetTextOverride
        }
        return "No reset timer"
    }

    /// Standard rolling window duration in seconds for pace estimation.
    public var nominalDuration: TimeInterval? {
        switch kind {
        case .session: return 5 * 3600
        case .weekly: return 7 * 86_400
        case .pool, .credits: return nil
        }
    }

    public enum PaceStatus: Equatable, Sendable {
        case willExhaust(etaSeconds: TimeInterval)
        case onPace
    }

    /// Computes whether the current burn pace will exhaust quota before `resetsAt`.
    /// Requires >= 8% used and >= 5 minutes elapsed so early-window jitter never triggers noise.
    public func paceStatus(at now: Date = Date()) -> PaceStatus? {
        guard !isUntouched,
              !isExpired(at: now),
              let resetsAt,
              let totalDuration = nominalDuration,
              usedFraction >= 0.08,
              usedFraction < 0.999 else {
            return nil
        }

        let remainingTime = resetsAt.timeIntervalSince(now)
        let elapsedTime = totalDuration - remainingTime
        guard remainingTime > 60, elapsedTime >= 300 else {
            return nil
        }

        let burnRatePerSec = usedFraction / elapsedTime
        guard burnRatePerSec > 0 else { return nil }
        let remainingFraction = max(0, 1.0 - usedFraction)
        let etaToZero = remainingFraction / burnRatePerSec

        if etaToZero < remainingTime * 0.92 {
            return .willExhaust(etaSeconds: etaToZero)
        }
        if usedFraction >= 0.25 {
            return .onPace
        }
        return nil
    }

    public func paceSummaryText(at now: Date = Date()) -> String? {
        guard let status = paceStatus(at: now) else { return nil }
        switch status {
        case .willExhaust(let eta):
            return "~\(Self.formatDuration(eta)) at pace"
        case .onPace:
            return "On pace"
        }
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(ceil(seconds / 60.0))
        if totalMinutes <= 1 {
            return "<1m"
        }
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }
}

public struct ActiveSessionInfo: Codable, Equatable, Sendable {
    public let sessionId: String?
    public let modelName: String?
    public let contextUsedPercent: Double?
    public let contextWindowTokens: Int?
    public let totalCostUSD: Double?
    public let workspaceName: String?
    public let workspacePath: String?
    public let updatedAt: Date?

    public init(
        sessionId: String? = nil,
        modelName: String? = nil,
        contextUsedPercent: Double? = nil,
        contextWindowTokens: Int? = nil,
        totalCostUSD: Double? = nil,
        workspaceName: String? = nil,
        workspacePath: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.sessionId = sessionId
        self.modelName = modelName
        self.contextUsedPercent = contextUsedPercent
        self.contextWindowTokens = contextWindowTokens
        self.totalCostUSD = totalCostUSD
        self.workspaceName = workspaceName
        self.workspacePath = workspacePath
        self.updatedAt = updatedAt
    }
}

public enum ProviderStatus: String, Codable, Equatable, Sendable {
    case ready
    case awaitingActivity
    case notConfigured
    case cliMissing
    case authRequired
    case informational
    case error

    public var isHealthy: Bool {
        self == .ready || self == .informational
    }
}

public struct ProviderSnapshot: Codable, Equatable, Sendable {
    public let provider: ProviderID
    public let status: ProviderStatus
    public let sourceLabel: String
    public let planLabel: String?
    public let statusMessage: String?
    public let windows: [QuotaWindow]
    public let session: ActiveSessionInfo?
    public let fetchedAt: Date
    public let rawDiagnostic: String?

    public init(
        provider: ProviderID,
        status: ProviderStatus,
        sourceLabel: String,
        planLabel: String? = nil,
        statusMessage: String? = nil,
        windows: [QuotaWindow] = [],
        session: ActiveSessionInfo? = nil,
        fetchedAt: Date = Date(),
        rawDiagnostic: String? = nil
    ) {
        self.provider = provider
        self.status = status
        self.sourceLabel = sourceLabel
        self.planLabel = planLabel
        self.statusMessage = statusMessage
        self.windows = windows
        self.session = session
        self.fetchedAt = fetchedAt
        self.rawDiagnostic = rawDiagnostic
    }

    public var primaryWindow: QuotaWindow? {
        let sessions = windows.filter { $0.kind == .session }
        if !sessions.isEmpty {
            return sessions.max(by: { $0.usedFraction < $1.usedFraction })
        }
        return windows.first
    }

    public var secondaryWindow: QuotaWindow? {
        let weeklies = windows.filter { $0.kind == .weekly }
        if !weeklies.isEmpty {
            return weeklies.max(by: { $0.usedFraction < $1.usedFraction })
        }
        guard let primary = primaryWindow else { return nil }
        return windows.first(where: { $0.id != primary.id })
    }

    public func tightestRemainingFraction(at now: Date = Date()) -> Double? {
        windows.map { $0.effectiveRemainingFraction(at: now) }.min()
    }

    /// Returns a copy of this snapshot with Antigravity model-group filters applied.
    /// By default (`showAntigravityThirdPartyModels == false`), third-party Claude/GPT pools
    /// are excluded so Antigravity tracks strictly native Gemini/Antigravity models.
    public func filtered(for settings: QuotaBarSettings) -> ProviderSnapshot {
        guard provider == .antigravity,
              !settings.showAntigravityThirdPartyModels,
              !windows.isEmpty else {
            return self
        }
        let nativeWindows = windows.filter { !$0.isThirdPartyAntigravityModel }
        guard !nativeWindows.isEmpty else {
            return self
        }
        return ProviderSnapshot(
            provider: provider,
            status: status,
            sourceLabel: sourceLabel,
            planLabel: planLabel,
            statusMessage: statusMessage,
            windows: nativeWindows,
            session: session,
            fetchedAt: fetchedAt,
            rawDiagnostic: rawDiagnostic
        )
    }

    public func freshnessText(at now: Date = Date()) -> String {
        let elapsed = max(0, now.timeIntervalSince(fetchedAt))
        if elapsed < 10 { return "Just now" }
        if elapsed < 60 { return "\(Int(elapsed))s ago" }
        let mins = Int(elapsed / 60)
        if mins < 60 { return "\(mins)m ago" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h ago" }
        return "\(hours / 24)d ago"
    }
}

public enum MenuBarDisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case barsAndPercent
    case barsOnly
    case compactText
    case iconOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .barsAndPercent: return "Bars + %"
        case .barsOnly: return "Bars"
        case .compactText: return "Text"
        case .iconOnly: return "Logo"
        }
    }
}

public enum MetricDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case remaining
    case used

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .remaining: return "Remaining"
        case .used: return "Used"
        }
    }
}

public enum AlertLevel: Equatable, Sendable {
    case normal
    case warning
    case critical
    case inactive
}

public struct QuotaBarSettings: Codable, Equatable, Sendable {
    public var settingsVersion: Int = 2
    public var displayStyle: MenuBarDisplayStyle = .barsAndPercent
    public var metricMode: MetricDisplayMode = .remaining
    public var useSemanticColors: Bool = true
    public var warningThresholdPercent: Int = 50
    public var criticalThresholdPercent: Int = 20
    public var antigravityRefreshSeconds: Int = 180
    public var customAgyPath: String = ""
    public var customClaudePath: String = ""
    public var showBrandIconInMenuBar: Bool = false
    public var showClaudeInMenuBar: Bool = true
    public var showAntigravityInMenuBar: Bool = true
    public var showAntigravityThirdPartyModels: Bool = false
    public var showActiveSessionStrip: Bool = true
    public var enableQuotaNotifications: Bool = false
    public var demoPreviewMode: Bool = false
    public var chainedClaudeStatusLineCommand: String? = nil
    public var relayEnabled: Bool = false
    public var relayURL: String = ""
    public var relayIngestToken: String = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try c.decodeIfPresent(Int.self, forKey: .settingsVersion) ?? 1
        self.displayStyle = try c.decodeIfPresent(MenuBarDisplayStyle.self, forKey: .displayStyle) ?? .barsAndPercent
        self.metricMode = try c.decodeIfPresent(MetricDisplayMode.self, forKey: .metricMode) ?? .remaining
        self.useSemanticColors = try c.decodeIfPresent(Bool.self, forKey: .useSemanticColors) ?? true
        let rawWarning = try c.decodeIfPresent(Int.self, forKey: .warningThresholdPercent) ?? 50
        let rawCritical = try c.decodeIfPresent(Int.self, forKey: .criticalThresholdPercent) ?? 20
        if decodedVersion < 2 && rawWarning == 25 && rawCritical == 10 {
            self.warningThresholdPercent = 50
            self.criticalThresholdPercent = 20
        } else {
            self.warningThresholdPercent = rawWarning
            self.criticalThresholdPercent = rawCritical
        }
        self.settingsVersion = 2
        self.antigravityRefreshSeconds = try c.decodeIfPresent(Int.self, forKey: .antigravityRefreshSeconds) ?? 180
        self.customAgyPath = try c.decodeIfPresent(String.self, forKey: .customAgyPath) ?? ""
        self.customClaudePath = try c.decodeIfPresent(String.self, forKey: .customClaudePath) ?? ""
        self.showBrandIconInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showBrandIconInMenuBar) ?? false
        self.showClaudeInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showClaudeInMenuBar) ?? true
        self.showAntigravityInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .showAntigravityInMenuBar) ?? true
        self.showAntigravityThirdPartyModels = try c.decodeIfPresent(Bool.self, forKey: .showAntigravityThirdPartyModels) ?? false
        self.showActiveSessionStrip = try c.decodeIfPresent(Bool.self, forKey: .showActiveSessionStrip) ?? true
        self.enableQuotaNotifications = try c.decodeIfPresent(Bool.self, forKey: .enableQuotaNotifications) ?? false
        self.demoPreviewMode = try c.decodeIfPresent(Bool.self, forKey: .demoPreviewMode) ?? false
        self.chainedClaudeStatusLineCommand = try c.decodeIfPresent(String.self, forKey: .chainedClaudeStatusLineCommand)
        self.relayEnabled = try c.decodeIfPresent(Bool.self, forKey: .relayEnabled) ?? false
        self.relayURL = try c.decodeIfPresent(String.self, forKey: .relayURL) ?? ""
        self.relayIngestToken = try c.decodeIfPresent(String.self, forKey: .relayIngestToken) ?? ""
    }

    public func alertLevel(for remainingFraction: Double?) -> AlertLevel {
        guard let remainingFraction else { return .inactive }
        let pct = Int((remainingFraction * 100.0).rounded())
        if pct <= criticalThresholdPercent { return .critical }
        if pct <= warningThresholdPercent { return .warning }
        return .normal
    }
}

public struct UnifiedStatusReport: Codable, Sendable {
    public let generatedAt: Date
    public let claude: ProviderSnapshot
    public let antigravity: ProviderSnapshot

    public init(generatedAt: Date = Date(), claude: ProviderSnapshot, antigravity: ProviderSnapshot) {
        self.generatedAt = generatedAt
        self.claude = claude
        self.antigravity = antigravity
    }
}

public enum DemoSnapshots {
    public static func claude(now: Date = Date()) -> ProviderSnapshot {
        ProviderSnapshot(
            provider: .claude,
            status: .ready,
            sourceLabel: "Demo Preview",
            planLabel: "Claude Max",
            statusMessage: nil,
            windows: [
                QuotaWindow(
                    id: "five_hour",
                    label: "5-Hour Session",
                    kind: .session,
                    usedFraction: 0.28,
                    resetsAt: now.addingTimeInterval(2 * 3600 + 18 * 60)
                ),
                QuotaWindow(
                    id: "seven_day",
                    label: "7-Day Weekly",
                    kind: .weekly,
                    usedFraction: 0.44,
                    resetsAt: now.addingTimeInterval(3 * 86400 + 6 * 3600)
                )
            ],
            session: ActiveSessionInfo(
                sessionId: "demo-session-01",
                modelName: "Claude Opus",
                contextUsedPercent: 38.5,
                contextWindowTokens: 200_000,
                totalCostUSD: 1.42,
                workspaceName: "quotabar",
                workspacePath: "/Users/example/Projects/quotabar",
                updatedAt: now.addingTimeInterval(-14)
            ),
            fetchedAt: now.addingTimeInterval(-14),
            rawDiagnostic: "Demo preview mode enabled in Settings."
        )
    }

    public static func antigravity(now: Date = Date()) -> ProviderSnapshot {
        ProviderSnapshot(
            provider: .antigravity,
            status: .ready,
            sourceLabel: "Demo Preview",
            planLabel: "Google AI Pro",
            statusMessage: nil,
            windows: [
                QuotaWindow(
                    id: "gemini-5h",
                    label: "Gemini 5-Hour",
                    groupName: "Gemini 4",
                    kind: .session,
                    usedFraction: 0.36,
                    resetsAt: now.addingTimeInterval(3 * 3600 + 42 * 60)
                ),
                QuotaWindow(
                    id: "gemini-weekly",
                    label: "Gemini Weekly",
                    groupName: "Gemini 4",
                    kind: .weekly,
                    usedFraction: 0.21,
                    resetsAt: now.addingTimeInterval(4 * 86400 + 11 * 3600)
                ),
                QuotaWindow(
                    id: "third-party-pool",
                    label: "3rd-Party Pool",
                    groupName: "Claude / External",
                    kind: .pool,
                    usedFraction: 0.82,
                    resetsAt: now.addingTimeInterval(1 * 3600 + 25 * 60)
                )
            ],
            session: nil,
            fetchedAt: now.addingTimeInterval(-22),
            rawDiagnostic: "Demo preview mode enabled in Settings."
        )
    }
}
