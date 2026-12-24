import Combine
import Foundation

@MainActor
public final class ProviderCoordinator: ObservableObject {
    @Published public private(set) var claudeSnapshot: ProviderSnapshot
    @Published public private(set) var antigravitySnapshot: ProviderSnapshot
    @Published public var settings: QuotaBarSettings {
        didSet {
            if settings != oldValue {
                try? SettingsStore.save(settings, paths: paths)
                rescheduleAntigravityTimer()
                if settings.demoPreviewMode != oldValue.demoPreviewMode {
                    applyCurrentModeSnapshots()
                }
                if settings.relayEnabled != oldValue.relayEnabled
                    || settings.relayURL != oldValue.relayURL
                    || settings.relayIngestToken != oldValue.relayIngestToken
                    || settings.showAntigravityThirdPartyModels != oldValue.showAntigravityThirdPartyModels {
                    updateRelayDisabledStatusIfNeeded()
                    scheduleRelayPush(force: true)
                }
            }
        }
    }
    @Published public private(set) var isRefreshingAntigravity: Bool = false
    @Published public private(set) var isProbingClaude: Bool = false
    @Published public private(set) var now: Date = Date()
    @Published public private(set) var isClaudeHookInstalled: Bool = false
    @Published public private(set) var relayStatusMessage: String = "Disabled"
    @Published public private(set) var isRelayConnected: Bool = false

    public let paths: AppPaths
    private let antigravityProvider: AntigravityProvider
    private let claudeSnapshotProvider: ClaudeSnapshotProvider
    private let claudePTYProbe: ClaudePTYProbe

    private var lastLiveClaudeSnapshot: ProviderSnapshot
    private var lastManualClaudeSnapshot: ProviderSnapshot?
    private var lastLiveAntigravitySnapshot: ProviderSnapshot

    private var directoryWatcher: DirectoryChangeWatcher?
    private var agyTimer: Timer?
    private var uiClockTimer: Timer?
    private var relayAlertTracker = QuotaAlertTracker()
    private var lastRelaySignature: String?
    private var lastRelayPushAt: Date?
    private var relayPushTask: Task<Void, Never>?

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        self.antigravityProvider = AntigravityProvider(paths: paths)
        self.claudeSnapshotProvider = ClaudeSnapshotProvider(paths: paths)
        self.claudePTYProbe = ClaudePTYProbe(paths: paths)

        let loadedSettings = SettingsStore.load(paths: paths)
        self.settings = loadedSettings
        self.isClaudeHookInstalled = ClaudeHookManager.isInstalled(paths: paths)

        let initialClaude = claudeSnapshotProvider.readSnapshot()
        let initialAgy = ProviderSnapshot(
            provider: .antigravity,
            status: .awaitingActivity,
            sourceLabel: "agy CLI",
            statusMessage: "Checking Antigravity quota..."
        )

        self.lastLiveClaudeSnapshot = initialClaude
        self.lastLiveAntigravitySnapshot = initialAgy

        if loadedSettings.demoPreviewMode {
            self.claudeSnapshot = DemoSnapshots.claude()
            self.antigravitySnapshot = DemoSnapshots.antigravity()
        } else {
            self.claudeSnapshot = initialClaude
            self.antigravitySnapshot = initialAgy
        }
        updateRelayDisabledStatusIfNeeded()
    }

    public func start() {
        if ClaudeHookManager.needsPathMigration(paths: paths) {
            _ = try? ClaudeHookManager.install(paths: paths)
        }
        startDirectoryWatcher()
        startUIClockTimer()
        rescheduleAntigravityTimer()

        if !settings.demoPreviewMode {
            reloadClaudeSnapshot()
            Task {
                await refreshAntigravity()
            }
        }
    }

    public func stop() {
        directoryWatcher?.stop()
        agyTimer?.invalidate()
        agyTimer = nil
        uiClockTimer?.invalidate()
        uiClockTimer = nil
        relayPushTask?.cancel()
        relayPushTask = nil
    }

    public func reloadClaudeSnapshot() {
        isClaudeHookInstalled = ClaudeHookManager.isInstalled(paths: paths)
        lastLiveClaudeSnapshot = claudeSnapshotProvider.readSnapshot()
        if !settings.demoPreviewMode {
            claudeSnapshot = mergedClaudeSnapshot()
            scheduleRelayPush(force: false)
        }
    }

    public func refreshAntigravity() async {
        guard !isRefreshingAntigravity else { return }
        isRefreshingAntigravity = true
        defer { isRefreshingAntigravity = false }

        let snapshot = await antigravityProvider.fetch(customAgyPath: settings.customAgyPath)
        lastLiveAntigravitySnapshot = snapshot
        if !settings.demoPreviewMode {
            antigravitySnapshot = snapshot
            scheduleRelayPush(force: false)
        }
    }

    public func probeClaudeViaPTY() async {
        guard !isProbingClaude else { return }
        isProbingClaude = true
        defer { isProbingClaude = false }

        let probed = await claudePTYProbe.probe(customClaudePath: settings.customClaudePath)
        lastManualClaudeSnapshot = probed
        if !settings.demoPreviewMode {
            claudeSnapshot = mergedClaudeSnapshot()
            scheduleRelayPush(force: false)
        }
    }

    public func refreshAll() async {
        reloadClaudeSnapshot()
        await refreshAntigravity()
    }

    public func installClaudeHook() throws -> HookInstallResult {
        let result = try ClaudeHookManager.install(paths: paths)
        settings = SettingsStore.load(paths: paths)
        reloadClaudeSnapshot()
        return result
    }

    public func uninstallClaudeHook() throws {
        try ClaudeHookManager.uninstall(paths: paths)
        settings = SettingsStore.load(paths: paths)
        reloadClaudeSnapshot()
    }

    public func statusReport() -> UnifiedStatusReport {
        UnifiedStatusReport(
            generatedAt: Date(),
            claude: claudeSnapshot,
            antigravity: antigravitySnapshot
        )
    }

    private func mergedClaudeSnapshot() -> ProviderSnapshot {
        guard let manual = lastManualClaudeSnapshot else {
            return lastLiveClaudeSnapshot
        }

        // If live statusLine has newer rate-limit windows, prefer it; otherwise show manual probe windows + live session strip.
        let liveHasWindows = !lastLiveClaudeSnapshot.windows.isEmpty
        let manualHasWindows = !manual.windows.isEmpty

        if liveHasWindows && (!manualHasWindows || lastLiveClaudeSnapshot.fetchedAt >= manual.fetchedAt) {
            return lastLiveClaudeSnapshot
        }
        if manualHasWindows {
            return ProviderSnapshot(
                provider: .claude,
                status: manual.status,
                sourceLabel: manual.sourceLabel,
                planLabel: manual.planLabel ?? lastLiveClaudeSnapshot.planLabel,
                statusMessage: manual.statusMessage,
                windows: manual.windows,
                session: lastLiveClaudeSnapshot.session,
                fetchedAt: manual.fetchedAt,
                rawDiagnostic: manual.rawDiagnostic
            )
        }
        // If manual probe returned an auth/error diagnostic and live isn't ready, surface the manual diagnostic.
        if !lastLiveClaudeSnapshot.status.isHealthy {
            return manual
        }
        return lastLiveClaudeSnapshot
    }

    private func applyCurrentModeSnapshots() {
        if settings.demoPreviewMode {
            let current = Date()
            claudeSnapshot = DemoSnapshots.claude(now: current)
            antigravitySnapshot = DemoSnapshots.antigravity(now: current)
        } else {
            claudeSnapshot = mergedClaudeSnapshot()
            antigravitySnapshot = lastLiveAntigravitySnapshot
        }
    }

    private func startDirectoryWatcher() {
        try? paths.ensureDirectories()
        let watcher = DirectoryChangeWatcher(directoryURL: paths.appSupportDirectory) { [weak self] in
            Task { @MainActor [weak self] in
                self?.reloadClaudeSnapshot()
            }
        }
        watcher.start()
        directoryWatcher = watcher
    }

    private func startUIClockTimer() {
        uiClockTimer?.invalidate()
        uiClockTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                self.checkRelayHeartbeat()
            }
        }
    }

    public func testRelayPush() async -> Result<String, Error> {
        let currentNow = Date()
        let payload = QuotaBarRelayPublisher.buildPayload(
            claude: claudeSnapshot,
            antigravity: antigravitySnapshot,
            settings: settings,
            alerts: [],
            now: currentNow
        )
        do {
            let status = try await QuotaBarRelayPublisher.push(
                payload: payload,
                rawURL: settings.relayURL,
                token: settings.relayIngestToken
            )
            isRelayConnected = true
            relayStatusMessage = status
            lastRelayPushAt = currentNow
            return .success(status)
        } catch {
            isRelayConnected = false
            relayStatusMessage = error.localizedDescription
            return .failure(error)
        }
    }

    private func updateRelayDisabledStatusIfNeeded() {
        guard settings.relayEnabled else {
            isRelayConnected = false
            relayStatusMessage = "Disabled"
            return
        }
        if QuotaBarRelayPublisher.ingestEndpoint(from: settings.relayURL) == nil
            || settings.relayIngestToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isRelayConnected = false
            relayStatusMessage = "Set Relay URL and token"
        }
    }

    private func checkRelayHeartbeat() {
        guard settings.relayEnabled, !settings.demoPreviewMode else { return }
        let antigravityDisplay = antigravitySnapshot.filtered(for: settings)
        let pendingEvents = relayAlertTracker.evaluate(snapshot: claudeSnapshot, settings: settings, now: now)
            + relayAlertTracker.evaluate(snapshot: antigravityDisplay, settings: settings, now: now)
        let overdue = lastRelayPushAt.map { now.timeIntervalSince($0) >= 300 } ?? true
        if !pendingEvents.isEmpty || overdue {
            scheduleRelayPush(force: true, extraAlerts: pendingEvents)
        }
    }

    private func scheduleRelayPush(force: Bool, extraAlerts: [QuotaAlertEvent] = []) {
        guard settings.relayEnabled, !settings.demoPreviewMode else {
            updateRelayDisabledStatusIfNeeded()
            return
        }
        let cleanURL = settings.relayURL
        let cleanToken = settings.relayIngestToken
        guard QuotaBarRelayPublisher.ingestEndpoint(from: cleanURL) != nil,
              !cleanToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            updateRelayDisabledStatusIfNeeded()
            return
        }

        let currentNow = Date()
        let antigravityDisplay = antigravitySnapshot.filtered(for: settings)
        var alerts = extraAlerts
        alerts.append(contentsOf: relayAlertTracker.evaluate(snapshot: claudeSnapshot, settings: settings, now: currentNow))
        alerts.append(contentsOf: relayAlertTracker.evaluate(snapshot: antigravityDisplay, settings: settings, now: currentNow))

        let payload = QuotaBarRelayPublisher.buildPayload(
            claude: claudeSnapshot,
            antigravity: antigravitySnapshot,
            settings: settings,
            alerts: alerts,
            now: currentNow
        )

        let signature = "\(claudeSnapshot.status.rawValue):\(claudeSnapshot.fetchedAt.timeIntervalSince1970):\(antigravityDisplay.status.rawValue):\(antigravityDisplay.fetchedAt.timeIntervalSince1970):\(alerts.count)"
        if !force && alerts.isEmpty && signature == lastRelaySignature {
            return
        }
        lastRelaySignature = signature

        relayPushTask?.cancel()
        relayPushTask = Task { [weak self] in
            do {
                let status = try await QuotaBarRelayPublisher.push(
                    payload: payload,
                    rawURL: cleanURL,
                    token: cleanToken
                )
                guard !Task.isCancelled else { return }
                self?.isRelayConnected = true
                self?.relayStatusMessage = status
                self?.lastRelayPushAt = currentNow
            } catch {
                guard !Task.isCancelled else { return }
                self?.isRelayConnected = false
                self?.relayStatusMessage = error.localizedDescription
            }
        }
    }

    private func rescheduleAntigravityTimer() {
        agyTimer?.invalidate()
        agyTimer = nil
        guard settings.antigravityRefreshSeconds > 0 else { return }
        let interval = TimeInterval(max(30, settings.antigravityRefreshSeconds))
        agyTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.settings.demoPreviewMode else { return }
                await self.refreshAntigravity()
            }
        }
    }
}
