import AppKit
import QuotaBarCore
import SwiftUI

struct PopoverRootView: View {
    @ObservedObject var coordinator: ProviderCoordinator
    let onQuit: () -> Void

    @State private var showingSettings = false
    @State private var toastMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.84, blue: 0.94),
                    Color(red: 0.42, green: 0.46, blue: 0.98),
                    Color(red: 0.62, green: 0.34, blue: 0.96)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 2)
            .opacity(0.85)

            headerBar
            Divider()

            if showingSettings {
                SettingsView(
                    coordinator: coordinator,
                    onShowToast: showToast
                )
            } else {
                dashboardContent
            }

            Divider()
            footerBar
        }
        .frame(width: 368)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            if let toastMessage {
                Text(toastMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    .padding(.bottom, 42)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                if let mark = BrandAssets.loadBrandMark() {
                    Image(nsImage: mark)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 20, height: 20)
                } else {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                HStack(spacing: 0) {
                    Text("Quota")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("Bar")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            }

            if coordinator.settings.demoPreviewMode {
                Text("DEMO")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }

            Spacer()

            if !showingSettings {
                Button {
                    Task { await coordinator.refreshAll() }
                } label: {
                    Group {
                        if coordinator.isRefreshingAntigravity {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.72)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Refresh Antigravity & Claude snapshot")
            }

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showingSettings.toggle()
                }
            } label: {
                Image(systemName: showingSettings ? "chevron.left" : "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(showingSettings ? "Back to dashboard" : "Settings & setup")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var dashboardContent: some View {
        VStack(spacing: 8) {
            ClaudeProviderCard(
                snapshot: coordinator.claudeSnapshot,
                settings: coordinator.settings,
                now: coordinator.now,
                isHookInstalled: coordinator.isClaudeHookInstalled,
                isProbing: coordinator.isProbingClaude,
                onInstallHook: installHook,
                onProbePTY: {
                    Task { await coordinator.probeClaudeViaPTY() }
                },
                onOpenSettings: { showingSettings = true }
            )

            AntigravityProviderCard(
                snapshot: coordinator.antigravitySnapshot.filtered(for: coordinator.settings),
                settings: coordinator.settings,
                now: coordinator.now,
                isRefreshing: coordinator.isRefreshingAntigravity,
                onRefresh: {
                    Task { await coordinator.refreshAntigravity() }
                },
                onCopyInstallCommand: {
                    copyToPasteboard("curl -fsSL https://antigravity.google/cli/install.sh | bash")
                    showToast("Copied agy install command")
                },
                onOpenSettings: { showingSettings = true }
            )
        }
        .padding(10)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            if coordinator.settings.demoPreviewMode {
                Button("Exit Demo") {
                    coordinator.settings.demoPreviewMode = false
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.orange)
            } else {
                Text(coordinator.settings.metricMode == .remaining ? "Showing remaining" : "Showing used")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Copy JSON") {
                copyUnifiedJSON()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)

            Text("·")
                .font(.caption)
                .foregroundStyle(.quaternary)

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func installHook() {
        do {
            let result = try coordinator.installClaudeHook()
            if result.chainedCommand != nil {
                showToast("Bridge installed (existing statusLine chained)")
            } else {
                showToast("Claude StatusLine bridge installed")
            }
        } catch {
            showToast("Install failed: \(error.localizedDescription)")
        }
    }

    private func copyUnifiedJSON() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(coordinator.statusReport()),
           let text = String(data: data, encoding: .utf8) {
            copyToPasteboard(text)
            showToast("Copied unified status JSON")
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func showToast(_ message: String) {
        withAnimation(.easeOut(duration: 0.15)) {
            toastMessage = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation(.easeIn(duration: 0.2)) {
                if toastMessage == message {
                    toastMessage = nil
                }
            }
        }
    }
}
