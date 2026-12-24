//
//  AppletTile.swift
//  Specula
//
//  The small tiles at the bottom of the applet.
//

import SpeculaCore
import SwiftUI

enum AppletTile: String, CaseIterable, Identifiable {
    case network, memory, temperature, storage, battery, load

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .network: "Network Speed"
        case .memory: "Memory Used"
        case .temperature: "Temperature"
        case .storage: "Free Space"
        case .battery: "Battery"
        case .load: "System Load"
        }
    }

    /// The tab that says more.
    var metric: AppletMetric {
        switch self {
        case .network: .network
        case .memory: .memory
        case .temperature, .load: .cpu
        case .storage: .disk
        case .battery: .energy
        }
    }

    var symbol: String {
        switch self {
        case .network: "gauge.with.needle"
        case .memory: "memorychip"
        case .temperature: "thermometer.medium"
        case .storage: "internaldrive"
        case .battery: "battery.75percent"
        case .load: "chart.bar.fill"
        }
    }

    func content(in snapshot: SystemSnapshot, temperatureUnit: TemperatureUnit) -> TileContent {
        func when(_ reader: Reader, _ content: () -> TileContent) -> TileContent {
            snapshot.status(of: reader) == .working ? content() : TileContent(value: "–")
        }
        return switch self {
        case .network: when(.network) {
            TileContent(value: Format.rate(snapshot.network.outRate), valueSymbol: "arrow.up",
                        second: Format.rate(snapshot.network.inRate), secondSymbol: "arrow.down")
        }
        case .memory: when(.memory) {
            TileContent(caption: String(localized: snapshot.memory.pressure.caption), value: Format.bytes(snapshot.memory.used))
        }
        case .temperature: when(.sensors) {
            TileContent(caption: fanCaption(snapshot.sensors.fans),
                        value: snapshot.sensors.cpuTemperature.map { Format.temperature($0, in: temperatureUnit) } ?? "–")
        }
        case .storage: when(.volumes) {
            TileContent(caption: snapshot.disk.rootVolume?.name ?? "", value: snapshot.disk.rootVolume.map { Format.storage($0.free) } ?? "–")
        }
        case .battery: when(.battery) {
            guard snapshot.battery.isPresent else { return TileContent(value: "–") }
            return TileContent(value: snapshot.battery.hasPowerReading ? Format.watts(snapshot.battery.systemPower) : "–", valueSymbol: "arrow.up",
                               second: Format.watts(snapshot.battery.chargePower), secondSymbol: "arrow.down",
                               symbol: batterySymbol(snapshot.battery.charge), symbolCaption: Format.percent(snapshot.battery.charge))
        }
        case .load: when(.cpu) {
            TileContent(caption: String(localized: "1 min average"),
                        value: (snapshot.cpu.loadAverage.first ?? 0).formatted(.number.precision(.fractionLength(2))))
        }
        }
    }
}

/// The drawing nearest to the charge. There is one for every quarter.
private func batterySymbol(_ charge: Double) -> String {
    "battery.\(Int((min(1, max(0, charge)) * 4).rounded()) * 25)percent"
}

private func fanCaption(_ fans: [FanReading]) -> String {
    guard let fastest = fans.map(\.rpm).max() else { return String(localized: "CPU") }
    return fastest < 1 ? String(localized: "Fans off") : String(localized: "\(Int(fastest)) RPM")
}

/// Two lines: a caption over a value, or two values with a symbol each.
struct TileContent: Equatable {
    var caption: String?
    var value: String
    var valueSymbol: String?
    var second: String?
    var secondSymbol: String?
    /// Takes the place of the tile's own symbol.
    var symbol: String?
    /// Goes under the symbol.
    var symbolCaption: String?
}

private extension MemoryPressure {
    var caption: LocalizedStringResource {
        switch self {
        case .normal: "Pressure normal"
        case .warning: "Pressure high"
        case .critical: "Pressure critical"
        }
    }
}
