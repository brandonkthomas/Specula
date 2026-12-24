//
//  AppUsage.swift
//  SpeculaCore
//
//  An app's figures without its processes: at one moment, or averaged over a stretch of time.
//

import Foundation

public struct AppUsage: Identifiable, Hashable, Sendable {
    /// `AppGroup.id`, or "macos:" and the name for one of macOS's own processes.
    public var id: String
    public var name: String
    public var bundlePath: String?
    public var isSystem: Bool
    public var cpuPercent: Double
    public var memory: Double
    public var diskReadRate: Double
    public var diskWriteRate: Double
    public var netInRate: Double
    public var netOutRate: Double
    public var gpuPercent: Double
    public var power: Double

    public init(_ group: AppGroup) {
        id = group.id
        name = group.name
        bundlePath = group.bundlePath
        isSystem = group.isSystem
        cpuPercent = group.cpuPercent
        memory = Double(group.memory)
        diskReadRate = group.diskReadRate
        diskWriteRate = group.diskWriteRate
        netInRate = group.netInRate
        netOutRate = group.netOutRate
        gpuPercent = group.gpuPercent
        power = group.power
    }

    private static let systemProcessPrefix = "macos:"
    static func id(ofSystemProcess name: String) -> String { systemProcessPrefix + name }
    static func isSystemProcess(_ id: String) -> Bool { id.hasPrefix(systemProcessPrefix) }

    init(id: String, name: String, bundlePath: String?, isSystem: Bool, cpuPercent: Double = 0, memory: Double = 0,
         diskReadRate: Double = 0, diskWriteRate: Double = 0, netInRate: Double = 0, netOutRate: Double = 0,
         gpuPercent: Double = 0, power: Double = 0) {
        self.id = id
        self.name = name
        self.bundlePath = bundlePath
        self.isSystem = isSystem
        self.cpuPercent = cpuPercent
        self.memory = memory
        self.diskReadRate = diskReadRate
        self.diskWriteRate = diskWriteRate
        self.netInRate = netInRate
        self.netOutRate = netOutRate
        self.gpuPercent = gpuPercent
        self.power = power
    }

    init(systemProcess process: ProcessSample) {
        id = Self.id(ofSystemProcess: process.name)
        name = process.name
        bundlePath = nil
        isSystem = true
        cpuPercent = process.cpuPercent
        memory = Double(process.memory)
        diskReadRate = process.diskReadRate
        diskWriteRate = process.diskWriteRate
        netInRate = process.netInRate
        netOutRate = process.netOutRate
        gpuPercent = process.gpuPercent
        power = process.power
    }

    public func value(for metric: Metric) -> Double {
        switch metric {
        case .cpu: return cpuPercent
        case .memory: return memory
        case .disk: return diskReadRate + diskWriteRate
        case .network: return netInRate + netOutRate
        case .gpu: return gpuPercent
        case .battery: return power
        default: return 0
        }
    }

    mutating func add(_ other: AppUsage) {
        cpuPercent += other.cpuPercent
        memory += other.memory
        diskReadRate += other.diskReadRate
        diskWriteRate += other.diskWriteRate
        netInRate += other.netInRate
        netOutRate += other.netOutRate
        gpuPercent += other.gpuPercent
        power += other.power
    }
}

extension AppGroup {
    /// Whether this is the group of macOS's own processes.
    public var isMacOS: Bool { id == AppGrouper.systemGroupID }

    /// macOS's own processes one by one; those of the same name count as one.
    func systemProcesses() -> [AppUsage] {
        var usages: [String: AppUsage] = [:]
        for process in processes {
            let usage = AppUsage(systemProcess: process)
            if usages[usage.id]?.add(usage) == nil { usages[usage.id] = usage }
        }
        return Array(usages.values)
    }
}

extension SystemSnapshot {
    /// Every app now. `splittingMacOS` lists macOS's own processes separately instead of as one.
    public func usages(splittingMacOS: Bool = false) -> [AppUsage] {
        apps.flatMap { splittingMacOS && $0.isMacOS ? $0.systemProcesses() : [AppUsage($0)] }
    }
}

extension SystemSnapshot {
    /// The processes behind a row of `usages(splittingMacOS:)`, if they are still running.
    public func group(of id: AppUsage.ID) -> AppGroup? {
        if let app = apps.first(where: { $0.id == id }) { return app }
        guard let macOS = apps.first(where: \.isMacOS) else { return nil }
        let processes = macOS.processes.filter { AppUsage.id(ofSystemProcess: $0.name) == id }
        guard let first = processes.first else { return nil }
        return AppGroup(id: id, name: first.name, bundlePath: nil, bundleIdentifier: nil, isSystem: true, processes: processes)
    }
}

/// Figures of apps, and of macOS's own processes, times the seconds they held for.
struct AppSums: TimelineContent {
    struct Total: Sendable {
        var usage: AppUsage
        /// How long the app ran.
        var seconds: TimeInterval
    }

    /// How long was measured.
    var seconds: TimeInterval = 0
    var totals: [AppUsage.ID: Total] = [:]

    init() {}

    init(_ snapshot: SystemSnapshot, lasting duration: TimeInterval) {
        seconds = duration
        for app in snapshot.apps {
            add(AppUsage(app), lasting: duration)
            if app.isMacOS { app.systemProcesses().forEach { add($0, lasting: duration) } }
        }
    }

    /// Of hundreds of daemons and agents only a few do anything worth looking back at.
    private mutating func add(_ usage: AppUsage, lasting duration: TimeInterval) {
        if usage.isNoticeable { totals[usage.id] = Total(usage: usage.multiplied(by: duration), seconds: duration) }
    }

    mutating func add(_ other: AppSums) {
        seconds += other.seconds
        for (id, total) in other.totals {
            if totals[id] == nil { totals[id] = total } else {
                totals[id]!.usage.add(total.usage)
                totals[id]!.seconds += total.seconds
            }
        }
    }

    func share(_ fraction: Double) -> AppSums {
        var result = self
        result.seconds *= fraction
        result.totals = totals.mapValues { Total(usage: $0.usage.multiplied(by: fraction), seconds: $0.seconds * fraction) }
        return result
    }

    /// Averages over all the time measured; memory over the time the app ran.
    func average(of id: AppUsage.ID) -> AppUsage? {
        guard seconds > 0, let total = totals[id] else { return nil }
        var usage = total.usage.multiplied(by: 1 / seconds)
        usage.memory = total.usage.memory / total.seconds
        return usage
    }
}

/// What every app did over the last hour.
public struct RecentApps: Sendable {
    private(set) var timeline = Timeline<AppSums>()

    public init() {}

    mutating func append(_ sums: AppSums, from start: TimeInterval, to end: TimeInterval) {
        timeline.append(sums, from: start, to: end)
    }

    /// Averages over the time between two moments.
    public func usages(from start: Date, to end: Date, splittingMacOS: Bool = false) -> [AppUsage] {
        guard start < end, let sums = timeline.content(in: start.timeIntervalSinceReferenceDate..<end.timeIntervalSinceReferenceDate) else { return [] }
        return sums.totals.keys.compactMap { id in
            guard splittingMacOS ? id != AppGrouper.systemGroupID : !AppUsage.isSystemProcess(id) else { return nil }
            return sums.average(of: id)
        }
    }

    /// One figure of one app in each of `count` consecutive stretches of `width` seconds, oldest first, the
    /// last one containing `date`. nil where nothing was sampled; zero where the app did nothing to speak of.
    public func history(of id: AppUsage.ID, count: Int, width: TimeInterval, endingAt date: Date, value: (AppUsage) -> Double) -> [Double?] {
        Timeline<AppSums>.starts(count: count, width: width, endingAt: date).map { start in
            timeline.content(in: start..<start + width).map { $0.average(of: id).map(value) ?? 0 }
        }
    }
}

private extension AppUsage {
    var isNoticeable: Bool {
        cpuPercent >= 0.05 || memory >= 20 * 1_048_576 || diskReadRate + diskWriteRate >= 1_000
            || netInRate + netOutRate >= 100 || gpuPercent >= 0.05 || power >= 0.01
    }

    func multiplied(by factor: Double) -> AppUsage {
        var result = self
        result.cpuPercent *= factor
        result.memory *= factor
        result.diskReadRate *= factor
        result.diskWriteRate *= factor
        result.netInRate *= factor
        result.netOutRate *= factor
        result.gpuPercent *= factor
        result.power *= factor
        return result
    }
}
