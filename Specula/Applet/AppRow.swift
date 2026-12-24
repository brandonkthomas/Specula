//
//  AppRow.swift
//  Specula
//

import AppKit
import SpeculaCore
import SwiftUI

struct AppRow: View {
    static let height: CGFloat = 30
    /// How far the highlight reaches beyond the content on either side.
    static let overhang: CGFloat = 6

    let app: AppUsage
    let metric: AppletMetric
    /// What a full bar stands for.
    let highest: Double
    let isHighlighted: Bool
    /// Asks to quit the app; nil if that isn't possible.
    let quit: (() -> Void)?

    var body: some View {
        let parts = metric.appParts(app)
        HStack(spacing: 8) {
            AppIcon(bundlePath: app.bundlePath, isSystem: app.isSystem)
            Text(app.name)
                .lineLimit(1)
            if let quit {
                Button("Quit \(app.name)", systemImage: "xmark.circle.fill", action: quit)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(metric.appValue(app.value(for: metric.appMetric)))
                    .font(.caption)
                    .monospacedDigit()
                ShareBar(primary: parts.primary / highest, secondary: parts.secondary / highest,
                         color: metric.color, secondaryColor: metric.secondaryColor)
            }
            .frame(width: 76)
        }
        .padding(.horizontal, Self.overhang)
        .frame(height: Self.height)
        .background(.primary.opacity(isHighlighted ? 0.08 : 0), in: .rect(cornerRadius: 7, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Takes the place of a row to ask whether to quit its app.
struct QuitRow: View {
    let app: AppUsage
    /// Why it didn't work, once that is known.
    let problem: LocalizedStringResource?
    let quit: (_ force: Bool) -> Void
    let cancel: () -> Void

    var body: some View {
        // The icon stays where it was. The name makes room: next to it the buttons don't fit.
        HStack(spacing: 8) {
            AppIcon(bundlePath: app.bundlePath, isSystem: app.isSystem)
            if let problem {
                Text(problem)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button(problem == nil ? "Cancel" : "OK", action: cancel)
                if problem == nil {
                    Button("Force Quit") { quit(true) }
                        .help("Quits \(app.name) at once. Unsaved changes are lost.")
                    Button("Quit") { quit(false) }
                        .buttonStyle(.borderedProminent)
                        .help("Quit \(app.name)")
                }
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, AppRow.overhang)
        .frame(height: AppRow.height)
        .background(.primary.opacity(0.08), in: .rect(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quit \(app.name)?")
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
            let first = primary + secondary > 0 ? max(Self.height / 2, geometry.size.width * primary) : 0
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
