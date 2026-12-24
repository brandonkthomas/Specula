//
//  BarGraph.swift
//  Specula
//

import SwiftUI

struct BarGraph: View {
    let metric: AppletMetric
    let data: GraphData

    static let height: CGFloat = 130

    var body: some View {
        VStack(spacing: 5) {
            Bars(data: data, color: metric.color, secondaryColor: metric.secondaryColor)
                .overlay(alignment: .topLeading) {
                    PeakBadge(text: data.primaryPeak, name: metric.graphLegend?.primary, color: metric.color)
                }
                .overlay(alignment: .bottomLeading) {
                    PeakBadge(text: data.secondaryPeak, name: metric.graphLegend?.secondary, color: metric.secondaryColor)
                }
            HStack {
                Text("5 minutes ago")
                Spacer()
                Text("now")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .frame(height: Self.height)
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
                context.fill(Path(roundedRect: track, cornerRadius: barWidth / 2), with: .style(.primary.opacity(0.07)))
                if let path = bar(index, data.primary[index], from: middle - gap, height: middle - gap, upward: true) {
                    context.fill(path, with: .color(color))
                }
                if let secondary = data.secondary,
                   let path = bar(index, secondary[index], from: middle + gap, height: size.height - middle - gap, upward: false) {
                    context.fill(path, with: .color(secondaryColor))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
