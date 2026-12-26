//
//  Preferences.swift
//  Specula
//

import Foundation
import Observation
import SpeculaCore

enum UpdateInterval: Int, CaseIterable, Identifiable {
    case one = 1, two = 2, five = 5

    var id: Self { self }
    var seconds: TimeInterval { TimeInterval(rawValue) }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius, fahrenheit

    var id: Self { self }
    var symbol: String { unit.symbol }
    var unit: UnitTemperature { self == .celsius ? .celsius : .fahrenheit }

    /// What the user's region, or their choice in System Settings, asks for.
    static var preferred: Self { UnitTemperature(forLocale: .current) == .fahrenheit ? .fahrenheit : .celsius }
}

/// An ordered set of choices, some of them switched off. Keeps the place of what is off.
struct Arrangement<Item: RawRepresentable & CaseIterable & Hashable>: Equatable where Item.RawValue == String {
    private(set) var order: [Item]
    private var hidden: Set<Item>

    var visible: [Item] { order.filter { !hidden.contains($0) } }

    init(visible: [Item]) {
        order = visible + Item.allCases.filter { !visible.contains($0) }
        hidden = Set(Item.allCases).subtracting(visible)
    }

    subscript(isVisible item: Item) -> Bool {
        get { !hidden.contains(item) }
        set { if newValue { hidden.remove(item) } else { hidden.insert(item) } }
    }

    mutating func move(from source: IndexSet, to destination: Int) {
        let moved = source.map { order[$0] }
        let target = destination - source.count { $0 < destination }
        order = order.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        order.insert(contentsOf: moved, at: target)
    }

    /// "cpu,-memory,network": in order, with a minus before what is off.
    var stored: String { order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",") }

    /// Items this version doesn't know are dropped; ones added since keep their default.
    init?(stored: String?, defaults: Self) {
        guard let stored else { return nil }
        self = defaults
        var known: [Item] = []
        for entry in stored.split(separator: ",") {
            let isHidden = entry.hasPrefix("-")
            guard let item = Item(rawValue: String(isHidden ? entry.dropFirst() : entry)), !known.contains(item) else { continue }
            known.append(item)
            self[isVisible: item] = !isHidden
        }
        order = known + defaults.order.filter { !known.contains($0) }
    }
}

@Observable
final class Preferences {
    var menuBarModules: Arrangement<MenuBarModule> { didSet { defaults.set(menuBarModules.stored, forKey: "menuBar.metrics") } }
    private var menuBarStyles: [String: String] { didSet { defaults.set(menuBarStyles, forKey: "menuBar.styles") } }
    var appletMetrics: Arrangement<AppletMetric> { didSet { defaults.set(appletMetrics.stored, forKey: "applet.metrics") } }
    var appletTiles: Arrangement<AppletTile> { didSet { defaults.set(appletTiles.stored, forKey: "applet.tiles") } }
    var appCount: Int { didSet { defaults.set(appCount, forKey: "applet.appCount") } }
    var showsSystem: Bool { didSet { defaults.set(showsSystem, forKey: "applet.showsSystem") } }
    var showsAlerts: Bool { didSet { defaults.set(showsAlerts, forKey: "applet.showsAlerts") } }
    var updateInterval: UpdateInterval { didSet { defaults.set(updateInterval.rawValue, forKey: "updateInterval") } }
    var temperatureUnit: TemperatureUnit { didSet { defaults.set(temperatureUnit.rawValue, forKey: "temperatureUnit") } }
    var graphRange: GraphRange { didSet { defaults.set(graphRange.rawValue, forKey: "applet.graphRange") } }
    var graphScale: GraphScale { didSet { defaults.set(graphScale.rawValue, forKey: "graphScale") } }
    /// The metric last looked at in the applet.
    var selectedMetric: AppletMetric { didSet { defaults.set(selectedMetric.rawValue, forKey: "applet.selected") } }

    static let appCounts = [3, 5, 10, 15, 20]

    /// How a module looks in the menu bar.
    subscript(styleOf module: MenuBarModule) -> MenuBarStyle {
        get {
            let style = menuBarStyles[module.rawValue].flatMap(MenuBarStyle.init) ?? .iconAndValue
            return module.styles.contains(style) ? style : .iconAndValue
        }
        set { menuBarStyles[module.rawValue] = newValue.rawValue }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func arrangement<Item>(_ key: String, _ fallback: Arrangement<Item>) -> Arrangement<Item> {
            Arrangement(stored: defaults.string(forKey: key), defaults: fallback) ?? fallback
        }
        menuBarModules = arrangement("menuBar.metrics", Arrangement(visible: [.cpu, .memory]))
        menuBarStyles = defaults.dictionary(forKey: "menuBar.styles") as? [String: String] ?? [:]
        appletMetrics = arrangement("applet.metrics", Arrangement(visible: AppletMetric.allCases))
        appletTiles = arrangement("applet.tiles", Arrangement(visible: [.network, .memory, .temperature, .storage]))
        let count = defaults.object(forKey: "applet.appCount") as? Int ?? 5
        appCount = Self.appCounts.min { abs($0 - count) < abs($1 - count) } ?? 5
        showsSystem = defaults.object(forKey: "applet.showsSystem") as? Bool ?? true
        showsAlerts = defaults.object(forKey: "applet.showsAlerts") as? Bool ?? true
        updateInterval = UpdateInterval(rawValue: defaults.integer(forKey: "updateInterval")) ?? .two
        temperatureUnit = defaults.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init) ?? .preferred
        graphRange = GraphRange(rawValue: defaults.integer(forKey: "applet.graphRange")) ?? .fiveMinutes
        graphScale = defaults.string(forKey: "graphScale").flatMap(GraphScale.init) ?? .highest
        selectedMetric = defaults.string(forKey: "applet.selected").flatMap(AppletMetric.init) ?? .cpu
    }
}
