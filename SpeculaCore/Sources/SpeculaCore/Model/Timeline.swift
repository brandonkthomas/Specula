//
//  Timeline.swift
//  SpeculaCore
//
//  An hour of measurements in little memory: every sample of the last minute, then ever coarser
//  steps. Each step is as fine as the graph that reaches back that far needs it.
//

import Foundation

/// Something measured over a stretch of time, as sums: joining stretches adds them up, and a part of a
/// stretch has its share of them.
protocol TimelineContent: Sendable {
    init()
    mutating func add(_ other: Self)
    func share(_ fraction: Double) -> Self
}

struct Timeline<Content: TimelineContent>: Sendable {
    struct Span: Sendable {
        /// Seconds since the reference date.
        var start: TimeInterval
        var end: TimeInterval
        var content: Content
    }

    /// What is older than `age` is joined into steps of `width` seconds. Newest first. The ages leave room
    /// for the graph of 1, 5 or 15 minutes, whose bars are as wide as the steps before.
    private static var steps: [(age: TimeInterval, width: TimeInterval)] { [(70, 10), (330, 30), (930, 60)] }
    static var retention: TimeInterval { 62 * 60 }

    /// Oldest first, not overlapping. Gaps are times without samples.
    private(set) var spans: [Span] = []
    private var tidiedAt: TimeInterval = -.infinity

    var end: TimeInterval? { spans.last?.end }

    mutating func append(_ content: Content, from start: TimeInterval, to end: TimeInterval) {
        // The clock was set back: start over rather than mix timelines.
        if let last = spans.last, end < last.end - 1 {
            spans.removeAll()
            tidiedAt = -.infinity
        }
        let start = max(start, spans.last?.end ?? start)
        guard end > start else { return }
        spans.append(Span(start: start, end: end, content: content))
        if end - tidiedAt >= 10 {
            tidiedAt = end
            tidy(now: end)
        }
    }

    /// Everything measured in the range, or nil if there is nothing.
    func content(in range: Range<TimeInterval>) -> Content? {
        var result: Content?
        // Usually asked about recent times, so look from the end.
        for span in spans.reversed() where span.start < range.upperBound {
            guard span.end > range.lowerBound else { break }
            let overlap = min(span.end, range.upperBound) - max(span.start, range.lowerBound)
            let share = overlap >= span.end - span.start ? span.content : span.content.share(overlap / (span.end - span.start))
            if result == nil { result = share } else { result!.add(share) }
        }
        return result
    }

    /// The starts of `count` consecutive stretches of `width` seconds, the last of which contains `date`.
    /// They are multiples of the width, so a bar in a graph stands still once its time is over.
    static func starts(count: Int, width: TimeInterval, endingAt date: Date) -> [TimeInterval] {
        let newest = (date.timeIntervalSinceReferenceDate / width).rounded(.down)
        return (0..<count).map { (newest - Double(count - 1 - $0)) * width }
    }

    private mutating func tidy(now: TimeInterval) {
        var result: [Span] = []
        result.reserveCapacity(spans.count)
        for var span in spans where span.end > now - Self.retention {
            guard let width = Self.steps.last(where: { now - span.end > $0.age })?.width else {
                result.append(span)
                continue
            }
            // Cut where steps meet, then join what falls into the same step.
            while true {
                let boundary = ((span.start / width).rounded(.down) + 1) * width
                guard span.end > boundary + 0.001 else { break }
                let fraction = (boundary - span.start) / (span.end - span.start)
                Self.join(Span(start: span.start, end: boundary, content: span.content.share(fraction)), into: &result, width: width)
                span = Span(start: boundary, end: span.end, content: span.content.share(1 - fraction))
            }
            Self.join(span, into: &result, width: width)
        }
        spans = result
    }

    private static func join(_ span: Span, into spans: inout [Span], width: TimeInterval) {
        let step = (span.start / width).rounded(.down)
        if let last = spans.last, (last.start / width).rounded(.down) == step {
            spans[spans.count - 1].end = span.end
            spans[spans.count - 1].content.add(span.content)
        } else {
            spans.append(span)
        }
    }
}
