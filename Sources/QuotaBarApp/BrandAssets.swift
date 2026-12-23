import AppKit
import Foundation

@MainActor
enum BrandAssets {
    private static var cachedBrandMark: NSImage?
    private static var didLoadBrandMark = false
    private static var cachedMenuBarIcon: NSImage?
    private static var didLoadMenuBarIcon = false

    static func loadBrandMark() -> NSImage? {
        if !didLoadBrandMark {
            didLoadBrandMark = true
            cachedBrandMark = loadPNG(baseName: "quotabar-mark-128px")
        }
        return cachedBrandMark
    }

    static func loadMenuBarTemplateIcon(pointSize: CGFloat = 14.5) -> NSImage? {
        if !didLoadMenuBarIcon {
            didLoadMenuBarIcon = true
            let image = NSImage(size: NSSize(width: pointSize, height: pointSize))
            var addedRep = false

            let candidates = [
                "quotabar-menubar-18px",
                "quotabar-menubar-18px@2x",
                "quotabar-menubar-18px@3x"
            ]

            for name in candidates {
                if let url = locateResource(name: name, ext: "png"),
                   let data = try? Data(contentsOf: url),
                   let rep = NSBitmapImageRep(data: data) {
                    rep.size = NSSize(width: pointSize, height: pointSize)
                    image.addRepresentation(rep)
                    addedRep = true
                }
            }

            if addedRep {
                image.isTemplate = true
                cachedMenuBarIcon = image
            }
        }
        return cachedMenuBarIcon
    }

    static func tintedTemplateIcon(_ template: NSImage, color: NSColor) -> NSImage {
        let size = template.size
        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(size.width * scale)),
            pixelsHigh: Int(ceil(size.height * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return template
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            let rect = NSRect(origin: .zero, size: size)
            template.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            color.set()
            rect.fill(using: .sourceIn)
        }
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: size)
        result.addRepresentation(rep)
        result.isTemplate = false
        return result
    }

    private static func loadPNG(baseName: String) -> NSImage? {
        guard let url = locateResource(name: baseName, ext: "png") else { return nil }
        return NSImage(contentsOf: url)
    }

    private static func locateResource(name: String, ext: String) -> URL? {
        if let mainURL = Bundle.main.url(forResource: name, withExtension: ext) {
            return mainURL
        }
        if let resourceRoot = Bundle.main.resourceURL {
            let direct = resourceRoot.appendingPathComponent("\(name).\(ext)")
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
            let swiftPMBundle = resourceRoot.appendingPathComponent("QuotaBar_QuotaBarApp.bundle")
            if let bundle = Bundle(url: swiftPMBundle),
               let bundledURL = bundle.url(forResource: name, withExtension: ext) {
                return bundledURL
            }
        }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }
}
