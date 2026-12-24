//
//  MenuBarFigures.swift
//  Specula
//
//  Draws the menu bar item.
//

import SwiftUI

struct MenuBarFigures: View {
    let items: [MenuBarItem]

    private static let spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(items) { MenuBarFigure(item: $0) }
        }
        .frame(height: 22)
    }

    /// The item at a distance from the left edge of the image. Gaps belong to the nearer item, and
    /// whatever lies beyond either end to the item there.
    static func item(at x: CGFloat, in items: [MenuBarItem]) -> MenuBarItem? {
        var end: CGFloat = 0
        return items.first { item in
            ImageRenderer(content: MenuBarFigure(item: item)).render { size, _ in end += size.width }
            defer { end += spacing }
            return x < end + spacing / 2
        } ?? items.last
    }

    /// A template: macOS colors it to stand out from whatever the wallpaper puts behind the menu bar.
    static func image(of items: [MenuBarItem], scale: CGFloat) -> NSImage? {
        guard !items.isEmpty else { return NSImage(systemSymbolName: "binoculars.fill", accessibilityDescription: "Specula") }
        let renderer = ImageRenderer(content: MenuBarFigures(items: items))
        renderer.scale = max(2, scale)
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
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
