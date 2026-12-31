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

    /// The bars that have a part in the time, in a graph that ends at `date`; nil if it is out of sight.
    func bars(covering interval: Range<Date>, endingAt date: Date) -> ClosedRange<Int>? {
        let newest = (date.timeIntervalSinceReferenceDate / barWidth).rounded(.down)
        func bar(_ step: Double) -> Int { Self.barCount - 1 - Int(newest - step) }
        let first = bar((interval.lowerBound.timeIntervalSinceReferenceDate / barWidth).rounded(.down))
        let last = bar((interval.upperBound.timeIntervalSinceReferenceDate / barWidth).rounded(.up) - 1)
        guard first <= last, first < Self.barCount, last >= 0 else { return nil }
        return max(0, first)...min(last, Self.barCount - 1)
    }
}

/// The part of the graph being looked at.
enum GraphLens: Equatable {
    /// A few bars at the pointer.
    case following(ClosedRange<Int>)
    /// A time picked by dragging. It moves along with its bars, and stays until it is closed.
    case held(Range<Date>)

    var isHeld: Bool { if case .held = self { true } else { false } }

    func bars(in range: GraphRange, endingAt date: Date) -> ClosedRange<Int>? {
        switch self {
        case .following(let bars): bars
        case .held(let interval): range.bars(covering: interval, endingAt: date)
        }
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
