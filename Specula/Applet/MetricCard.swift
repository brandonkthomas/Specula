//
//  MetricCard.swift
//  Specula
//
//  The main card: headline, graph of the last minutes, busiest apps. A lens over the graph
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
    let graphScale: GraphScale
    @Binding var range: GraphRange
    let quit: (_ id: AppUsage.ID, _ force: Bool) -> LocalizedStringResource?

    /// The bars under the lens, while there is one.
    @State private var lens: ClosedRange<Int>?
    /// What is being searched for; nil while not searching.
    @State private var query: String?
    @State private var isHovered = false
    @State private var hoveredApp: AppUsage.ID?
    @State private var quitting: AppList.Quitting?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let graph = metric.graph(from: recent, range: range, scale: graphScale, endingAt: snapshot.date)
        let apps = apps
        // It may have left the list from under the pointer.
        let app = hoveredApp.flatMap { id in apps.contains { $0.id == id } ? id : nil }
        VStack(spacing: 8) {
            if let lens {
                MetricHeadline(title: metric.title, value: graph.average(in: lens).map(metric.graphValue), detail: intervalText(of: lens))
            } else {
                MetricHeadline(title: metric.title, value: metric.value(in: snapshot), detail: metric.detail(in: snapshot))
            }
            if metric.systemStatus(in: snapshot).isBroken {
                Unavailable()
                    .frame(height: BarGraph.height)
            } else {
                BarGraph(metric: metric, data: app.map { metric.graph(ofApp: $0, from: recent, range: range, scale: graphScale, in: snapshot) } ?? graph,
                         isOfApp: app != nil, lens: $lens, range: $range)
                    .overlay(alignment: .bottomTrailing) {
                        if isHovered, lens == nil, query == nil {
                            SearchButton { query = "" }
                                .padding(.bottom, BarGraph.captionHeight)
                        }
                    }
            }
            Divider()
            if metric.appStatus(in: snapshot).isBroken {
                Unavailable()
                    .padding(.vertical, 8)
            } else {
                if query != nil {
                    // A field on its way out still writes to its binding; that must not start the search again.
                    SearchField(query: Binding { query ?? "" } set: { if query != nil { query = $0 } }) { query = nil }
                }
                AppList(metric: metric, apps: apps,
                        visibleCount: query == nil ? appCount : max(appCount, AppList.searchCount),
                        emptyText: emptyText,
                        hovered: $hoveredApp,
                        quitting: $quitting,
                        canQuit: { snapshot.group(of: $0).map(ProcessControl.canQuit) ?? false },
                        quit: quit)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .unfold, value: query == nil)
        .card()
        .onHover { isHovered = $0 }
        .background(TypingCatcher(onText: { query = (query ?? "") + $0 }, onEscape: cancel))
        .onChange(of: metric) { quitting = nil }
        .onChange(of: query) { quitting = nil }
        // The app may quit by itself while the question stands.
        .onChange(of: quitting.map { snapshot.group(of: $0.id) == nil }) { if $1 == true { quitting = nil } }
        .onDisappear {
            query = nil
            lens = nil
        }
    }

    private var emptyText: LocalizedStringResource {
        if metric.appStatus(in: snapshot) == .starting { return "Collecting data…" }
        return query == nil ? "No activity" : "No results"
    }

    /// Escape takes back one thing at a time.
    private func cancel() -> Bool {
        if quitting != nil {
            quitting = nil
            return true
        }
        guard query != nil else { return false }
        query = nil
        return true
    }

    /// Busiest first: the top few, or when searching every match, busy or not.
    private var apps: [AppUsage] {
        // macOS as a whole says little about a moment in the past, and can't be searched.
        let isSplit = query != nil
        var usages = lens.map { bars in
            let interval = range.interval(of: bars, endingAt: snapshot.date)
            return recent.apps.usages(from: interval.lowerBound, to: interval.upperBound, splittingMacOS: true)
        }
            ?? snapshot.usages(splittingMacOS: isSplit)
        if !includesSystem { usages.removeAll(where: \.isSystem) }
        if let query {
            if !query.isEmpty { usages.removeAll { !$0.name.localizedStandardContains(query) } }
        } else if quitting == nil {
            usages.removeAll { $0.value(for: metric.appMetric) < metric.minimumAppValue }
        }
        usages.sort {
            let first = $0.value(for: metric.appMetric), second = $1.value(for: metric.appMetric)
            return first == second ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : first > second
        }
        let listed = query == nil ? Array(usages.prefix(appCount)) : usages
        guard let quitting else { return listed }
        let byID = Dictionary(usages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return quitting.order.compactMap { byID[$0] }
    }

    /// "10:44:10 – 10:44:40 PM"; without the seconds where bars are minutes wide.
    private func intervalText(of bars: ClosedRange<Int>) -> String {
        let interval = range.interval(of: bars, endingAt: snapshot.date)
        let style = Date.IntervalFormatStyle.interval.hour().minute()
        return interval.formatted(range.barWidth < 60 ? style.second() : style)
    }
}

private struct MetricHeadline: View {
    let title: LocalizedStringResource
    let value: String?
    let detail: String

    var body: some View {
        HStack {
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
        // As far from the graph as from the edge of the card.
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Shown instead of a zero when macOS gives no figures.
struct Unavailable: View {
    var body: some View {
        Label("Unavailable", systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }
}

