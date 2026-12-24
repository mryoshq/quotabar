import AppKit
import QuotaBarCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: ProviderCoordinator
    let onShowToast: (String) -> Void

    @State private var launchAtLogin = LaunchAtLoginHelper.isEnabled
    @State private var showRelayConfig = false
    @State private var isTestingRelay = false
    @State private var showAdvanced = false
    @State private var showDiagnostics = false

    private let refreshChoices: [(label: String, seconds: Int)] = [
        ("1 min", 60),
        ("3 min", 180),
        ("5 min", 300),
        ("10 min", 600),
        ("Manual", 0)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            displaySection
            behaviorSection
            claudeBridgeSection
            tailscaleRelaySection
            advancedSection
        }
        .padding(10)
    }

    private var displaySection: some View {
        SettingsCard(title: "Menu Bar Display") {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("Style")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    Picker("", selection: $coordinator.settings.displayStyle) {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                HStack(spacing: 8) {
                    Text("Metric")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)
                    Picker("", selection: $coordinator.settings.metricMode) {
                        ForEach(MetricDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                Divider()

                HStack(spacing: 12) {
                    Toggle("Claude in bar", isOn: $coordinator.settings.showClaudeInMenuBar)
                        .font(.caption)
                    Spacer()
                    Toggle("Antigravity in bar", isOn: $coordinator.settings.showAntigravityInMenuBar)
                        .font(.caption)
                }

                Toggle("Include Claude / GPT pools in Antigravity", isOn: $coordinator.settings.showAntigravityThirdPartyModels)
                    .font(.caption)

                Toggle("Color alerts (<= \(coordinator.settings.warningThresholdPercent)% orange, <= \(coordinator.settings.criticalThresholdPercent)% red)", isOn: $coordinator.settings.useSemanticColors)
                    .font(.caption)

                Toggle("Notify on low quota & window resets", isOn: Binding(
                    get: { coordinator.settings.enableQuotaNotifications },
                    set: { newValue in
                        coordinator.settings.enableQuotaNotifications = newValue
                        if newValue {
                            NotificationDelivery.requestPermissionIfNeeded()
                            onShowToast("macOS quota notifications enabled")
                        }
                    }
                ))
                .font(.caption)

                HStack(spacing: 12) {
                    Toggle("Active session strip", isOn: $coordinator.settings.showActiveSessionStrip)
                        .font(.caption)
                    Spacer()
                    Toggle("Demo preview", isOn: $coordinator.settings.demoPreviewMode)
                        .font(.caption)
                }
            }
        }
    }

    private var behaviorSection: some View {
        SettingsCard(title: "Refresh & Startup") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Antigravity poll interval")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $coordinator.settings.antigravityRefreshSeconds) {
                        ForEach(refreshChoices, id: \.seconds) { item in
                            Text(item.label).tag(item.seconds)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 96)
                }

                Toggle("Launch QuotaBar at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        do {
                            try LaunchAtLoginHelper.setEnabled(newValue)
                            launchAtLogin = LaunchAtLoginHelper.isEnabled
                            onShowToast(newValue ? "Launch at login enabled" : "Launch at login disabled")
                        } catch {
                            onShowToast("Login item error: \(error.localizedDescription)")
                        }
                    }
                ))
                .font(.caption)
                .disabled(!LaunchAtLoginHelper.isSupported)
            }
        }
    }

    private var claudeBridgeSection: some View {
        SettingsCard(title: "Claude StatusLine Bridge") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(coordinator.isClaudeHookInstalled ? "Installed in ~/.claude/settings.json" : "Not configured yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Circle()
                        .fill(coordinator.isClaudeHookInstalled ? Color(red: 0.20, green: 0.78, blue: 0.45) : Color(red: 0.94, green: 0.27, blue: 0.27))
                        .frame(width: 7, height: 7)
                }

                HStack(spacing: 8) {
                    if coordinator.isClaudeHookInstalled {
                        Button("Reinstall") { installBridge() }
                            .controlSize(.small)
                        Button("Uninstall", role: .destructive) { uninstallBridge() }
                            .controlSize(.small)
                    } else {
                        Button("Install Bridge") { installBridge() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }

                    Button("Copy Snippet") {
                        copyText(ClaudeHookManager.manualSettingsSnippet(paths: coordinator.paths))
                        onShowToast("Copied statusLine JSON snippet")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var tailscaleRelaySection: some View {
        SettingsCard(title: "Tailscale Relay (iPhone & ntfy)") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Toggle("Push to relay", isOn: Binding(
                        get: { coordinator.settings.relayEnabled },
                        set: { newValue in
                            coordinator.settings.relayEnabled = newValue
                            if newValue && (coordinator.settings.relayURL.isEmpty || coordinator.settings.relayIngestToken.isEmpty) {
                                showRelayConfig = true
                            }
                        }
                    ))
                    .font(.caption)

                    Spacer()

                    Text(coordinator.relayStatusMessage)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Circle()
                        .fill(
                            !coordinator.settings.relayEnabled
                                ? Color.secondary.opacity(0.45)
                                : (coordinator.isRelayConnected
                                    ? Color(red: 0.20, green: 0.78, blue: 0.45)
                                    : Color.orange)
                        )
                        .frame(width: 7, height: 7)

                    Button(showRelayConfig ? "Hide" : "Setup") {
                        showRelayConfig.toggle()
                    }
                    .controlSize(.mini)
                }

                if showRelayConfig {
                    VStack(alignment: .leading, spacing: 5) {
                        TextField("https://your-server.ts.net", text: $coordinator.settings.relayURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)

                        SecureField("VITALS_INGEST_TOKEN", text: $coordinator.settings.relayIngestToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)

                        HStack {
                            Button(isTestingRelay ? "Pushing..." : "Test Push") {
                                guard !isTestingRelay else { return }
                                isTestingRelay = true
                                Task {
                                    let res = await coordinator.testRelayPush()
                                    isTestingRelay = false
                                    switch res {
                                    case .success(let msg):
                                        onShowToast("Relay: \(msg)")
                                    case .failure(let err):
                                        onShowToast("Relay error: \(err.localizedDescription)")
                                    }
                                }
                            }
                            .controlSize(.small)
                            .disabled(isTestingRelay)

                            Spacer()

                            Text("Same URL & token as Vitals")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private var advancedSection: some View {
        SettingsCard(title: "Paths & Diagnostics") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Button(showAdvanced ? "Hide CLI Paths" : "CLI Paths") {
                        showAdvanced.toggle()
                    }
                    .controlSize(.small)

                    Button(showDiagnostics ? "Hide Raw" : "Raw Payloads") {
                        showDiagnostics.toggle()
                    }
                    .controlSize(.small)

                    Spacer()

                    Button("Data Folder") {
                        try? coordinator.paths.ensureDirectories()
                        NSWorkspace.shared.open(coordinator.paths.appSupportDirectory)
                    }
                    .controlSize(.small)
                }

                if showAdvanced {
                    let detectedAgy = CLIResolver.resolveAgy(customPath: coordinator.settings.customAgyPath)?.path
                    let detectedClaude = CLIResolver.resolveClaude(customPath: coordinator.settings.customClaudePath)?.path

                    VStack(alignment: .leading, spacing: 4) {
                        Text("agy: \(detectedAgy ?? "Not found")")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        TextField("Custom agy path (optional)", text: $coordinator.settings.customAgyPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)

                        Text("claude: \(detectedClaude ?? "Not found")")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        TextField("Custom claude path (optional)", text: $coordinator.settings.customClaudePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }
                    .padding(.top, 2)
                }

                if showDiagnostics {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Claude raw")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        diagnosticBox(coordinator.claudeSnapshot.rawDiagnostic ?? "(none yet)")

                        Text("Antigravity raw")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        diagnosticBox(coordinator.antigravitySnapshot.rawDiagnostic ?? "(none yet)")
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func diagnosticBox(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
        }
        .frame(height: 64)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func installBridge() {
        do {
            let result = try coordinator.installClaudeHook()
            if result.chainedCommand != nil {
                onShowToast("Bridge installed (previous statusLine chained)")
            } else {
                onShowToast("Bridge installed cleanly")
            }
        } catch {
            onShowToast("Install failed: \(error.localizedDescription)")
        }
    }

    private func uninstallBridge() {
        do {
            try coordinator.uninstallClaudeHook()
            onShowToast("Bridge uninstalled & settings restored")
        } catch {
            onShowToast("Uninstall failed: \(error.localizedDescription)")
        }
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
            content
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }
}
