//
//  RangePicker.swift
//  Specula
//
//  The line under the graph. It says how far the graph reaches back, and unfolds into a choice when
//  the pointer is on it.
//

import SwiftUI

struct RangePicker: View {
    @Binding var range: GraphRange

    @State private var isUnfolded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            if isUnfolded {
                ForEach(GraphRange.allCases) { choice in
                    RangeButton(range: choice, isSelected: choice == range) { range = choice }
                }
                .transition(.opacity)
            } else {
                Text(range.startTitle)
                    .padding(.vertical, 3)
                    .contentShape(.rect)
                    .onHover { if $0 { unfold(true) } }
                    .transition(.opacity)
                Spacer()
                Text("now")
                    .transition(.opacity)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .onHover { if !$0 { unfold(false) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Graph range")
        .accessibilityValue(Text(range.startTitle))
        .accessibilityAdjustableAction { direction in
            let all = GraphRange.allCases, index = all.firstIndex(of: range)! + (direction == .increment ? 1 : -1)
            if all.indices.contains(index) { range = all[index] }
        }
    }

    private func unfold(_ isUnfolded: Bool) {
        withAnimation(reduceMotion ? nil : .unfold) { self.isUnfolded = isUnfolded }
    }
}

private struct RangeButton: View {
    let range: GraphRange
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(range.title)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 16)
                .background(.primary.opacity(isSelected ? 0.15 : isHovered ? 0.08 : 0), in: .rect(cornerRadius: 5, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
