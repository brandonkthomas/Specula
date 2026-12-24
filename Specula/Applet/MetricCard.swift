//
//  MetricCard.swift
//  Specula
//
//  The main card: headline, graph of the last five minutes, busiest apps.
//

import SpeculaCore
import SwiftUI

struct MetricCard: View {
    let metric: AppletMetric
    let status: ReaderStatus
    let value: String?
    let detail: String
    let graph: GraphData
    let appStatus: ReaderStatus
    let apps: [AppRow.Content]
    /// Room is kept for this many, so that the window doesn't change size as apps come and go.
    let appCount: Int

    var body: some View {
        VStack(spacing: 10) {
            MetricHeadline(title: metric.title, value: value, detail: detail)
            if status.isBroken {
                Unavailable()
                    .frame(height: BarGraph.height)
            } else {
                BarGraph(metric: metric, data: graph)
            }
            Divider()
            if appStatus.isBroken {
                Unavailable()
                    .padding(.vertical, 8)
            } else {
                AppList(metric: metric, apps: apps, count: appCount)
            }
        }
        .padding(14)
        .card()
    }
}

private struct MetricHeadline: View {
    let title: LocalizedStringResource
    let value: String?
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(value ?? "–")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shown instead of a zero when macOS gives no figures.
private struct Unavailable: View {
    var body: some View {
        Label("Unavailable", systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }
}

private struct AppList: View {
    let metric: AppletMetric
    let apps: [AppRow.Content]
    let count: Int

    private static let spacing: CGFloat = 10

    var body: some View {
        VStack(spacing: Self.spacing) {
            ForEach(apps) { app in
                AppRow(content: app, color: metric.color, secondaryColor: metric.secondaryColor)
            }
            if apps.isEmpty {
                Text("No activity")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: CGFloat(count) * (AppRow.height + Self.spacing) - Self.spacing, alignment: .top)
    }
}
