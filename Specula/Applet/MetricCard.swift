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
    let temperatureUnit: TemperatureUnit
    @Binding var range: GraphRange
    let quit: (_ id: AppUsage.ID, _ force: Bool) -> LocalizedStringResource?

    @State private var lens: GraphLens?
    /// What is being searched for; nil while not searching.
    @State private var query: String?
    @State private var isHovered = false
    @State private var hoveredApp: AppUsage.ID?
    @State private var quitting: AppList.Quitting?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let graph = metric.graph(from: recent, range: range, scale: graphScale, endingAt: snapshot.date)
        let bars = lens?.bars(in: range, endingAt: snapshot.date)
        let apps = apps(in: bars)
        // It may have left the list from under the pointer.
        let app = hoveredApp.flatMap { id in apps.contains { $0.id == id } ? id : nil }
        VStack(spacing: 8) {
            if let bars {
                MetricHeadline(title: metric.title, detail: intervalText(of: bars),
                               value: graph.average(in: bars).map(metric.graphValue), valueDetail: averageDetail(of: graph, in: bars))
            } else {
                let transferred = graph.total(in: 0...GraphRange.barCount - 1, range: range, endingAt: snapshot.date)
                MetricHeadline(title: metric.title, detail: metric.detail(in: snapshot), value: metric.value(in: snapshot),
                               valueDetail: metric.secondaryDetail(in: snapshot, transferred: transferred, range: range, temperatureUnit: temperatureUnit))
            }
            if metric.systemStatus(in: snapshot).isBroken {
                Unavailable()
                    .frame(height: BarGraph.height)
            } else {
                BarGraph(metric: metric, data: app.map { metric.graph(ofApp: $0, from: recent, range: range, scale: graphScale, in: snapshot) } ?? graph,
                         isOfApp: app != nil, date: snapshot.date, lens: $lens, range: $range)
                    .overlay(alignment: .bottomTrailing) {
                        if isHovered, lens?.isHeld != false, query == nil {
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
        // A held lens has moved out of the graph along with its bars.
        .onChange(of: bars == nil) { if $1 { lens = nil } }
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
        if query != nil {
            query = nil
            return true
        }
        guard lens?.isHeld == true else { return false }
        lens = nil
        return true
    }

    /// Busiest first: the top few, or when searching every match, busy or not.
    private func apps(in bars: ClosedRange<Int>?) -> [AppUsage] {
        // macOS as a whole says little about a moment in the past, and can't be searched.
        let isSplit = query != nil
        var usages = bars.map { bars in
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

    /// What goes with the average under the lens.
    private func averageDetail(of graph: GraphData, in bars: ClosedRange<Int>) -> String {
        switch metric {
        case .network, .disk:
            return String(localized: "\(Format.storage(UInt64(graph.total(in: bars, range: range, endingAt: snapshot.date)))) in total")
        case .cpu:
            let temperatures = recent.averages(of: .temperature, count: GraphRange.barCount, width: range.barWidth, endingAt: snapshot.date)[bars]
                .compactMap { $0 }
            guard !temperatures.isEmpty else { return "" }
            return Format.temperature(temperatures.reduce(0, +) / Double(temperatures.count), in: temperatureUnit)
        case .memory, .gpu, .energy: return String(localized: "Average")
        }
    }

    /// "10:44:10 – 10:44:40 PM"; without the seconds where bars are minutes wide.
    private func intervalText(of bars: ClosedRange<Int>) -> String {
        let interval = range.interval(of: bars, endingAt: snapshot.date)
        let style = Date.IntervalFormatStyle.interval.hour().minute()
        return interval.formatted(range.barWidth < 60 ? style.second() : style)
    }
}

/// What the card is about on the left, the figure on the right, each with a line of context.
private struct MetricHeadline: View {
    let title: LocalizedStringResource
    let detail: String
    let value: String?
    let valueDetail: String

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                Text(value ?? "–").monospacedDigit()
            }
            .font(.headline)
            HStack {
                // Keeps the line where there is nothing to say.
                Text(detail.isEmpty ? " " : detail)
                Spacer()
                Text(valueDetail).layoutPriority(1)
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        // As far from the graph as from the edge of the card.
        .padding(.bottom, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue([value, valueDetail, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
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

