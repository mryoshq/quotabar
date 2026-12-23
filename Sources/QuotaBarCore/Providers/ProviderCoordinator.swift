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
            }
        }
    }
    @Published public private(set) var isRefreshingAntigravity: Bool = false
    @Published public private(set) var isProbingClaude: Bool = false
    @Published public private(set) var now: Date = Date()
    @Published public private(set) var isClaudeHookInstalled: Bool = false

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
    }

    public func reloadClaudeSnapshot() {
        isClaudeHookInstalled = ClaudeHookManager.isInstalled(paths: paths)
        lastLiveClaudeSnapshot = claudeSnapshotProvider.readSnapshot()
        if !settings.demoPreviewMode {
            claudeSnapshot = mergedClaudeSnapshot()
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
                self?.now = Date()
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
