//
//  specula-probe
//
//  Runs the monitor the way the app does and prints what it sees and what it costs.
//    (from SpeculaCore/) swift run -c release specula-probe [samples] [interval]
//

import Foundation
import SpeculaCore

let arguments = CommandLine.arguments.dropFirst().compactMap(Double.init)
let count = max(1, Int(arguments.first ?? 4))
let interval = arguments.dropFirst().first ?? 5

func cpuSeconds(_ who: Int32) -> Double {
    var usage = rusage()
    getrusage(who, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

let monitor = Monitor(interactiveInterval: interval, backgroundInterval: interval)
var seen = 0
var cpuAtStart = 0.0, helpersAtStart = 0.0

monitor.observe { snapshot in
    MainActor.assumeIsolated {
        seen += 1
        // The first sample only sets baselines.
        if seen == 1 {
            print(Monitor.productName, snapshot.cpu.modelName, snapshot.cpu.clusters.map { "\($0.logicalCores) \($0.name)" })
            cpuAtStart = cpuSeconds(RUSAGE_SELF)
            helpersAtStart = cpuSeconds(RUSAGE_CHILDREN)
            return
        }
        let total = snapshot.cpu.total * Double(snapshot.cpu.logicalCores) * 100
        let attributed = snapshot.apps.reduce(0) { $0 + $1.cpuPercent }
        let processes = snapshot.apps.flatMap(\.processes)
        let details = Dictionary(grouping: processes, by: \.detail).mapValues(\.count)
        print(String(format: "\ncpu %.0f%% of a core, attributed %.0f%% (%.0f%%)  processes %d: full %d, basic %d, none %d",
                     total, attributed, attributed / max(total, 1) * 100, processes.count,
                     details[.full] ?? 0, details[.basic] ?? 0, details[.none] ?? 0))
        for reader in Reader.allCases where snapshot.status(of: reader) != .working {
            print("  \(reader.rawValue): \(snapshot.status(of: reader))")
        }
        for app in snapshot.topApps(by: .cpu, limit: 6) {
            let finished = app.processes.reduce(0) { $0 + $1.exitedChildrenCPUPercent }
            print("  " + app.name.padding(toLength: 28, withPad: " ", startingAt: 0)
                + String(format: "%6.1f%% (finished children %.1f%%) %6.0f MB", app.cpuPercent, finished, Double(app.memory) / 1_048_576))
        }
        if seen == count + 1 {
            let own = (cpuSeconds(RUSAGE_SELF) - cpuAtStart) / Double(count) * 1000
            let helpers = (cpuSeconds(RUSAGE_CHILDREN) - helpersAtStart) / Double(count) * 1000
            print(String(format: "\ncost per sample: %.1f ms own CPU, %.1f ms in ps and system_profiler (nettop not included)", own, helpers))
            monitor.stop()
            exit(0)
        }
    }
}
monitor.start()
RunLoop.main.run()
