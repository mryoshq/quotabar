import QuotaBarCore
import SwiftUI

struct ClaudeProviderCard: View {
    let snapshot: ProviderSnapshot
    let settings: QuotaBarSettings
    let now: Date
    let isHookInstalled: Bool
    let isProbing: Bool
    let onInstallHook: () -> Void
    let onProbePTY: () -> Void
    let onOpenSettings: () -> Void

    private var visibleSession: ActiveSessionInfo? {
        guard settings.showActiveSessionStrip, let session = snapshot.session else { return nil }
        // Hide the ephemeral internal probe directory so only real user sessions appear.
        if session.workspaceName == "claude-probe-cwd" {
            return nil
        }
        return session
    }

    var body: some View {
        ProviderCardContainer(
            title: "Claude",
            symbolName: "sparkles",
            accentColor: Color(red: 0.85, green: 0.47, blue: 0.34),
            isHealthy: snapshot.status.isHealthy,
            statusTooltip: "\(snapshot.sourceLabel) · \(snapshot.freshnessText(at: now))",
            headerAccessory: {
                Button(action: onProbePTY) {
                    if isProbing {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isProbing || settings.demoPreviewMode)
                .help("Probe Claude /usage via local PTY")
            }
        ) {
            VStack(alignment: .leading, spacing: 7) {
                if !snapshot.windows.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(snapshot.windows) { window in
                            QuotaMeterRow(window: window, settings: settings, now: now)
                        }
                    }
                }

                if let session = visibleSession {
                    ActiveSessionStrip(session: session)
                }

                if let msg = snapshot.statusMessage, !msg.isEmpty {
                    StatusNoticeRow(message: msg, status: snapshot.status)
                }

                if (!isHookInstalled && !settings.demoPreviewMode) || snapshot.status == .error || snapshot.status == .authRequired {
                    HStack(spacing: 8) {
                        if !isHookInstalled && !settings.demoPreviewMode {
                            Button(action: onInstallHook) {
                                Label("Install StatusLine Bridge", systemImage: "link.badge.plus")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        if snapshot.status == .error || snapshot.status == .authRequired {
                            Button("Refresh /usage", action: onProbePTY)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isProbing || settings.demoPreviewMode)

                            Spacer()

                            Button("Diagnostics", action: onOpenSettings)
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

struct AntigravityProviderCard: View {
    let snapshot: ProviderSnapshot
    let settings: QuotaBarSettings
    let now: Date
    let isRefreshing: Bool
    let onRefresh: () -> Void
    let onCopyInstallCommand: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        ProviderCardContainer(
            title: "Antigravity",
            symbolName: "atom",
            accentColor: Color(red: 0.26, green: 0.52, blue: 0.96),
            isHealthy: snapshot.status.isHealthy,
            statusTooltip: "\(snapshot.sourceLabel) · \(snapshot.freshnessText(at: now))",
            headerAccessory: {
                Button(action: onRefresh) {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isRefreshing || settings.demoPreviewMode)
                .help("Refresh Antigravity quota")
            }
        ) {
            VStack(alignment: .leading, spacing: 7) {
                if !snapshot.windows.isEmpty {
                    GroupedQuotaList(windows: snapshot.windows, settings: settings, now: now)
                }

                if let msg = snapshot.statusMessage, !msg.isEmpty {
                    StatusNoticeRow(message: msg, status: snapshot.status)
                }

                if snapshot.status == .cliMissing || snapshot.status == .error || snapshot.status == .authRequired {
                    HStack(spacing: 8) {
                        if snapshot.status == .cliMissing {
                            Button(action: onCopyInstallCommand) {
                                Label("Copy agy Install Cmd", systemImage: "doc.on.doc")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Spacer()

                        Button("Configure", action: onOpenSettings)
                            .buttonStyle(.borderless)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct ProviderCardContainer<HeaderAccessory: View, Content: View>: View {
    let title: String
    let symbolName: String
    let accentColor: Color
    let isHealthy: Bool
    let statusTooltip: String
    @ViewBuilder let headerAccessory: HeaderAccessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: symbolName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 19, height: 19)
                    .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(title)
                    .font(.system(size: 13, weight: .semibold))

                Spacer()

                headerAccessory

                Circle()
                    .fill(isHealthy ? Color(red: 0.20, green: 0.78, blue: 0.45) : Color(red: 0.94, green: 0.27, blue: 0.27))
                    .frame(width: 7, height: 7)
                    .help(statusTooltip)
            }

            content
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }
}

private struct GroupedQuotaList: View {
    let windows: [QuotaWindow]
    let settings: QuotaBarSettings
    let now: Date

    private struct WindowGroupSection: Identifiable {
        let id: String
        let title: String?
        let windows: [QuotaWindow]
    }

    private var sections: [WindowGroupSection] {
        var orderedKeys: [String] = []
        var grouped: [String: [QuotaWindow]] = [:]
        for w in windows {
            let key = w.groupName ?? ""
            if grouped[key] == nil {
                orderedKeys.append(key)
                grouped[key] = []
            }
            grouped[key]?.append(w)
        }
        return orderedKeys.map { key in
            WindowGroupSection(
                id: key.isEmpty ? "default" : key,
                title: key.isEmpty ? nil : key,
                windows: grouped[key] ?? []
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    Divider()
                        .opacity(0.55)
                }
                VStack(alignment: .leading, spacing: 5) {
                    if let title = section.title {
                        Text(title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(section.windows) { window in
                        QuotaMeterRow(window: window, settings: settings, now: now)
                    }
                }
            }
        }
    }
}

struct QuotaMeterRow: View {
    let window: QuotaWindow
    let settings: QuotaBarSettings
    let now: Date

    private var remainingFraction: Double {
        window.effectiveRemainingFraction(at: now)
    }

    private var displayFraction: Double {
        settings.metricMode == .remaining ? remainingFraction : window.effectiveUsedFraction(at: now)
    }

    private var percentValue: Int {
        window.displayPercent(mode: settings.metricMode, at: now)
    }

    private var barColor: Color {
        guard settings.useSemanticColors else { return .accentColor }
        switch settings.alertLevel(for: remainingFraction) {
        case .critical: return Color(red: 0.94, green: 0.27, blue: 0.27) // Red (<= 20%)
        case .warning: return Color(red: 0.96, green: 0.56, blue: 0.08)  // Orange (21% - 50%)
        case .normal: return Color(red: 0.20, green: 0.74, blue: 0.45)   // Green (> 50%)
        case .inactive: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)

                Spacer()

                Text("\(percentValue)% \(settings.metricMode == .remaining ? "left" : "used")")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(window.isExpired(at: now) ? .secondary : barColor)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.09))
                    if displayFraction > 0.005 {
                        Capsule()
                            .fill(barColor.opacity(window.isExpired(at: now) ? 0.35 : 0.95))
                            .frame(width: max(4, geo.size.width * CGFloat(min(max(displayFraction, 0), 1))))
                    }
                }
            }
            .frame(height: 5.5)

            HStack(spacing: 6) {
                Text(window.countdownText(at: now))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let pace = window.paceSummaryText(at: now),
                   let paceStatus = window.paceStatus(at: now) {
                    Text("· \(pace)")
                        .font(.system(size: 10, weight: paceStatus == .onPace ? .regular : .medium).monospacedDigit())
                        .foregroundStyle(paceStatus == .onPace ? Color.secondary.opacity(0.75) : Color(red: 0.96, green: 0.56, blue: 0.08))
                        .lineLimit(1)
                }

                Spacer()

                if let resetsAt = window.resetsAt, !window.isUntouched, !window.isExpired(at: now) {
                    Text(Self.formatLocalResetTime(resetsAt, now: now))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private static func formatLocalResetTime(_ date: Date, now: Date) -> String {
        let formatter = DateFormatter()
        if Calendar.current.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.dateFormat = "EEE HH:mm"
        }
        return formatter.string(from: date)
    }
}

private struct ActiveSessionStrip: View {
    let session: ActiveSessionInfo

    var body: some View {
        HStack(spacing: 8) {
            if let model = session.modelName {
                Label(model, systemImage: "cpu")
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }

            if let ctx = session.contextUsedPercent {
                Text("Ctx \(Int(ctx.rounded()))%")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(ctx >= 80 ? .orange : .secondary)
            }

            if let cost = session.totalCostUSD, cost > 0 {
                Text(String(format: "$%.2f", cost))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if let workspace = session.workspaceName {
                Text(workspace)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct StatusNoticeRow: View {
    let message: String
    let status: ProviderStatus

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: iconName)
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var iconName: String {
        switch status {
        case .error: return "exclamationmark.triangle"
        case .authRequired: return "person.crop.circle.badge.exclamationmark"
        case .cliMissing: return "terminal"
        case .informational: return "info.circle"
        default: return "sparkles"
        }
    }

    private var tint: Color {
        switch status {
        case .error: return .red
        case .authRequired: return .orange
        case .informational: return .blue
        default: return .secondary
        }
    }
}
