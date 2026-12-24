//
//  MenuBarLabel.swift
//  Specula
//
//  The menu bar item. A menu bar extra only takes an image and a text, so the figures are drawn into
//  one image. It is a template: macOS colors it to stand out from whatever the wallpaper puts behind
//  the menu bar.
//

import SpeculaCore
import SwiftUI

struct MenuBarLabel: View {
    let model: AppModel
    let preferences: Preferences

    var body: some View {
        MenuBarImage(items: MenuBarItem.items(for: preferences.menuBarMetrics.visible, in: model.snapshot), style: preferences.menuBarStyle)
    }
}

struct MenuBarItem: Identifiable, Equatable {
    var metric: AppletMetric
    var value: String
    var id: AppletMetric { metric }

    static func items(for metrics: [AppletMetric], in snapshot: SystemSnapshot) -> [MenuBarItem] {
        metrics.map { MenuBarItem(metric: $0, value: $0.value(in: snapshot) ?? "–") }
    }
}

/// Only drawn again when a figure changes.
private struct MenuBarImage: View {
    let items: [MenuBarItem]
    let style: MenuBarStyle

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if items.isEmpty {
            Image(systemName: "binoculars.fill")
                .accessibilityLabel("Specula")
        } else {
            Image(nsImage: image)
                .accessibilityLabel(items.map { "\(String(localized: $0.metric.title)) \($0.value)" }.joined(separator: ", "))
        }
    }

    private var image: NSImage {
        let renderer = ImageRenderer(content: MenuBarFigures(items: items, style: style))
        renderer.scale = max(2, displayScale)
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = true
        return image
    }
}

struct MenuBarFigures: View {
    let items: [MenuBarItem]
    let style: MenuBarStyle

    var body: some View {
        HStack(spacing: style == .stacked ? 7 : 9) {
            ForEach(items) { MenuBarFigure(item: $0, style: style) }
        }
        .frame(height: 22)
    }
}

private struct MenuBarFigure: View {
    let item: MenuBarItem
    let style: MenuBarStyle

    var body: some View {
        switch style {
        case .iconAndValue:
            HStack(spacing: 3) {
                Image(systemName: item.metric.symbol)
                    .font(.system(size: 12, weight: .medium))
                SteadyText(text: item.value, widest: item.metric.widestValue)
                    .font(.system(size: 12, weight: .medium))
            }
        case .stacked:
            VStack(spacing: -1) {
                Text(item.metric.shortTitle)
                    .font(.system(size: 8, weight: .semibold))
                SteadyText(text: item.value, widest: item.metric.widestValue, alignment: .center)
                    .font(.system(size: 11, weight: .medium))
            }
        case .value:
            SteadyText(text: item.value, widest: item.metric.widestValue)
                .font(.system(size: 12, weight: .medium))
        }
    }
}

/// Takes up the room of its widest value, so that the items beside it stay put.
private struct SteadyText: View {
    let text: String
    let widest: String
    var alignment: Alignment = .leading

    var body: some View {
        ZStack(alignment: alignment) {
            Text(widest).hidden()
            Text(text)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}
