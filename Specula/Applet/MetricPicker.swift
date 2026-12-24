//
//  MetricPicker.swift
//  Specula
//
//  A row of buttons, one of them unfolded to show its name and value: the one under the pointer, or
//  else the selected one. Command and a number select the button in that place.
//

import SwiftUI

struct MetricPicker: View {
    struct Item: Identifiable, Equatable {
        var metric: AppletMetric
        var value: String
        var id: AppletMetric { metric }
    }

    let items: [Item]
    let selected: AppletMetric
    let select: (AppletMetric) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: AppletMetric?
    /// Follows `hovered` after a moment, so that crossing the row doesn't set it all in motion.
    @State private var visited: AppletMetric?

    private static let delay = Duration.milliseconds(180)

    var body: some View {
        let unfolded = visited ?? selected
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                MetricButton(item: item, isSelected: item.metric == selected, isUnfolded: item.metric == unfolded, isHovered: item.metric == hovered) {
                    select(item.metric)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .onHover { isInside in
                    if isInside { hovered = item.metric } else if hovered == item.metric { hovered = nil }
                }
            }
        }
        .task(id: hovered) {
            guard hovered != visited, (try? await Task.sleep(for: Self.delay)) != nil else { return }
            withAnimation(reduceMotion ? nil : .unfold) { visited = hovered }
        }
    }
}

private struct MetricButton: View {
    let item: MetricPicker.Item
    let isSelected: Bool
    let isUnfolded: Bool
    let isHovered: Bool
    let action: () -> Void

    private static let iconSize: CGFloat = 26
    private static let padding: CGFloat = 4

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: item.metric.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .background(isSelected ? AnyShapeStyle(item.metric.color.gradient) : AnyShapeStyle(.primary.opacity(0.08)),
                                in: .rect(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.metric.title)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(item.value)
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                }
                .fixedSize()
                .opacity(isUnfolded ? 1 : 0)
            }
            .padding(Self.padding)
            .frame(minWidth: Self.iconSize + 2 * Self.padding, maxWidth: isUnfolded ? .infinity : Self.iconSize + 2 * Self.padding, alignment: .leading)
            .clipShape(.rect(cornerRadius: 11, style: .continuous))
            .card(cornerRadius: 11, isHighlighted: isHovered)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.metric.title))
        .accessibilityValue(item.value)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
