import AppKit
import Combine
import QuotaBarCore
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover?
    private let coordinator = ProviderCoordinator()
    private var cancellables = Set<AnyCancellable>()
    private var appearanceObservation: NSKeyValueObservation?
    private var lastRenderKey: MenuBarRenderKey?
    private var lastTooltip: String?
    private var alertTracker = QuotaAlertTracker()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        bindCoordinator()
        coordinator.start()
        updateStatusBarIcon(force: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
        appearanceObservation?.invalidate()
        appearanceObservation = nil
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "com.local.quotabar.statusitem"
        statusItem.isVisible = true

        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "QuotaBar — Claude & Antigravity Usage"

        appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.updateStatusBarIcon(force: false)
            }
        }
    }

    private func ensurePopover() -> NSPopover {
        if let popover {
            return popover
        }
        let rootView = PopoverRootView(
            coordinator: coordinator,
            onQuit: { NSApp.terminate(nil) }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]

        let created = NSPopover()
        created.behavior = .transient
        created.animates = true
        created.contentViewController = hostingController
        self.popover = created
        return created
    }

    private func bindCoordinator() {
        coordinator.$claudeSnapshot
            .combineLatest(coordinator.$antigravitySnapshot, coordinator.$settings, coordinator.$now)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in
                self?.updateStatusBarIcon(force: false)
            }
            .store(in: &cancellables)
    }

    private func updateStatusBarIcon(force: Bool) {
        guard let button = statusItem?.button else { return }

        let antigravityDisplay = coordinator.antigravitySnapshot.filtered(for: coordinator.settings)
        let renderKey = MenuBarIconRenderer.makeRenderKey(
            claude: coordinator.claudeSnapshot,
            antigravity: antigravityDisplay,
            settings: coordinator.settings,
            now: coordinator.now,
            appearance: button.effectiveAppearance
        )

        if force || renderKey != lastRenderKey {
            lastRenderKey = renderKey
            button.image = MenuBarIconRenderer.render(
                key: renderKey,
                appearance: button.effectiveAppearance
            )
        }

        let tooltip = buildTooltip(antigravityDisplay: antigravityDisplay)
        if tooltip != lastTooltip {
            lastTooltip = tooltip
            button.toolTip = tooltip
        }

        if coordinator.settings.enableQuotaNotifications {
            let claudeEvents = alertTracker.evaluate(
                snapshot: coordinator.claudeSnapshot,
                settings: coordinator.settings,
                now: coordinator.now
            )
            let agyEvents = alertTracker.evaluate(
                snapshot: antigravityDisplay,
                settings: coordinator.settings,
                now: coordinator.now
            )
            NotificationDelivery.post(claudeEvents + agyEvents)
        }
    }

    private func buildTooltip(antigravityDisplay: ProviderSnapshot) -> String {
        let now = coordinator.now
        let mode = coordinator.settings.metricMode
        let suffix = mode == .remaining ? "left" : "used"

        let claudeText: String
        if let primary = coordinator.claudeSnapshot.primaryWindow {
            claudeText = "Claude: \(primary.displayPercent(mode: mode, at: now))% \(suffix)"
        } else {
            claudeText = "Claude: \(coordinator.claudeSnapshot.sourceLabel)"
        }

        let agyText: String
        if let primary = antigravityDisplay.primaryWindow {
            agyText = "Antigravity: \(primary.displayPercent(mode: mode, at: now))% \(suffix)"
        } else {
            agyText = "Antigravity: \(antigravityDisplay.sourceLabel)"
        }

        return "\(claudeText)  |  \(agyText)"
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        // Never steal focus or open the popover during Command-drag (native reorder or Ice layout moves).
        if event.modifierFlags.contains(.command) {
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        let pop = ensurePopover()
        if pop.isShown {
            pop.performClose(sender)
        } else {
            coordinator.reloadClaudeSnapshot()
            pop.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            pop.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let refreshItem = NSMenuItem(title: "Refresh Antigravity & Claude Snapshot", action: #selector(menuRefresh), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let probeClaudeItem = NSMenuItem(title: "Probe Claude /usage (Manual PTY)", action: #selector(menuProbeClaude), keyEquivalent: "")
        probeClaudeItem.target = self
        menu.addItem(probeClaudeItem)

        menu.addItem(.separator())

        let demoItem = NSMenuItem(
            title: coordinator.settings.demoPreviewMode ? "Disable Demo Preview" : "Enable Demo Preview",
            action: #selector(menuToggleDemo),
            keyEquivalent: ""
        )
        demoItem.target = self
        menu.addItem(demoItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit QuotaBar", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuRefresh() {
        Task { await coordinator.refreshAll() }
    }

    @objc private func menuProbeClaude() {
        Task { await coordinator.probeClaudeViaPTY() }
    }

    @objc private func menuToggleDemo() {
        coordinator.settings.demoPreviewMode.toggle()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

enum LaunchAtLoginHelper {
    static var isSupported: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    static var isEnabled: Bool {
        guard isSupported else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        guard isSupported else { return }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
