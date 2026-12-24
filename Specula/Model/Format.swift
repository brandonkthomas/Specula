//
//  Format.swift
//  Specula
//

import Foundation

enum Format {
    static func percent(_ fraction: Double, digits: Int = 0) -> String {
        fraction.formatted(.percent.precision(.fractionLength(digits)))
    }

    /// Memory, in units of 1024 as Activity Monitor counts it.
    static func bytes(_ bytes: UInt64) -> String { size(Double(bytes), unit: 1_024) }

    /// Storage, in units of 1000 as Finder counts it.
    static func storage(_ bytes: UInt64) -> String { size(Double(bytes), unit: 1_000) }

    static func rate(_ bytesPerSecond: Double) -> String {
        // Below a kilobyte the figure only flickers.
        "\(size(bytesPerSecond < 1_000 ? 0 : bytesPerSecond, unit: 1_000))/s"
    }

    /// Three digits at most, to fit narrow places: "29.6 GB", "460 GB".
    private static func size(_ bytes: Double, unit: Double) -> String {
        let names = ["KB", "MB", "GB", "TB"]
        var value = bytes / unit
        var index = 0
        while value >= 999.5, index < names.count - 1 {
            value /= unit
            index += 1
        }
        // Fractions of a kilobyte would only flicker.
        let number = index == 0 ? value.formatted(.number.precision(.fractionLength(0)))
            : value.formatted(.number.precision(.significantDigits(1...3)))
        return "\(number) \(names[index])"
    }

    static func watts(_ watts: Double) -> String {
        "\(watts.formatted(.number.precision(.fractionLength(1)))) W"
    }

    /// "now", "53m ago", "3h ago", "2d ago"
    static func age(_ seconds: TimeInterval) -> LocalizedStringResource {
        switch seconds {
        case ..<60: "now"
        case ..<3_600: "\(Int(seconds / 60))m ago"
        case ..<86_400: "\(Int(seconds / 3_600))h ago"
        default: "\(Int(seconds / 86_400))d ago"
        }
    }

    /// Without the unit, for the menu bar.
    static func degrees(_ celsius: Double, in unit: TemperatureUnit) -> String {
        "\(Int(Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: unit.unit).value.rounded()))°"
    }

    static func temperature(_ celsius: Double, in unit: TemperatureUnit) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: unit.unit)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}
