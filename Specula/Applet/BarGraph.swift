//
//  BarGraph.swift
//  Specula
//

import SwiftUI

struct BarGraph: View {
    let metric: AppletMetric
    let data: GraphData
    /// Whether the data is one app's rather than the whole Mac's.
    let isOfApp: Bool
    /// The bars picked out by the pointer.
    @Binding var lens: ClosedRange<Int>?

    @State private var isHovered = false

    static let height: CGFloat = 130
    private static let lensWidth = 3
    /// The line under the bars, with the space above it.
    static let captionHeight: CGFloat = 18

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                Bars(data: data, color: metric.color, secondaryColor: metric.secondaryColor, lens: lens)
                    .overlay(alignment: .topLeading) {
                        PeakBadge(text: data.primaryPeak(in: lens).map(text), name: legend?.primary, color: metric.color)
                    }
                    .overlay(alignment: .bottomLeading) {
                        PeakBadge(text: data.secondaryPeak(in: lens).map(text), name: legend?.secondary, color: metric.secondaryColor)
                    }
                    .overlay(alignment: .topTrailing) {
                        if isHovered, lens == nil { GraphButtonLabel(symbol: "binoculars").accessibilityHidden(true) }
                    }
                    .contentShape(.rect)
                    .onContinuousHover { track($0, in: geometry.size) }
            }
            HStack {
                Text("5 minutes ago")
                Spacer()
                Text("now")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(height: Self.captionHeight, alignment: .bottom)
        }
        .frame(height: Self.height)
    }

    private func text(_ value: Double) -> String { isOfApp ? metric.appValue(value) : metric.graphValue(value) }

    private var legend: (primary: LocalizedStringResource, secondary: LocalizedStringResource)? {
        isOfApp && metric == .cpu ? nil : metric.graphLegend
    }

    /// The lens starts where the pointer touches the binoculars and follows it until it leaves the graph.
    private func track(_ phase: HoverPhase, in size: CGSize) {
        guard case .active(let location) = phase else {
            isHovered = false
            lens = nil
            return
        }
        isHovered = true
        guard lens != nil || location.x >= size.width - GraphButtonLabel.size && location.y <= GraphButtonLabel.size else { return }
        let bar = Int(location.x / size.width * CGFloat(GraphData.barCount))
        let first = min(max(0, bar - Self.lensWidth / 2), GraphData.barCount - Self.lensWidth)
        let bars = first...first + Self.lensWidth - 1
        if lens != bars { lens = bars }
    }
}

/// A small button in a corner of the graph.
struct GraphButtonLabel: View {
    let symbol: String

    static let size: CGFloat = 24

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .frame(width: Self.size, height: Self.size)
            .background(.background.opacity(0.8), in: .rect(cornerRadius: 6, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.2)) }
            .contentShape(.rect)
    }
}

/// The highest bar of one side, which is also what gives the graph its scale.
private struct PeakBadge: View {
    let text: String?
    let name: LocalizedStringResource?
    let color: Color

    var body: some View {
        if let text {
            HStack(spacing: 4) {
                if let name { Text(name).foregroundStyle(.secondary) }
                Text(text).fontWeight(.semibold).monospacedDigit()
            }
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.25), in: .rect(cornerRadius: 5))
            .background(.background.opacity(0.7), in: .rect(cornerRadius: 5))
            .padding(6)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct Bars: View {
    let data: GraphData
    let color: Color
    let secondaryColor: Color
    let lens: ClosedRange<Int>?

    var body: some View {
        Canvas { context, size in
            let count = data.primary.count
            guard count > 0 else { return }
            let step = size.width / CGFloat(count)
            let barWidth = (step * 0.72).rounded(.down)
            let isTwoSided = data.secondary != nil
            let middle = isTwoSided ? (size.height / 2).rounded() : size.height
            let gap: CGFloat = isTwoSided ? 0.5 : 0

            func bar(_ index: Int, _ value: Double?, from base: CGFloat, height: CGFloat, upward: Bool) -> Path? {
                guard let value else { return nil }
                // A measured nothing still shows as a dot; only a gap in the data is empty.
                let length = max(barWidth / 2, height * min(1, value / data.scale))
                let rect = CGRect(x: CGFloat(index) * step + (step - barWidth) / 2, y: upward ? base - length : base, width: barWidth, height: length)
                let radius = barWidth / 2
                return Path(roundedRect: rect, cornerRadii: upward
                    ? RectangleCornerRadii(topLeading: radius, bottomLeading: 0, bottomTrailing: 0, topTrailing: radius)
                    : RectangleCornerRadii(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0))
            }

            for index in 0..<count {
                let track = CGRect(x: CGFloat(index) * step + (step - barWidth) / 2, y: 0, width: barWidth, height: size.height)
                context.fill(Path(roundedRect: track, cornerRadius: barWidth / 2), with: .style(.primary.opacity(lens?.contains(index) == true ? 0.25 : 0.07)))
                if let path = bar(index, data.primary[index], from: middle - gap, height: middle - gap, upward: true) {
                    context.fill(path, with: .color(color))
                }
                if let secondary = data.secondary,
                   let path = bar(index, secondary[index], from: middle + gap, height: size.height - middle - gap, upward: false) {
                    context.fill(path, with: .color(secondaryColor))
                }
            }

            if let lens {
                let frame = CGRect(x: CGFloat(lens.lowerBound) * step, y: 0, width: CGFloat(lens.count) * step, height: size.height)
                    .insetBy(dx: -1, dy: 0)
                    .intersection(CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
                context.stroke(Path(roundedRect: frame, cornerRadius: 4), with: .color(.accentColor), lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}
