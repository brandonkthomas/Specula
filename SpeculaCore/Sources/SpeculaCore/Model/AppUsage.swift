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

    static func id(ofSystemProcess name: String) -> String { "macos:" + name }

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

/// What every app did over the last few minutes, in spans of ten seconds.
public struct RecentApps: Sendable {
    /// Matches one bar of a five-minute graph with thirty bars.
    public static let spanWidth: TimeInterval = 10
    private static let spanCount = Int(RecentSeries.retention / spanWidth)

    private struct Total {
        var usage: AppUsage
        var samples: Int
    }

    private struct Span {
        var index: Int
        var samples = 0
        /// Sums, for apps and for macOS's processes.
        var totals: [String: Total] = [:]

        mutating func add(_ usage: AppUsage) {
            if totals[usage.id] == nil {
                totals[usage.id] = Total(usage: usage, samples: 1)
            } else {
                totals[usage.id]!.usage.add(usage)
                totals[usage.id]!.samples += 1
            }
        }
    }

    /// Oldest first; spans without samples are missing.
    private var spans: [Span] = []

    public init() {}

    /// The number of the span a moment falls into; consecutive spans have consecutive numbers.
    public static func span(at date: Date) -> Int { Int((date.timeIntervalSinceReferenceDate / spanWidth).rounded(.down)) }

    public static func start(ofSpan index: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(index) * spanWidth) }

    public mutating func append(_ snapshot: SystemSnapshot) {
        guard snapshot.status(of: .processes) == .working else { return }
        let index = Self.span(at: snapshot.date)
        // The clock was set back: start over rather than mix timelines.
        if let last = spans.last, last.index > index { spans.removeAll() }
        if spans.last?.index != index { spans.append(Span(index: index)) }
        spans.removeAll { $0.index <= index - Self.spanCount }

        let last = spans.count - 1
        spans[last].samples += 1
        for app in snapshot.apps {
            spans[last].add(AppUsage(app))
            // Of hundreds of daemons only a few do anything worth looking back at.
            if app.isMacOS { for process in app.systemProcesses() where process.isNoticeable { spans[last].add(process) } }
        }
    }

    /// Averages over the spans; memory over the time the app ran.
    public func usages(inSpans range: ClosedRange<Int>, splittingMacOS: Bool = false) -> [AppUsage] {
        var samples = 0
        var totals: [String: Total] = [:]
        for span in spans where range.contains(span.index) {
            samples += span.samples
            for (id, total) in span.totals {
                if totals[id] == nil { totals[id] = total } else {
                    totals[id]!.usage.add(total.usage)
                    totals[id]!.samples += total.samples
                }
            }
        }
        guard samples > 0 else { return [] }
        return totals.values.compactMap { total in
            let usage = total.usage
            guard splittingMacOS ? usage.id != AppGrouper.systemGroupID : !usage.id.hasPrefix("macos:") else { return nil }
            return usage.divided(by: Double(samples), memoryBy: Double(total.samples))
        }
    }

    /// One figure of one app in each of `count` spans, oldest first, ending with the one `date` is in.
    /// nil where nothing was sampled; zero where the app did nothing or wasn't running.
    public func history(of id: String, count: Int, endingAt date: Date, value: (AppUsage) -> Double) -> [Double?] {
        let newest = Self.span(at: date)
        var result = [Double?](repeating: nil, count: count)
        for span in spans {
            let position = count - 1 - (newest - span.index)
            guard result.indices.contains(position) else { continue }
            result[position] = span.totals[id].map { value($0.usage.divided(by: Double(span.samples), memoryBy: Double($0.samples))) } ?? 0
        }
        return result
    }
}

private extension AppUsage {
    var isNoticeable: Bool {
        cpuPercent >= 0.1 || memory >= 50 * 1_048_576 || diskReadRate + diskWriteRate >= 1_000
            || netInRate + netOutRate > 0 || gpuPercent >= 0.1 || power >= 0.01
    }

    func divided(by samples: Double, memoryBy memorySamples: Double) -> AppUsage {
        var result = self
        result.cpuPercent /= samples
        result.memory /= memorySamples
        result.diskReadRate /= samples
        result.diskWriteRate /= samples
        result.netInRate /= samples
        result.netOutRate /= samples
        result.gpuPercent /= samples
        result.power /= samples
        return result
    }
}
