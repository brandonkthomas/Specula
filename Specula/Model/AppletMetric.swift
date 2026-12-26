//
//  AppletMetric.swift
//  Specula
//
//  What the applet can show, and how: names, colors, figures.
//

import SpeculaCore
import SwiftUI

enum AppletMetric: String, CaseIterable, Identifiable {
    case cpu, memory, network, disk, gpu, energy

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .network: "Network"
        case .disk: "Disk"
        case .gpu: "GPU"
        case .energy: "Energy"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "network"
        case .disk: "internaldrive"
        case .gpu: "cube.transparent"
        case .energy: "bolt.fill"
        }
    }

    var color: Color {
        switch self {
        case .cpu: .blue
        case .memory: .green
        case .network: .teal
        case .disk: .orange
        case .gpu: .pink
        case .energy: .yellow
        }
    }

    /// The second half of a two-sided graph.
    var secondaryColor: Color {
        switch self {
        case .cpu: .cyan
        case .network: .yellow
        case .disk: .teal
        case .memory, .gpu, .energy: color
        }
    }

    /// The figure of an app in SpeculaCore.
    var appMetric: Metric {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .network: .network
        case .disk: .disk
        case .gpu: .gpu
        case .energy: .battery
        }
    }

    // MARK: - System figures

    private var systemReader: Reader {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .network: .network
        case .disk: .disk
        case .gpu: .gpu
        case .energy: .battery
        }
    }

    private var appReader: Reader { self == .network ? .processNetwork : .processes }

    func systemStatus(in snapshot: SystemSnapshot) -> ReaderStatus { snapshot.status(of: systemReader) }
    func appStatus(in snapshot: SystemSnapshot) -> ReaderStatus {
        let list = snapshot.status(of: .processes)
        return list == .working ? snapshot.status(of: appReader) : list
    }

    /// The headline figure; nil while there is none.
    func value(in snapshot: SystemSnapshot) -> String? {
        guard systemStatus(in: snapshot) == .working else { return nil }
        return switch self {
        case .cpu: Format.percent(snapshot.cpu.total)
        case .memory: Format.percent(snapshot.memory.usedFraction)
        case .network: Format.rate(snapshot.network.inRate + snapshot.network.outRate)
        case .disk: Format.rate(snapshot.disk.readRate + snapshot.disk.writeRate)
        case .gpu: Format.percent(snapshot.gpu.utilization)
        case .energy: snapshot.battery.hasPowerReading ? Format.watts(snapshot.battery.systemPower) : nil
        }
    }

    /// One line of context under the name.
    func detail(in snapshot: SystemSnapshot) -> String {
        switch self {
        case .cpu:
            snapshot.cpu.clusters.map { "\($0.logicalCores) \($0.name)" }.filter { !$0.hasSuffix(" ") }.formatted(.list(type: .and, width: .narrow))
        case .memory: "\(Format.bytes(snapshot.memory.used)) of \(Format.bytes(snapshot.memory.total))"
        case .network: snapshot.network.interfaceKind
        case .disk: snapshot.disk.rootVolume?.name ?? ""
        case .gpu: snapshot.gpu.name
        case .energy: snapshot.battery.isPresent ? Format.percent(snapshot.battery.charge) : ""
        }
    }

    /// One line of context under the headline figure. `transferred` is what the graph adds up to, in bytes.
    func secondaryDetail(in snapshot: SystemSnapshot, transferred: Double, range: GraphRange, temperatureUnit: TemperatureUnit) -> String {
        func temperature(_ celsius: Double?) -> String {
            guard snapshot.status(of: .sensors) == .working, let celsius else { return "" }
            return Format.temperature(celsius, in: temperatureUnit)
        }
        return switch self {
        case .cpu: temperature(snapshot.sensors.cpuTemperature)
        case .gpu: temperature(snapshot.sensors.gpuTemperature)
        case .memory:
            snapshot.memory.swapUsed == 0 ? String(localized: "No swap") : String(localized: "\(Format.bytes(snapshot.memory.swapUsed)) swap")
        case .network: String(localized: "\(Format.storage(UInt64(transferred))) in \(range.rawValue) min")
        case .disk:
            snapshot.disk.rootVolume.map { String(localized: "\(Format.storage($0.used)) used, \(Format.storage($0.free)) free") } ?? ""
        case .energy: batteryDetail(snapshot.battery)
        }
    }

    private func batteryDetail(_ battery: BatteryStats) -> String {
        guard battery.isPresent else { return "" }
        if battery.chargePower >= 0.05 { return String(localized: "Charging at \(Format.watts(battery.chargePower))") }
        if battery.isPluggedIn { return battery.isFullyCharged ? String(localized: "Fully charged") : String(localized: "Not charging") }
        guard let left = battery.timeRemaining else { return String(localized: "On battery") }
        return String(localized: "\(Duration.seconds(left).formatted(.units(allowed: [.hours, .minutes], width: .narrow))) left")
    }

    // MARK: - Per app

    func appValue(_ value: Double) -> String {
        switch self {
        case .cpu, .gpu: Format.percent(value / 100, digits: 1)
        case .memory: Format.bytes(UInt64(value))
        case .network, .disk: Format.rate(value)
        case .energy: Format.watts(value)
        }
    }

    /// Anything less is shown as zero, so the app isn't worth listing.
    var minimumAppValue: Double {
        switch self {
        case .cpu, .gpu, .energy: 0.05
        case .memory: 1
        case .network, .disk: 1_000
        }
    }

    /// An app's figure in the two parts the graph shows.
    func appParts(_ app: AppUsage) -> (primary: Double, secondary: Double) {
        switch self {
        case .network: (app.netInRate, app.netOutRate)
        case .disk: (app.diskReadRate, app.diskWriteRate)
        case .cpu, .memory, .gpu, .energy: (app.value(for: appMetric), 0)
        }
    }

    // MARK: - Graph

    /// The value a bar of full height stands for, at least.
    func minimumScale(_ scale: GraphScale) -> Double {
        switch self {
        case .cpu, .gpu: scale == .full ? 1 : 0.1
        case .memory: 1
        case .network, .disk: 10_000
        case .energy: 5
        }
    }

    func graphValue(_ value: Double) -> String {
        switch self {
        case .cpu, .memory, .gpu: Format.percent(value)
        case .network, .disk: Format.rate(value)
        case .energy: Format.watts(value)
        }
    }

    func graph(from recent: RecentHistory, range: GraphRange, scale: GraphScale, endingAt date: Date) -> GraphData {
        func averages(_ figure: RecentFigure) -> [Double?] {
            recent.averages(of: figure, count: GraphRange.barCount, width: range.barWidth, endingAt: date)
        }
        let primary: [Double?]
        var secondary: [Double?]?
        switch self {
        case .cpu: (primary, secondary) = (averages(.cpuUser), averages(.cpuSystem))
        case .memory: primary = averages(.memory)
        case .network: (primary, secondary) = (averages(.netIn), averages(.netOut))
        case .disk: (primary, secondary) = (averages(.diskRead), averages(.diskWrite))
        case .gpu: primary = averages(.gpu)
        case .energy: primary = averages(.power)
        }
        return GraphData(primary: primary, secondary: secondary, minimumScale: minimumScale(scale))
    }

    /// The same for one app, in the units of the app list.
    func graph(ofApp id: AppUsage.ID, from recent: RecentHistory, range: GraphRange, scale: GraphScale, in snapshot: SystemSnapshot) -> GraphData {
        func history(_ value: (AppUsage) -> Double) -> [Double?] {
            recent.apps.history(of: id, count: GraphRange.barCount, width: range.barWidth, endingAt: snapshot.date, value: value)
        }
        let minimumScale: Double = switch self {
        // Of one core each, so all of the Mac is more than 100%.
        case .cpu: scale == .full ? 100 * Double(max(1, snapshot.cpu.logicalCores)) : 10
        case .gpu: scale == .full ? 100 : 10
        case .memory: scale == .full ? Double(max(1, snapshot.memory.total)) : 100 * 1_048_576
        case .network, .disk: 10_000
        case .energy: 0.5
        }
        // A graph with two sides keeps them, though an app's CPU time isn't told apart.
        let secondary: [Double?]? = switch self {
        case .network, .disk: history { appParts($0).secondary }
        case .cpu: Array(repeating: nil, count: GraphRange.barCount)
        case .memory, .gpu, .energy: nil
        }
        return GraphData(primary: history { appParts($0).primary }, secondary: secondary, minimumScale: minimumScale)
    }

    /// What the two halves of the graph mean; nil when there is only one.
    var graphLegend: (primary: LocalizedStringResource, secondary: LocalizedStringResource)? {
        switch self {
        case .cpu: ("User", "System")
        case .network: ("In", "Out")
        case .disk: ("Read", "Write")
        case .memory, .gpu, .energy: nil
        }
    }
}

struct GraphData: Equatable {
    /// Oldest first; nil where nothing was measured.
    var primary: [Double?]
    /// Drawn downward from the middle.
    var secondary: [Double?]?
    /// The value a bar of full height stands for.
    var scale: Double

    init(primary: [Double?], secondary: [Double?]?, minimumScale: Double) {
        self.primary = primary
        self.secondary = secondary
        scale = max(minimumScale, primary.compactMap { $0 }.max() ?? 0, secondary?.compactMap { $0 }.max() ?? 0)
    }

    func primaryPeak(in bars: ClosedRange<Int>?) -> Double? { Self.values(primary, in: bars).max() }
    func secondaryPeak(in bars: ClosedRange<Int>?) -> Double? { secondary.flatMap { Self.values($0, in: bars).max() } }

    /// Both sides together, averaged over the bars.
    func average(in bars: ClosedRange<Int>) -> Double? {
        let first = Self.values(primary, in: bars), second = secondary.map { Self.values($0, in: bars) } ?? []
        guard !first.isEmpty else { return nil }
        return first.reduce(0, +) / Double(first.count) + (second.isEmpty ? 0 : second.reduce(0, +) / Double(second.count))
    }

    /// What rates add up to over the bars, the last of which may still be going on.
    func total(in bars: ClosedRange<Int>, range: GraphRange, endingAt date: Date) -> Double {
        bars.reduce(0) { sum, bar in
            let interval = range.interval(of: bar...bar, endingAt: date)
            let seconds = min(interval.upperBound, date).timeIntervalSince(interval.lowerBound)
            return sum + ((primary[bar] ?? 0) + (secondary?[bar] ?? 0)) * seconds
        }
    }

    private static func values(_ values: [Double?], in bars: ClosedRange<Int>?) -> [Double] {
        (bars.map { Array(values[$0.clamped(to: values.startIndex...max(values.startIndex, values.endIndex - 1))]) } ?? values).compactMap { $0 }
    }
}
