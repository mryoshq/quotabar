import Foundation

public struct RelayQuotaWindowPayload: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let kind: String
    public let remainingPercent: Int
    public let usedPercent: Int
    public let resetsAt: String?
    public let countdownText: String?
    public let paceText: String?
    public let isUntouched: Bool

    public init(
        id: String,
        label: String,
        kind: String,
        remainingPercent: Int,
        usedPercent: Int,
        resetsAt: String?,
        countdownText: String?,
        paceText: String?,
        isUntouched: Bool
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.remainingPercent = remainingPercent
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.countdownText = countdownText
        self.paceText = paceText
        self.isUntouched = isUntouched
    }
}

public struct RelayQuotaSessionPayload: Codable, Equatable, Sendable {
    public let modelName: String?
    public let workspaceName: String?
    public let contextUsedPercent: Double?
    public let totalCostUSD: Double?
    public let updatedAt: String?

    public init(
        modelName: String?,
        workspaceName: String?,
        contextUsedPercent: Double?,
        totalCostUSD: Double?,
        updatedAt: String?
    ) {
        self.modelName = modelName
        self.workspaceName = workspaceName
        self.contextUsedPercent = contextUsedPercent
        self.totalCostUSD = totalCostUSD
        self.updatedAt = updatedAt
    }
}

public struct RelayQuotaProviderSnapshot: Codable, Equatable, Sendable {
    public let provider: String
    public let status: String
    public let sourceLabel: String
    public let planLabel: String?
    public let statusMessage: String?
    public let fetchedAt: Date
    public let windows: [RelayQuotaWindowPayload]
    public let activeSession: RelayQuotaSessionPayload?
}

public struct RelayQuotaAlertEventPayload: Codable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let provider: String
    public let title: String
    public let body: String
}

public struct RelayQuotaBarPayload: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let claude: RelayQuotaProviderSnapshot?
    public let antigravity: RelayQuotaProviderSnapshot?
    public let alerts: [RelayQuotaAlertEventPayload]
}

public enum QuotaBarRelayError: LocalizedError, Sendable {
    case invalidURL
    case missingToken
    case invalidResponse
    case unauthorized
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid Relay URL"
        case .missingToken:
            return "Missing Ingest Token"
        case .invalidResponse:
            return "Invalid server response"
        case .unauthorized:
            return "HTTP 401 Unauthorized (check token)"
        case .httpStatus(let code):
            return "HTTP \(code)"
        }
    }
}

public enum QuotaBarRelayPublisher {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 8
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    public static func ingestEndpoint(from rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var normalized = trimmed
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        guard let base = URL(string: normalized),
              let scheme = base.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = base.host, !host.isEmpty else {
            return nil
        }
        if base.path.hasSuffix("/api/ingest/quotabar") {
            return base
        }
        return base.appendingPathComponent("api/ingest/quotabar")
    }

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func buildPayload(
        claude: ProviderSnapshot,
        antigravity: ProviderSnapshot,
        settings: QuotaBarSettings,
        alerts: [QuotaAlertEvent] = [],
        now: Date = Date()
    ) -> RelayQuotaBarPayload {
        let filteredAgy = antigravity.filtered(for: settings)
        let iso = ISO8601DateFormatter()

        func convert(_ snap: ProviderSnapshot) -> RelayQuotaProviderSnapshot {
            let windows = snap.windows.map { w in
                RelayQuotaWindowPayload(
                    id: w.id,
                    label: w.label,
                    kind: w.kind.rawValue,
                    remainingPercent: w.remainingPercent(at: now),
                    usedPercent: w.usedPercent(at: now),
                    resetsAt: w.resetsAt.map { iso.string(from: $0) },
                    countdownText: w.countdownText(at: now),
                    paceText: w.paceSummaryText(at: now),
                    isUntouched: w.isUntouched
                )
            }
            let sessionPayload: RelayQuotaSessionPayload? = snap.session.map { s in
                // Strictly forward folder basename only — never raw filesystem paths.
                RelayQuotaSessionPayload(
                    modelName: s.modelName,
                    workspaceName: s.workspaceName,
                    contextUsedPercent: s.contextUsedPercent,
                    totalCostUSD: s.totalCostUSD,
                    updatedAt: s.updatedAt.map { iso.string(from: $0) }
                )
            }
            return RelayQuotaProviderSnapshot(
                provider: snap.provider.rawValue,
                status: snap.status.rawValue,
                sourceLabel: snap.sourceLabel,
                planLabel: snap.planLabel,
                statusMessage: snap.statusMessage,
                fetchedAt: snap.fetchedAt,
                windows: windows,
                activeSession: sessionPayload
            )
        }

        let mappedAlerts = alerts.map { ev in
            RelayQuotaAlertEventPayload(
                id: ev.id,
                kind: ev.kind.rawValue,
                provider: ev.provider.rawValue,
                title: ev.title,
                body: ev.body
            )
        }

        return RelayQuotaBarPayload(
            generatedAt: now,
            claude: convert(claude),
            antigravity: convert(filteredAgy),
            alerts: mappedAlerts
        )
    }

    public static func push(
        payload: RelayQuotaBarPayload,
        rawURL: String,
        token: String
    ) async throws -> String {
        guard let endpoint = ingestEndpoint(from: rawURL) else {
            throw QuotaBarRelayError.invalidURL
        }
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw QuotaBarRelayError.missingToken
        }

        let body = try makeEncoder().encode(payload)
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(cleanToken)", forHTTPHeaderField: "Authorization")

        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw QuotaBarRelayError.invalidResponse
        }
        if http.statusCode == 401 {
            throw QuotaBarRelayError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw QuotaBarRelayError.httpStatus(http.statusCode)
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "Connected · \(formatter.string(from: Date()))"
    }
}
