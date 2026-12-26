//
//  SampleData.swift
//  Specula
//
//  Fixed figures for previews.
//

#if DEBUG
import Foundation
import SpeculaCore

extension AppModel {
    static func sample(preferences: Preferences) -> AppModel {
        var recent = RecentHistory()
        var snapshot = SystemSnapshot()
        for reader in Reader.allCases { snapshot.readers[reader] = .working }
        snapshot.cpu.logicalCores = 18
        snapshot.memory.total = 48 << 30
        snapshot.memory.wired = 6 << 30
        snapshot.gpu.name = "Apple M5 Pro"
        snapshot.network.interfaceKind = "Wi-Fi"
        snapshot.sensors.cpuTemperature = 46
        snapshot.sensors.gpuTemperature = 41
        snapshot.memory.swapUsed = 1_288_490_189
        snapshot.disk.volumes = [VolumeInfo(name: "Macintosh HD", path: "/", total: 994_662_584_320, free: 460_000_000_000, isInternal: true, isRoot: true)]
        snapshot.battery.isPresent = true
        snapshot.battery.charge = 0.54
        snapshot.battery.chargePower = 42.5

        let now = Date()
        for second in stride(from: -3_600.0, through: 0, by: 5) {
            let wave = (sin(second / 23) + 1) / 2, burst = Int(second) % 65 == 0 ? 1.0 : 0
            snapshot.date = now.addingTimeInterval(second)
            snapshot.cpu.user = 0.05 + 0.2 * wave + 0.3 * burst
            snapshot.cpu.system = 0.03 + 0.06 * wave
            snapshot.memory.app = UInt64((18 + 6 * wave) * 1_073_741_824)
            snapshot.network.inRate = 40_000 + 3_000_000 * burst + 200_000 * wave
            snapshot.network.outRate = 15_000 + 600_000 * wave * burst
            snapshot.disk.readRate = 5_000_000 * wave
            snapshot.disk.writeRate = 9_000_000 * burst
            snapshot.gpu.utilization = 0.1 + 0.3 * wave
            snapshot.battery.systemPower = 8 + 10 * wave
            snapshot.apps = apps(busy: 0.4 + 0.6 * wave)
            recent.append(snapshot)
        }

        snapshot.apps = apps(busy: 1)
        return AppModel(preferences: preferences, snapshot: snapshot, recent: recent)
    }

    private static func apps(busy: Double) -> [AppGroup] {
        func app(_ name: String, _ path: String?, cpu: Double, memory: UInt64, net: Double) -> AppGroup {
            AppGroup(id: name, name: name, bundlePath: path, bundleIdentifier: nil, isSystem: path == nil && name == "macOS", processes: [
                ProcessSample(pid: 1, name: name, cpuPercent: cpu * busy, memory: memory << 20, diskReadRate: net * 2 * busy, diskWriteRate: net * busy,
                              netInRate: net * busy, netOutRate: net / 3 * busy, gpuPercent: cpu / 4 * busy, power: cpu / 20 * busy, detail: .full),
            ])
        }
        return [
            app("Safari", "/Applications/Safari.app", cpu: 42, memory: 2_936, net: 3_200_000),
            app("macOS", nil, cpu: 28.9, memory: 7_377, net: 606_000),
            app("Finder", "/System/Library/CoreServices/Finder.app", cpu: 12.7, memory: 512, net: 0),
            app("Mail", "/System/Applications/Mail.app", cpu: 4.1, memory: 640, net: 29_000),
            app("Music", "/System/Applications/Music.app", cpu: 2.2, memory: 410, net: 19_000),
            app("node", nil, cpu: 1.4, memory: 210, net: 1_200),
            app("Terminal", "/System/Applications/Utilities/Terminal.app", cpu: 0.9, memory: 180, net: 0),
            app("Notes", "/System/Applications/Notes.app", cpu: 0.4, memory: 260, net: 1_500),
        ]
    }
}
#endif
