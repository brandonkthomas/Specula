import Foundation
import Testing
@testable import SpeculaCore

struct RecentAppsTests {
    private let start = Date(timeIntervalSinceReferenceDate: 100_000)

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

    @Test func averagesOverTheChosenSpansOnly() throws {
        var recent = RecentApps()
        for second in stride(from: 0.0, to: 30, by: 5) {
            recent.append(snapshot(second, [("a", [process("a", cpu: second < 10 ? 100 : 10)])]))
        }
        let first = RecentApps.span(at: start)
        #expect(recent.usages(inSpans: first...first).first?.cpuPercent == 100)
        #expect(recent.usages(inSpans: first...first + 2).first?.cpuPercent == 40)
        #expect(recent.usages(inSpans: first + 5...first + 8).isEmpty)
    }

    @Test func anAppThatRanForAWhileCountsAsIdleTheRestButKeepsItsMemory() throws {
        var recent = RecentApps()
        recent.append(snapshot(0, [("a", [process("a", cpu: 80, memory: 1_000)])]))
        recent.append(snapshot(5, []))
        let span = RecentApps.span(at: start)
        let usage = try #require(recent.usages(inSpans: span...span).first)
        #expect(usage.cpuPercent == 40)
        #expect(usage.memory == 1_000)
    }

    @Test func splitsMacOSIntoItsProcesses() {
        let macOS = [process("mds", cpu: 5), process("mds", cpu: 7), process("idled", cpu: 0), process("cloudd", cpu: 1)]
        let now = snapshot(0, [("a", [process("a", cpu: 1)]), (AppGrouper.systemGroupID, macOS)])
        var recent = RecentApps()
        recent.append(now)
        let span = RecentApps.span(at: start)
        #expect(Set(recent.usages(inSpans: span...span).map(\.id)) == ["a", AppGrouper.systemGroupID])
        let split = recent.usages(inSpans: span...span, splittingMacOS: true)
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
        var recent = RecentApps()
        recent.append(snapshot(0, [("a", [process("a", cpu: 30)])]))
        recent.append(snapshot(20, []))
        let history = recent.history(of: "a", count: 4, endingAt: start.addingTimeInterval(20)) { $0.cpuPercent }
        #expect(history == [nil, 30, nil, 0])
    }

    @Test func forgetsWhatIsOld() {
        var recent = RecentApps()
        for second in stride(from: 0.0, to: 2_000, by: 10) { recent.append(snapshot(second, [("a", [process("a", cpu: 1)])])) }
        let span = RecentApps.span(at: start)
        #expect(recent.usages(inSpans: span...span + 100).isEmpty)
        #expect(!recent.usages(inSpans: span + 199...span + 199).isEmpty)
    }
}
