//
//  GraphRange.swift
//  Specula
//
//  How far back the graph reaches, what its bars stand for, and how high they go.
//

import Foundation

enum GraphRange: Int, CaseIterable, Identifiable {
    case minute = 1, fiveMinutes = 5, quarter = 15, half = 30, hour = 60

    static let barCount = 30

    var id: Self { self }

    var title: LocalizedStringResource { "\(rawValue)m" }

    /// Under the left end of the graph.
    var startTitle: LocalizedStringResource { rawValue == 1 ? "1 minute ago" : "\(rawValue) minutes ago" }

    /// Seconds.
    var barWidth: TimeInterval { TimeInterval(rawValue * 60) / TimeInterval(Self.barCount) }

    /// The time the bars stand for, in a graph that ends at `date`.
    func interval(of bars: ClosedRange<Int>, endingAt date: Date) -> Range<Date> {
        // Bars start at multiples of their width.
        let newest = (date.timeIntervalSinceReferenceDate / barWidth).rounded(.down)
        func start(_ bar: Int) -> Date { Date(timeIntervalSinceReferenceDate: (newest - Double(Self.barCount - 1 - bar)) * barWidth) }
        return start(bars.lowerBound)..<start(bars.upperBound + 1)
    }
}

/// What the top of a graph stands for. Rates and watts have no 100%, so those always go by the highest value.
enum GraphScale: String, CaseIterable, Identifiable {
    case highest, full

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .highest: "Highest value"
        case .full: "100%"
        }
    }
}
