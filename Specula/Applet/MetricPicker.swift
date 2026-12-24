//
//  MetricPicker.swift
//  Specula
//

import SwiftUI

struct MetricPicker: View {
    let metrics: [AppletMetric]
    let selected: AppletMetric
    let select: (AppletMetric) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(metrics) { metric in
                MetricButton(metric: metric, isSelected: metric == selected) { select(metric) }
            }
        }
    }
}

private struct MetricButton: View {
    let metric: AppletMetric
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: metric.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(isSelected ? AnyShapeStyle(metric.color.gradient) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9, style: .continuous))
                .padding(4)
                .card(cornerRadius: 13)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text(metric.title))
        .accessibilityLabel(Text(metric.title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
