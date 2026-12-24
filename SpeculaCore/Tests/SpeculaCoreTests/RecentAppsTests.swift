import Foundation
import Testing
@testable import SpeculaCore

struct RecentAppsTests {
    /// A multiple of a minute, so that stretches of any width start here.
    private let start = Date(timeIntervalSinceReferenceDate: 120_000)

    private func snapshot(_ second: TimeInterval, _ apps: [(id: String, processes: [ProcessSample])]) -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.date = start.addingTimeInterval(second)
        snapshot.readers[.processes] = .working
        snapshot.apps = apps.map {
            AppGroup(id: $0.id, name: $0.id, bundlePath: nil, bundleIdentifier: nil, isSystem: $0.id == AppGrouper.systemGroupID, processes: $0.processes)
        }
        return snapshot
    }

    private func process(_ name: String, cpu: Double, memory: UInt64 = 0) -> ProcessSample {
        ProcessSample(pid: 1, name: name, cpuPercent: cpu, memory: memory)
    }

    private func at(_ second: TimeInterval) -> Date { start.addingTimeInterval(second) }

    private func recorded(_ snapshots: [SystemSnapshot]) -> RecentApps {
        var history = RecentHistory()
        snapshots.forEach { history.append($0) }
        return history.apps
    }

    @Test func averagesOverTheChosenTimeOnly() {
        // Samples stand for the five seconds before them.
        let recent = recorded(stride(from: 5.0, through: 30, by: 5).map { snapshot($0, [("a", [process("a", cpu: $0 <= 10 ? 100 : 10)])]) })
        #expect(recent.usages(from: at(0), to: at(10)).first?.cpuPercent == 100)
        #expect(recent.usages(from: at(0), to: at(30)).first?.cpuPercent == 40)
        #expect(recent.usages(from: at(8), to: at(12)).first?.cpuPercent == 55)
        #expect(recent.usages(from: at(50), to: at(80)).isEmpty)
    }

    @Test func anAppThatRanForAWhileCountsAsIdleTheRestButKeepsItsMemory() throws {
        let recent = recorded([snapshot(5, [("a", [process("a", cpu: 80, memory: 100 << 20)])]), snapshot(10, [])])
        let usage = try #require(recent.usages(from: at(0), to: at(10)).first)
        #expect(usage.cpuPercent == 40)
        #expect(usage.memory == 104_857_600)
    }

    @Test func splitsMacOSIntoItsProcesses() {
        let macOS = [process("mds", cpu: 5), process("mds", cpu: 7), process("idled", cpu: 0), process("cloudd", cpu: 1)]
        let now = snapshot(5, [("a", [process("a", cpu: 1)]), (AppGrouper.systemGroupID, macOS)])
        let recent = recorded([now])
        #expect(Set(recent.usages(from: at(0), to: at(5)).map(\.id)) == ["a", AppGrouper.systemGroupID])
        let split = recent.usages(from: at(0), to: at(5), splittingMacOS: true)
        #expect(Set(split.map(\.id)) == ["a", "macos:mds", "macos:cloudd"])
        #expect(split.first { $0.name == "mds" }?.cpuPercent == 12)
        #expect(now.usages(splittingMacOS: true).count == 4)
        #expect(now.usages().count == 2)
    }

    @Test func findsTheProcessesBehindARow() {
        let now = snapshot(0, [("a", [process("x", cpu: 1)]), (AppGrouper.systemGroupID, [process("mds", cpu: 5), process("mds", cpu: 7), process("cloudd", cpu: 1)])])
        #expect(now.group(of: "a")?.processes.count == 1)
        #expect(now.group(of: "macos:mds")?.processes.count == 2)
        #expect(now.group(of: "macos:gone") == nil)
    }

    @Test func givesTheHistoryOfOneApp() {
        let recent = recorded([snapshot(5, [("a", [process("a", cpu: 30)])]), snapshot(25, [])])
        #expect(recent.history(of: "a", count: 4, width: 10, endingAt: at(29)) { $0.cpuPercent } == [nil, 30, nil, 0])
    }

    @Test func keepsAnHourInFewSteps() throws {
        let recent = recorded(stride(from: 2.0, through: 5_400, by: 2).map { snapshot($0, [("a", [process("a", cpu: $0 <= 3_600 ? 10 : 30)])]) })
        #expect(recent.timeline.spans.count < 160)
        let hour = recent.history(of: "a", count: 30, width: 120, endingAt: at(5_399)) { $0.cpuPercent }
        #expect(hour.allSatisfy { $0 != nil })
        #expect(abs(try #require(hour[5]) - 10) < 0.001)
        #expect(abs(try #require(hour[20]) - 30) < 0.001)
        #expect(recent.usages(from: at(0), to: at(1_500)).isEmpty)
    }
}
