//
//  AppRow.swift
//  Specula
//

import AppKit
import SpeculaCore
import SwiftUI

struct AppRow: View {
    struct Content: Identifiable, Equatable {
        var id: String
        var name: String
        var bundlePath: String?
        var isSystem: Bool
        var value: String
        /// Lengths of the two parts of the bar, relative to the busiest app.
        var primary: Double
        var secondary: Double

        static func top(_ count: Int, by metric: AppletMetric, in snapshot: SystemSnapshot, includingSystem: Bool) -> [Content] {
            let apps = snapshot.apps
                .filter { (includingSystem || !$0.isSystem) && $0.value(for: metric.appMetric) >= metric.minimumAppValue }
                .sorted { $0.value(for: metric.appMetric) > $1.value(for: metric.appMetric) }
                .prefix(count)
            let highest = apps.first?.value(for: metric.appMetric) ?? 1
            return apps.map { app in
                let parts = metric.appParts(app)
                return Content(id: app.id, name: app.name, bundlePath: app.bundlePath, isSystem: app.isSystem,
                               value: metric.appValue(app.value(for: metric.appMetric)),
                               primary: parts.primary / highest, secondary: parts.secondary / highest)
            }
        }
    }

    static let height: CGFloat = 20

    let content: Content
    let color: Color
    let secondaryColor: Color

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(bundlePath: content.bundlePath, isSystem: content.isSystem)
            Text(content.name)
                .lineLimit(1)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(content.value)
                    .font(.caption)
                    .monospacedDigit()
                ShareBar(primary: content.primary, secondary: content.secondary, color: color, secondaryColor: secondaryColor)
            }
            .frame(width: 76)
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .combine)
    }
}

/// Fills from the trailing edge, under the value.
private struct ShareBar: View {
    let primary: Double
    let secondary: Double
    let color: Color
    let secondaryColor: Color

    private static let height: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            // Two slivers at least as wide as they are high, so that small shares stay visible.
            let first = max(Self.height / 2, geometry.size.width * primary)
            let second = secondary > 0 ? max(Self.height / 2, geometry.size.width * secondary) : 0
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                color.frame(width: min(first, geometry.size.width - second))
                secondaryColor.frame(width: second)
            }
        }
        .frame(height: Self.height)
        .background(.primary.opacity(0.1))
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

private struct AppIcon: View {
    let bundlePath: String?
    let isSystem: Bool

    var body: some View {
        Group {
            if let bundlePath, bundlePath.hasSuffix(".app") {
                Image(nsImage: IconCache.icon(for: bundlePath))
                    .resizable()
            } else {
                Image(systemName: isSystem ? "apple.logo" : "terminal")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .background(.primary.opacity(0.1), in: .rect(cornerRadius: 4))
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

/// Icons at the size the applet draws them; the originals hold up to a megapixel each.
private enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let original = NSWorkspace.shared.icon(forFile: path)
        let pixels = 36
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return original }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        original.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        let icon = NSImage(size: NSSize(width: pixels / 2, height: pixels / 2))
        icon.addRepresentation(bitmap)
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}
