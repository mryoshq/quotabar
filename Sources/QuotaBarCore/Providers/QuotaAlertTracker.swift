import Foundation

public struct QuotaAlertEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case lowQuota
        case windowReset
    }

    public let id: String
    public let kind: Kind
    public let provider: ProviderID
    public let title: String
    public let body: String

    public init(id: String, kind: Kind, provider: ProviderID, title: String, body: String) {
        self.id = id
        self.kind = kind
        self.provider = provider
        self.title = title
        self.body = body
    }
}

/// Stateful, spam-free transition detector for low-quota and window-reset alerts.
public struct QuotaAlertTracker: Sendable {
    private struct WindowState: Sendable {
        var notifiedLowForResetStamp: TimeInterval?
        var notifiedResetStamp: TimeInterval?
        var lastKnownRemainingPercent: Int
        var lastResetsAt: Date?
    }

    private var states: [String: WindowState] = [:]

    public init() {}

    public mutating func evaluate(
        snapshot: ProviderSnapshot,
        settings: QuotaBarSettings,
        now: Date = Date()
    ) -> [QuotaAlertEvent] {
        guard snapshot.status == .ready, !settings.demoPreviewMode else {
            return []
        }

        var events: [QuotaAlertEvent] = []

        for window in snapshot.windows {
            let key = "\(snapshot.provider.rawValue)::\(window.id)"
            let remainingPct = window.remainingPercent(at: now)
            let resetStamp = window.resetsAt?.timeIntervalSince1970 ?? 0

            var state = states[key] ?? WindowState(
                notifiedLowForResetStamp: nil,
                notifiedResetStamp: nil,
                lastKnownRemainingPercent: remainingPct,
                lastResetsAt: window.resetsAt
            )

            // 1. Detect window reset rollover (only if user had burned down to <= 50% previously).
            if let resetsAt = window.resetsAt,
               window.isExpired(at: now),
               state.lastKnownRemainingPercent <= 50,
               state.notifiedResetStamp != resetsAt.timeIntervalSince1970 {
                state.notifiedResetStamp = resetsAt.timeIntervalSince1970
                events.append(QuotaAlertEvent(
                    id: "\(key)-reset-\(Int(resetStamp))",
                    kind: .windowReset,
                    provider: snapshot.provider,
                    title: "\(snapshot.provider.displayName) \(window.label) reset",
                    body: "Fresh quota window is now available."
                ))
            }

            // 2. Detect critical low-quota crossing (once per reset window).
            if !window.isExpired(at: now),
               !window.isUntouched,
               remainingPct <= settings.criticalThresholdPercent,
               state.notifiedLowForResetStamp != resetStamp {
                state.notifiedLowForResetStamp = resetStamp
                let paceNote = window.paceSummaryText(at: now).map { " (\($0))" } ?? ""
                events.append(QuotaAlertEvent(
                    id: "\(key)-low-\(Int(resetStamp))",
                    kind: .lowQuota,
                    provider: snapshot.provider,
                    title: "\(snapshot.provider.displayName) \(window.label) low (\(remainingPct)% left)",
                    body: "\(window.countdownText(at: now))\(paceNote)"
                ))
            }

            if !window.isExpired(at: now) {
                state.lastKnownRemainingPercent = remainingPct
                state.lastResetsAt = window.resetsAt
            }
            states[key] = state
        }

        return events
    }
}
