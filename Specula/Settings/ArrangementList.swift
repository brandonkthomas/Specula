//
//  ArrangementList.swift
//  Specula
//
//  Switches in an order the user can change by dragging. Not a List, whose own dragging stops
//  working after one move inside a form.
//

import SwiftUI

struct ArrangementList<Item: RawRepresentable & CaseIterable & Hashable & Identifiable, Accessory: View>: View where Item.RawValue == String {
    @Binding var arrangement: Arrangement<Item>
    let title: (Item) -> LocalizedStringResource
    let symbol: (Item) -> String
    @ViewBuilder let accessory: (Item) -> Accessory

    private struct Drag: Equatable {
        var item: Item
        var distance: CGFloat
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Goes back to nil by itself when a drag ends, however it ends.
    @GestureState(resetTransaction: Transaction(animation: .unfold)) private var drag: Drag?

    private static var rowHeight: CGFloat { 30 }

    var body: some View {
        let order = arrangement.order
        let source = drag.flatMap { order.firstIndex(of: $0.item) }
        let target = source.map { Self.target(from: $0, distance: drag?.distance ?? 0, count: order.count) }
        VStack(spacing: 0) {
            ForEach(Array(order.enumerated()), id: \.element.id) { index, item in
                let isDragged = index == source
                row(item, isLast: index == order.count - 1)
                    .background(.background.opacity(isDragged ? 1 : 0), in: .rect(cornerRadius: 6))
                    .shadow(color: .black.opacity(isDragged ? 0.25 : 0), radius: 4, y: 1)
                    .offset(y: isDragged ? Self.clamped(drag?.distance ?? 0, from: index, count: order.count) : 0)
                    .offset(y: isDragged ? 0 : Self.shift(of: index, source: source, target: target))
                    .animation(reduceMotion || source == nil ? nil : .unfold, value: target)
                    .zIndex(isDragged ? 1 : 0)
                    .gesture(dragGesture(for: item))
            }
        }
    }

    private func row(_ item: Item, isLast: Bool) -> some View {
        HStack {
            Toggle(isOn: $arrangement[isVisible: item]) { Text(title(item)) }
                .toggleStyle(.checkbox)
                .labelsHidden()
            Label { Text(title(item)) } icon: { Image(systemName: symbol(item)).frame(width: 20) }
                .accessibilityHidden(true)
                .contentShape(.rect)
                .onTapGesture { arrangement[isVisible: item].toggle() }
            Spacer()
            accessory(item)
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(height: Self.rowHeight)
        .contentShape(.rect)
        .overlay(alignment: .bottom) {
            if !isLast { Divider() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move up") { move(item, by: -1) }
        .accessibilityAction(named: "Move down") { move(item, by: 1) }
    }

    // MARK: - Moving

    private func dragGesture(for item: Item) -> some Gesture {
        // Measured in the window: the row itself moves along with the pointer.
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($drag) { value, state, _ in state = Drag(item: item, distance: value.translation.height) }
            .onEnded { value in
                guard let source = arrangement.order.firstIndex(of: item) else { return }
                let target = Self.target(from: source, distance: value.translation.height, count: arrangement.order.count)
                withAnimation(reduceMotion ? nil : .unfold) { move(item, by: target - source) }
            }
    }

    private func move(_ item: Item, by places: Int) {
        guard places != 0, let source = arrangement.order.firstIndex(of: item) else { return }
        let target = min(max(0, source + places), arrangement.order.count - 1)
        arrangement.move(from: [source], to: target > source ? target + 1 : target)
    }

    private static func clamped(_ distance: CGFloat, from source: Int, count: Int) -> CGFloat {
        min(max(distance, -CGFloat(source) * rowHeight), CGFloat(count - 1 - source) * rowHeight)
    }

    private static func target(from source: Int, distance: CGFloat, count: Int) -> Int {
        source + Int((clamped(distance, from: source, count: count) / rowHeight).rounded())
    }

    /// Rows between where the dragged one was and where it would land make room for it.
    private static func shift(of index: Int, source: Int?, target: Int?) -> CGFloat {
        guard let source, let target else { return 0 }
        if source < index, index <= target { return -rowHeight }
        if target <= index, index < source { return rowHeight }
        return 0
    }
}
