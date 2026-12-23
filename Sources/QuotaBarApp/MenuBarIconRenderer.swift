import AppKit
import QuotaBarCore

struct MenuBarSegmentKey: Equatable, Sendable {
    let code: String
    /// Quantized integer steps `[0...100]` so tiny floating-point drifts don't trigger redundant redraws.
    let primaryPercentFill: Int?
    let secondaryPercentFill: Int?
    let percentText: String
    let primaryAlert: AlertLevel
    let secondaryAlert: AlertLevel
    let alert: AlertLevel
    let isActive: Bool
}

struct MenuBarRenderKey: Equatable, Sendable {
    let segments: [MenuBarSegmentKey]
    let displayStyle: MenuBarDisplayStyle
    let logoOnlyAlert: AlertLevel
    let useSemanticColors: Bool
    let isDarkAppearance: Bool
}

@MainActor
enum MenuBarIconRenderer {
    static func makeRenderKey(
        claude: ProviderSnapshot,
        antigravity: ProviderSnapshot,
        settings: QuotaBarSettings,
        now: Date,
        appearance: NSAppearance
    ) -> MenuBarRenderKey {
        var segments: [MenuBarSegmentKey] = []

        if settings.displayStyle != .iconOnly {
            if settings.showClaudeInMenuBar {
                segments.append(makeSegment(snapshot: claude, settings: settings, now: now))
            }
            if settings.showAntigravityInMenuBar {
                segments.append(makeSegment(snapshot: antigravity, settings: settings, now: now))
            }
        }

        let tightestRemaining = [
            claude.tightestRemainingFraction(at: now),
            antigravity.tightestRemainingFraction(at: now)
        ].compactMap { $0 }.min()
        let logoOnlyAlert = settings.alertLevel(for: tightestRemaining)

        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return MenuBarRenderKey(
            segments: segments,
            displayStyle: settings.displayStyle,
            logoOnlyAlert: logoOnlyAlert,
            useSemanticColors: settings.useSemanticColors,
            isDarkAppearance: isDark
        )
    }

    static func render(
        key: MenuBarRenderKey,
        appearance: NSAppearance
    ) -> NSImage {
        let segments = key.segments
        let showLogoOnly = key.displayStyle == .iconOnly || segments.isEmpty
        if showLogoOnly {
            return renderLogoOnly(key: key, appearance: appearance)
        }

        let hasAlertColor = key.useSemanticColors && segments.contains { $0.alert == .warning || $0.alert == .critical }
        let useTemplate = !hasAlertColor

        let height: CGFloat = 22.0
        let horizontalPad: CGFloat = 3.0
        let dividerWidth: CGFloat = 7.0

        let segmentWidths = segments.map { widthForSegment($0, style: key.displayStyle) }
        let totalSegmentsWidth = segmentWidths.reduce(0, +)
        let dividersTotal = CGFloat(max(0, segments.count - 1)) * dividerWidth
        let totalWidth = max(24.0, ceil(horizontalPad * 2 + totalSegmentsWidth + dividersTotal))

        let size = NSSize(width: totalWidth, height: height)
        let scale: CGFloat = 2.0
        let pixelWidth = Int(totalWidth * scale)
        let pixelHeight = Int(height * scale)

        // Pre-rasterize into a concrete 2x Retina bitmap so menu bar managers (e.g. Ice) never trigger lazy draw callbacks.
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.shouldAntialias = true
            ctx.imageInterpolation = .high

            appearance.performAsCurrentDrawingAppearance {
                let baseInk: NSColor = useTemplate ? .black : (key.isDarkAppearance ? .white : .black)
                var cursorX = horizontalPad

                for (index, segment) in segments.enumerated() {
                    let segWidth = segmentWidths[index]
                    drawSegment(
                        segment,
                        in: NSRect(x: cursorX, y: 0, width: segWidth, height: height),
                        style: key.displayStyle,
                        baseInk: baseInk,
                        useSemanticColors: hasAlertColor
                    )
                    cursorX += segWidth

                    if index < segments.count - 1 {
                        let dividerX = cursorX + floor(dividerWidth / 2.0) + 0.5
                        let dividerPath = NSBezierPath()
                        dividerPath.move(to: NSPoint(x: dividerX, y: 6.0))
                        dividerPath.line(to: NSPoint(x: dividerX, y: 16.0))
                        dividerPath.lineWidth = 1.0
                        baseInk.withAlphaComponent(0.24).setStroke()
                        dividerPath.stroke()
                        cursorX += dividerWidth
                    }
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = useTemplate
        return image
    }

    private static func renderLogoOnly(
        key: MenuBarRenderKey,
        appearance: NSAppearance
    ) -> NSImage {
        let size = NSSize(width: 24.0, height: 22.0)
        let scale: CGFloat = 2.0
        let hasAlertColor = key.useSemanticColors && (key.logoOnlyAlert == .warning || key.logoOnlyAlert == .critical)
        let useTemplate = !hasAlertColor

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.shouldAntialias = true
            ctx.imageInterpolation = .high

            appearance.performAsCurrentDrawingAppearance {
                let baseInk: NSColor = useTemplate ? .black : (key.isDarkAppearance ? .white : .black)
                let iconInk = inkColor(for: key.logoOnlyAlert, baseInk: baseInk, useSemanticColors: hasAlertColor)

                if let templateIcon = BrandAssets.loadMenuBarTemplateIcon(pointSize: 16.5) {
                    let iconSize = NSSize(width: 16.5, height: 16.5)
                    let rect = NSRect(
                        x: floor((size.width - iconSize.width) / 2.0),
                        y: floor((size.height - iconSize.height) / 2.0),
                        width: iconSize.width,
                        height: iconSize.height
                    )
                    if useTemplate {
                        templateIcon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
                    } else {
                        let tinted = BrandAssets.tintedTemplateIcon(templateIcon, color: iconInk)
                        tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
                    }
                } else {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: 13, weight: .bold),
                        .foregroundColor: iconInk
                    ]
                    let text = "Q" as NSString
                    let textSize = text.size(withAttributes: attrs)
                    text.draw(
                        at: NSPoint(x: (size.width - textSize.width) / 2.0, y: (size.height - textSize.height) / 2.0),
                        withAttributes: attrs
                    )
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = useTemplate
        return image
    }

    private static func makeSegment(
        snapshot: ProviderSnapshot,
        settings: QuotaBarSettings,
        now: Date
    ) -> MenuBarSegmentKey {
        let primary = snapshot.primaryWindow
        let secondary = snapshot.secondaryWindow

        let primaryFill: Int? = primary.map { $0.displayPercent(mode: settings.metricMode, at: now) }
        let secondaryFill: Int? = secondary.map { $0.displayPercent(mode: settings.metricMode, at: now) }

        let percentText: String
        if let primary {
            percentText = "\(primary.displayPercent(mode: settings.metricMode, at: now))%"
        } else if snapshot.status == .informational {
            percentText = "TM"
        } else {
            percentText = "--"
        }

        let primaryAlert = settings.alertLevel(for: primary?.effectiveRemainingFraction(at: now))
        let secondaryAlert = settings.alertLevel(for: secondary?.effectiveRemainingFraction(at: now))
        let alert = settings.alertLevel(for: snapshot.tightestRemainingFraction(at: now))

        return MenuBarSegmentKey(
            code: snapshot.provider.shortCode,
            primaryPercentFill: primaryFill,
            secondaryPercentFill: secondaryFill,
            percentText: percentText,
            primaryAlert: primaryAlert,
            secondaryAlert: secondaryAlert,
            alert: alert,
            isActive: snapshot.status == .ready || snapshot.status == .informational
        )
    }

    private static func labelFont() -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
    }

    private static func percentFont() -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
    }

    private static func widthForSegment(_ segment: MenuBarSegmentKey, style: MenuBarDisplayStyle) -> CGFloat {
        let codeWidth = ceil((segment.code as NSString).size(withAttributes: [.font: labelFont()]).width)
        let pctWidth = ceil((segment.percentText as NSString).size(withAttributes: [.font: percentFont()]).width)
        let barsWidth: CGFloat = 16.0

        switch style {
        case .barsAndPercent:
            return codeWidth + 2.5 + barsWidth + 3.5 + pctWidth
        case .barsOnly:
            return codeWidth + 2.5 + barsWidth
        case .compactText:
            return codeWidth + 2.5 + pctWidth
        case .iconOnly:
            return 24.0
        }
    }

    private static func inkColor(for alert: AlertLevel, baseInk: NSColor, useSemanticColors: Bool) -> NSColor {
        guard useSemanticColors else { return baseInk }
        switch alert {
        case .critical:
            return NSColor(calibratedRed: 0.94, green: 0.27, blue: 0.27, alpha: 1.0) // Red (<= 20%)
        case .warning:
            return NSColor(calibratedRed: 0.96, green: 0.56, blue: 0.08, alpha: 1.0) // Orange (21% - 50%)
        case .normal, .inactive:
            return baseInk
        }
    }

    private static func drawSegment(
        _ segment: MenuBarSegmentKey,
        in rect: NSRect,
        style: MenuBarDisplayStyle,
        baseInk: NSColor,
        useSemanticColors: Bool
    ) {
        let primaryInk = inkColor(for: segment.primaryAlert, baseInk: baseInk, useSemanticColors: useSemanticColors)
        let secondaryInk = inkColor(for: segment.secondaryAlert, baseInk: baseInk, useSemanticColors: useSemanticColors)
        let accentInk = inkColor(for: segment.alert, baseInk: baseInk, useSemanticColors: useSemanticColors)

        let activeAlpha: CGFloat = segment.isActive ? 1.0 : 0.48
        var x = rect.minX

        // 1. Provider monogram (`C` / `A`)
        let codeAttrs: [NSAttributedString.Key: Any] = [
            .font: labelFont(),
            .foregroundColor: baseInk.withAlphaComponent(segment.isActive ? 0.92 : 0.5)
        ]
        let codeSize = (segment.code as NSString).size(withAttributes: codeAttrs)
        let codeY = floor((rect.height - codeSize.height) / 2.0) + 0.5
        (segment.code as NSString).draw(at: NSPoint(x: x, y: codeY), withAttributes: codeAttrs)
        x += ceil(codeSize.width) + 2.5

        // 2. CodexBar-style stacked dual micro-bars (each bar reflects its own health color)
        if style == .barsAndPercent || style == .barsOnly {
            let barWidth: CGFloat = 16.0
            let topBarRect = NSRect(x: x, y: 11.5, width: barWidth, height: 4.5)
            drawMicroBar(
                in: topBarRect,
                percentFill: segment.primaryPercentFill,
                trackColor: baseInk.withAlphaComponent(0.22),
                fillColor: primaryInk.withAlphaComponent(activeAlpha)
            )

            let bottomBarRect = NSRect(x: x, y: 6.5, width: barWidth, height: 2.5)
            drawMicroBar(
                in: bottomBarRect,
                percentFill: segment.secondaryPercentFill,
                trackColor: baseInk.withAlphaComponent(0.18),
                fillColor: secondaryInk.withAlphaComponent(activeAlpha * 0.92)
            )

            x += barWidth + 3.5
        }

        // 3. Compact tabular percentage
        if style == .barsAndPercent || style == .compactText {
            let pctAttrs: [NSAttributedString.Key: Any] = [
                .font: percentFont(),
                .foregroundColor: accentInk.withAlphaComponent(activeAlpha)
            ]
            let pctSize = (segment.percentText as NSString).size(withAttributes: pctAttrs)
            let pctY = floor((rect.height - pctSize.height) / 2.0) + 0.5
            (segment.percentText as NSString).draw(at: NSPoint(x: x, y: pctY), withAttributes: pctAttrs)
        }
    }

    private static func drawMicroBar(
        in rect: NSRect,
        percentFill: Int?,
        trackColor: NSColor,
        fillColor: NSColor
    ) {
        let radius = rect.height / 2.0
        let trackPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        trackColor.setFill()
        trackPath.fill()

        guard let percentFill, percentFill > 0 else { return }
        let fraction = min(max(Double(percentFill) / 100.0, 0.0), 1.0)

        let fillWidth = max(rect.height, rect.width * CGFloat(fraction))
        let fillRect = NSRect(x: rect.minX, y: rect.minY, width: min(rect.width, fillWidth), height: rect.height)
        let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
        fillColor.setFill()
        fillPath.fill()
    }
}
