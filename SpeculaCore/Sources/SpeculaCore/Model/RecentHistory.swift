//
//  RecentHistory.swift
//  SpeculaCore
//
//  The last hour, in memory, for live graphs: the whole Mac's figures and those of every app. By time
//  rather than by sample, because the time between samples varies: with what is on screen, and with sleep.
//

import Foundation

/// The figures kept of the whole Mac.
public enum RecentFigure: String, CaseIterable, Sendable {
    /// Fractions.
    case cpuUser, cpuSystem, memory, gpu, battery
    /// Bytes per second.
    case diskRead, diskWrite, netIn, netOut
    /// Watts.
    case power
    /// Degrees Celsius.
    case temperature

    var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// Figures times the seconds they held for, and those seconds: none for a figure that wasn't read.
struct FigureSums: TimelineContent, Equatable {
    var totals = SIMD16<Double>()
    var seconds = SIMD16<Double>()

    init() {}

    init(_ snapshot: SystemSnapshot, lasting duration: TimeInterval) {
        func set(_ figure: RecentFigure, _ reader: Reader, _ value: Double?) {
            guard snapshot.status(of: reader) == .working, let value, value.isFinite else { return }
            totals[figure.index] = value * duration
            seconds[figure.index] = duration
        }
        set(.cpuUser, .cpu, snapshot.cpu.user)
        set(.cpuSystem, .cpu, snapshot.cpu.system)
        set(.memory, .memory, snapshot.memory.usedFraction)
        set(.gpu, .gpu, snapshot.gpu.utilization)
        set(.battery, .battery, snapshot.battery.isPresent ? snapshot.battery.charge : nil)
        set(.diskRead, .disk, snapshot.disk.readRate)
        set(.diskWrite, .disk, snapshot.disk.writeRate)
        set(.netIn, .network, snapshot.network.inRate)
        set(.netOut, .network, snapshot.network.outRate)
        set(.power, .battery, snapshot.battery.hasPowerReading ? snapshot.battery.systemPower : nil)
        set(.temperature, .sensors, snapshot.sensors.cpuTemperature)
    }

    func average(_ figure: RecentFigure) -> Double? {
        seconds[figure.index] > 0 ? totals[figure.index] / seconds[figure.index] : nil
    }

    mutating func add(_ other: FigureSums) {
        totals += other.totals
        seconds += other.seconds
    }

    func share(_ fraction: Double) -> FigureSums {
        var result = self
        result.totals *= fraction
        result.seconds *= fraction
        return result
    }
}

public struct RecentHistory: Sendable {
    /// Longest time one sample may stand for. After a longer gap (sleep, a stall) it stands for `usualInterval`.
    static let maximumInterval: TimeInterval = 15
    private static let usualInterval: TimeInterval = 5

    private(set) var figures = Timeline<FigureSums>()
    public private(set) var apps = RecentApps()
    private var latest = FigureSums()
    private var latestTime: TimeInterval?

    public init() {}

    public mutating func append(_ snapshot: SystemSnapshot) {
        let time = snapshot.date.timeIntervalSinceReferenceDate
        let duration = Self.duration(until: time, since: latestTime)
        guard duration > 0 else { return }
        latestTime = time
        latest = FigureSums(snapshot, lasting: duration)
        figures.append(latest, from: time - duration, to: time)
        if snapshot.status(of: .processes) == .working {
            apps.append(AppSums(snapshot, lasting: duration), from: time - duration, to: time)
        }
    }

    /// For what was measured before this launch; oldest first.
    mutating func append(_ figures: FigureSums, _ apps: AppSums, from start: TimeInterval, to end: TimeInterval) {
        self.figures.append(figures, from: start, to: end)
        self.apps.append(apps, from: start, to: end)
    }

    /// How long a sample stands for: the time since the one before.
    static func duration(until time: TimeInterval, since last: TimeInterval?) -> TimeInterval {
        guard let last, time > last - 1 else { return usualInterval }  // The first, or the clock was set back.
        return time - last > maximumInterval ? usualInterval : time - last
    }

    /// The figure in the latest sample; nil if that had none.
    public func last(_ figure: RecentFigure) -> Double? { latest.average(figure) }

    /// Averages over `count` consecutive stretches of `width` seconds, oldest first, the last one containing
    /// `date`. nil where nothing was read.
    public func averages(of figure: RecentFigure, count: Int, width: TimeInterval, endingAt date: Date) -> [Double?] {
        Timeline<FigureSums>.starts(count: count, width: width, endingAt: date).map {
            figures.content(in: $0..<$0 + width)?.average(figure)
        }
    }
}
