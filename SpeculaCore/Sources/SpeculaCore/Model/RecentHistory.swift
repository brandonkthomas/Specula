//
//  RecentHistory.swift
//  SpeculaCore
//
//  The last few minutes of system figures, in memory, for live graphs. Points keep their time, because
//  the time between samples varies: with what is on screen, and with sleep.
//

import Foundation

public struct RecentSeries: Sendable {
    public struct Point: Sendable {
        public var date: Date
        /// nil where there was no reading.
        public var value: Double?
    }

    /// How far back points are kept.
    public static let retention: TimeInterval = 10 * 60

    public private(set) var points: [Point] = []

    public init() {}

    public mutating func append(_ value: Double?, at date: Date) {
        // The clock was set back: start over rather than mix timelines.
        if let last = points.last, last.date > date { points.removeAll() }
        points.append(Point(date: date, value: value))
        let cutoff = date.addingTimeInterval(-Self.retention)
        if let keep = points.firstIndex(where: { $0.date >= cutoff }), keep > 0 { points.removeFirst(keep) }
    }

    /// The latest value; nil if the latest sample had none.
    public var last: Double? { points.last?.value }

    /// Averages over `count` consecutive spans of `width` seconds, oldest first, the last one containing
    /// `date`. nil where nothing was read. Spans start at multiples of `width`, so a bar in a graph keeps
    /// its value once its time is over instead of changing with every sample.
    public func averages(count: Int, width: TimeInterval, endingAt date: Date) -> [Double?] {
        guard count > 0, width > 0 else { return [] }
        let newest = Int((date.timeIntervalSinceReferenceDate / width).rounded(.down))
        var sums = [Double](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)
        for point in points {
            guard let value = point.value else { continue }
            let index = count - 1 - (newest - Int((point.date.timeIntervalSinceReferenceDate / width).rounded(.down)))
            guard sums.indices.contains(index) else { continue }
            sums[index] += value
            counts[index] += 1
        }
        return zip(sums, counts).map { $1 > 0 ? $0 / Double($1) : nil }
    }
}

public struct RecentHistory: Sendable {
    public private(set) var cpuUser = RecentSeries()
    public private(set) var cpuSystem = RecentSeries()
    public private(set) var memory = RecentSeries()
    public private(set) var gpu = RecentSeries()
    public private(set) var diskRead = RecentSeries()
    public private(set) var diskWrite = RecentSeries()
    public private(set) var netIn = RecentSeries()
    public private(set) var netOut = RecentSeries()
    public private(set) var power = RecentSeries()
    public private(set) var battery = RecentSeries()
    public private(set) var temperature = RecentSeries()
    public private(set) var apps = RecentApps()

    public init() {}

    public mutating func append(_ snapshot: SystemSnapshot) {
        let date = snapshot.date
        func value(_ reader: Reader, _ value: Double) -> Double? { snapshot.status(of: reader) == .working ? value : nil }
        cpuUser.append(value(.cpu, snapshot.cpu.user), at: date)
        cpuSystem.append(value(.cpu, snapshot.cpu.system), at: date)
        memory.append(value(.memory, snapshot.memory.usedFraction), at: date)
        gpu.append(value(.gpu, snapshot.gpu.utilization), at: date)
        diskRead.append(value(.disk, snapshot.disk.readRate), at: date)
        diskWrite.append(value(.disk, snapshot.disk.writeRate), at: date)
        netIn.append(value(.network, snapshot.network.inRate), at: date)
        netOut.append(value(.network, snapshot.network.outRate), at: date)
        power.append(snapshot.battery.hasPowerReading ? value(.battery, snapshot.battery.systemPower) : nil, at: date)
        battery.append(snapshot.battery.isPresent ? value(.battery, snapshot.battery.charge) : nil, at: date)
        temperature.append(snapshot.sensors.cpuTemperature, at: date)
        apps.append(snapshot)
    }
}
