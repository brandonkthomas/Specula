//
//  MenuBarModule.swift
//  Specula
//
//  What the menu bar item can be made up of, and the ways to draw each part.
//

import SpeculaCore
import SwiftUI

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case iconAndValue, stacked, value, bar, graph

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .iconAndValue: "Icon and value"
        case .stacked: "Name above value"
        case .value: "Value only"
        case .bar: "Bar"
        case .graph: "Graph"
        }
    }
}

enum MenuBarModule: String, CaseIterable, Identifiable {
    case cpu, memory, network, disk, gpu, energy, temperature

    var id: Self { self }

    /// The metric of the same name in the applet, which has none for the temperature.
    var metric: AppletMetric? { AppletMetric(rawValue: rawValue) }

    var title: LocalizedStringResource { metric?.title ?? "Temperature" }
    var symbol: String { metric?.symbol ?? "thermometer.medium" }

    /// Three letters, to be set above each other.
    var shortTitle: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "RAM"
        case .network: "NET"
        case .disk: "SSD"
        case .gpu: "GPU"
        case .energy: "PWR"
        case .temperature: "TMP"
        }
    }

    /// A bar needs something to be full of.
    var styles: [MenuBarStyle] {
        switch self {
        case .cpu, .memory, .gpu: MenuBarStyle.allCases
        case .network, .disk, .energy, .temperature: MenuBarStyle.allCases.filter { $0 != .bar }
        }
    }

    /// The room kept for the value, to keep the menu bar from shifting around. Rare wider ones take more.
    var usualValue: String {
        switch self {
        case .cpu, .memory, .gpu: "88%"
        case .network, .disk: "888 KB/s"
        case .energy: "88.8 W"
        case .temperature: "88°"
        }
    }

    func value(in snapshot: SystemSnapshot, temperatureUnit: TemperatureUnit) -> String? {
        if let metric { return metric.value(in: snapshot) }
        return snapshot.sensors.cpuTemperature.map { Format.degrees($0, in: temperatureUnit) }
    }

    /// The parts of a bar from the bottom up, as fractions of its height.
    func levels(in snapshot: SystemSnapshot) -> [Double] {
        switch self {
        case .cpu: return [snapshot.cpu.user, snapshot.cpu.system]
        case .memory:
            let memory = snapshot.memory
            guard memory.total > 0 else { return [] }
            return [memory.app, memory.wired, memory.compressed].map { Double($0) / Double(memory.total) }
        case .gpu: return [snapshot.gpu.utilization]
        case .network, .disk, .energy, .temperature: return []
        }
    }

    /// The last minutes as fractions of full height, oldest first.
    func graph(from recent: RecentHistory, scale: GraphScale, endingAt date: Date) -> [Double] {
        let count = MenuBarItem.graphCount
        if let metric {
            let data = metric.graph(from: recent, range: .fiveMinutes, scale: scale, endingAt: date)
            let secondary = data.secondary ?? Array(repeating: nil, count: data.primary.count)
            // Both sides in one bar here, so the scale is that of the sums.
            let sums = zip(data.primary, secondary).suffix(count).map { ($0 ?? 0) + ($1 ?? 0) }
            let top = max(metric.minimumScale(scale), sums.max() ?? 0)
            return sums.map { $0 / top }
        }
        // From cool to as hot as these chips get.
        return recent.averages(of: .temperature, count: count, width: GraphRange.fiveMinutes.barWidth, endingAt: date).map { value in
            value.map { min(1, max(0, ($0 - 20) / 90)) } ?? 0
        }
    }
}

/// One part of the menu bar item, ready to draw. Equal items look the same, so they are only drawn once.
struct MenuBarItem: Identifiable, Equatable {
    static let graphCount = 14

    var module: MenuBarModule
    var style: MenuBarStyle
    var value: String
    var levels: [Double] = []
    var graph: [Double] = []

    var id: MenuBarModule { module }

    static func items(for preferences: Preferences, snapshot: SystemSnapshot, recent: RecentHistory) -> [MenuBarItem] {
        preferences.menuBarModules.visible.map { module in
            let style = preferences[styleOf: module]
            // Rounded to what can be told apart at this size.
            func rounded(_ values: [Double]) -> [Double] { values.map { ($0 * 32).rounded() / 32 } }
            return MenuBarItem(
                module: module, style: style,
                value: module.value(in: snapshot, temperatureUnit: preferences.temperatureUnit) ?? "–",
                levels: style == .bar ? rounded(module.levels(in: snapshot)) : [],
                graph: style == .graph ? rounded(module.graph(from: recent, scale: preferences.graphScale, endingAt: snapshot.date)) : [])
        }
    }
}
