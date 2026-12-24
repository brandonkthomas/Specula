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
        MenuBarImage(items: MenuBarItem.items(for: preferences, snapshot: model.snapshot, recent: model.recent))
    }
}

/// Only drawn again when a figure changes.
private struct MenuBarImage: View {
    let items: [MenuBarItem]

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if items.isEmpty {
            Image(systemName: "binoculars.fill")
                .accessibilityLabel("Specula")
        } else {
            Image(nsImage: image)
                .accessibilityLabel(items.map { "\(String(localized: $0.module.title)) \($0.value)" }.joined(separator: ", "))
        }
    }

    private var image: NSImage {
        let renderer = ImageRenderer(content: MenuBarFigures(items: items))
        renderer.scale = max(2, displayScale)
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = true
        return image
    }
}

struct MenuBarFigures: View {
    let items: [MenuBarItem]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items) { MenuBarFigure(item: $0) }
        }
        .frame(height: 22)
    }
}

private struct MenuBarFigure: View {
    let item: MenuBarItem

    var body: some View {
        switch item.style {
        case .iconAndValue:
            HStack(spacing: 3) {
                Image(systemName: item.module.symbol)
                    .font(.system(size: 12, weight: .medium))
                SteadyText(text: item.value, widest: item.module.widestValue)
                    .font(.system(size: 12, weight: .medium))
            }
        case .stacked:
            VStack(spacing: -1) {
                Text(item.module.shortTitle)
                    .font(.system(size: 8, weight: .semibold))
                SteadyText(text: item.value, widest: item.module.widestValue, alignment: .center)
                    .font(.system(size: 11, weight: .medium))
            }
        case .value:
            SteadyText(text: item.value, widest: item.module.widestValue)
                .font(.system(size: 13, weight: .medium))
        case .bar:
            HStack(spacing: 2) {
                UprightTitle(text: item.module.shortTitle)
                LevelBar(levels: item.levels)
            }
        case .graph:
            HStack(spacing: 2) {
                UprightTitle(text: item.module.shortTitle)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(item.value)
                        .font(.system(size: 8.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: 9)
                    MiniGraph(values: item.graph)
                }
            }
        }
    }
}

/// Letters above each other, as wide as one.
private struct UprightTitle: View {
    let text: String

    var body: some View {
        VStack(spacing: -1.5) {
            ForEach(Array(text.enumerated()), id: \.offset) { Text(String($0.element)) }
        }
        .font(.system(size: 7, weight: .bold))
    }
}

/// Fills from the bottom. The parts differ in opacity, the only shade a template image has.
private struct LevelBar: View {
    let levels: [Double]

    private static let opacities = [1, 0.65, 0.4]

    var body: some View {
        MenuBarBox {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    ForEach(Array(levels.enumerated().reversed()), id: \.offset) { level in
                        Rectangle()
                            .opacity(Self.opacities[min(level.offset, Self.opacities.count - 1)])
                            .frame(height: geometry.size.height * level.element)
                    }
                }
            }
        }
        .frame(width: 11, height: 18)
    }
}

private struct MiniGraph: View {
    let values: [Double]

    var body: some View {
        MenuBarBox {
            GeometryReader { geometry in
                HStack(alignment: .bottom, spacing: 0.5) {
                    ForEach(Array(values.enumerated()), id: \.offset) { value in
                        Rectangle().frame(height: geometry.size.height * value.element)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(width: 32, height: 11)
    }
}

private struct MenuBarBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        content
            .padding(1.5)
            .clipShape(shape)
            .overlay { shape.strokeBorder(lineWidth: 1) }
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
