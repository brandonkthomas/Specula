//
//  MetricCard.swift
//  Specula
//
//  The main card: headline, graph of the last five minutes, busiest apps. A lens over the graph
//  narrows all of it down to a few bars.
//

import SpeculaCore
import SwiftUI

struct MetricCard: View {
    let metric: AppletMetric
    let snapshot: SystemSnapshot
    let recent: RecentHistory
    let appCount: Int
    let includesSystem: Bool

    /// The bars under the lens, while there is one.
    @State private var lens: ClosedRange<Int>?

    var body: some View {
        let graph = metric.graph(from: recent, endingAt: snapshot.date)
        VStack(spacing: 10) {
            if let lens {
                MetricHeadline(title: metric.title, value: graph.average(in: lens).map(metric.graphValue), detail: Self.interval(of: lens, endingAt: snapshot.date))
            } else {
                MetricHeadline(title: metric.title, value: metric.value(in: snapshot), detail: metric.detail(in: snapshot))
            }
            if metric.systemStatus(in: snapshot).isBroken {
                Unavailable()
                    .frame(height: BarGraph.height)
            } else {
                BarGraph(metric: metric, data: graph, lens: $lens)
            }
            Divider()
            if metric.appStatus(in: snapshot).isBroken {
                Unavailable()
                    .padding(.vertical, 8)
            } else {
                AppList(metric: metric, apps: AppRow.Content.top(appCount, by: metric, of: usages, includingSystem: includesSystem), count: appCount)
            }
        }
        .padding(14)
        .card()
    }

    private var usages: [AppUsage] {
        guard let lens else { return snapshot.usages() }
        return recent.apps.usages(inSpans: Self.spans(of: lens, endingAt: snapshot.date), splittingMacOS: true)
    }

    // MARK: - Bars and time

    private static func spans(of bars: ClosedRange<Int>, endingAt date: Date) -> ClosedRange<Int> {
        let first = RecentApps.span(at: date) - (GraphData.barCount - 1)
        return first + bars.lowerBound...first + bars.upperBound
    }

    private static func interval(of bars: ClosedRange<Int>, endingAt date: Date) -> String {
        let spans = spans(of: bars, endingAt: date)
        return (RecentApps.start(ofSpan: spans.lowerBound)..<RecentApps.start(ofSpan: spans.upperBound + 1))
            .formatted(.interval.hour().minute().second())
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
                    .monospacedDigit()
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
    /// Room is kept for this many, so that the window doesn't change size as apps come and go.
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
