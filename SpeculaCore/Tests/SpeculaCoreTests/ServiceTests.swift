import Foundation
import Testing
@testable import SpeculaCore

private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
}

private func snapshot(at time: TimeInterval, cpu: Double = 0, memory: UInt64 = 0, netIn: Double = 0, id: String = "exec:tool") -> SystemSnapshot {
    var snapshot = SystemSnapshot()
    snapshot.date = Date(timeIntervalSince1970: time)
    snapshot.network.inRate = netIn
    snapshot.apps = [AppGroup(id: id, name: "Tool", bundlePath: nil, bundleIdentifier: nil, isSystem: false, processes: [
        ProcessSample(pid: 99_999, name: "tool", cpuPercent: cpu, memory: memory, netInRate: netIn, detail: .full),
    ])]
    return snapshot
}

struct HistoryStoreTests {
    @Test func keepsTotalsAcrossALaunch() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        let start = (Date().timeIntervalSince1970 / 60).rounded(.down) * 60 - 600

        var store: HistoryStore? = HistoryStore(url: url)
        for second in stride(from: 0.0, to: 300, by: 5) { store?.record(snapshot(at: start + second, cpu: 50, netIn: 1_000)) }
        store?.flush()
        store = nil

        let reopened = HistoryStore(url: url)
        let received = reopened.networkBytes(since: Date(timeIntervalSince1970: start)).received
        #expect(abs(Double(received) - 297_000) < 1_000)  // The very first sample stands for 2 s.
        let top = reopened.topApps(by: .cpu, range: .hours12, limit: 5)
        #expect(top.first?.appID == "exec:tool")
        #expect(abs((top.first?.value ?? 0) - 50) < 0.5)
    }

    @Test func leavesSleepOut() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(url: directory.appendingPathComponent("history.sqlite"))
        let start = (Date().timeIntervalSince1970 / 60).rounded(.down) * 60 - 7_200
        store.record(snapshot(at: start, netIn: 1_000))
        store.record(snapshot(at: start + 3_600, netIn: 1_000))
        store.flush()
        #expect(store.networkBytes(since: Date(timeIntervalSince1970: start)).received <= 17_000)
    }

    @Test func leavesAGapWhileAReaderIsBroken() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(url: directory.appendingPathComponent("history.sqlite"))
        let start = (Date().timeIntervalSince1970 / 60).rounded(.down) * 60 - 600
        for second in stride(from: 0.0, to: 120, by: 5) {
            var sample = snapshot(at: start + second)
            sample.cpu.user = second < 60 ? 0.5 : 0
            sample.readers[.cpu] = second < 60 ? .working : .failed("test")
            store.record(sample)
        }
        store.flush()
        #expect(store.average(.cpu, since: Date(timeIntervalSince1970: start)) == 0.5)
    }

    @Test func recreatesADamagedFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: 8_192).write(to: url)
        let store = HistoryStore(url: url)
        let start = (Date().timeIntervalSince1970 / 60).rounded(.down) * 60 - 120
        store.record(snapshot(at: start, netIn: 1_000))
        store.flush()
        #expect(store.networkBytes(since: Date(timeIntervalSince1970: start)).received > 0)
    }
}

struct AlertEngineTests {
    private final class Box: @unchecked Sendable { var alerts: [AppAlert] = [] }

    private func run(_ settings: AlertSettings = AlertSettings(), minutes: Int, _ sample: (TimeInterval) -> SystemSnapshot) -> [AppAlert] {
        let box = Box()
        let engine = AlertEngine(settings: settings) { box.alerts.append($0) }
        for second in stride(from: 0, to: minutes * 60, by: 5) { engine.evaluate(sample(1_000_000 + TimeInterval(second))) }
        return box.alerts
    }

    @Test func reportsSustainedCPUOnce() {
        let alerts = run(minutes: 30) { snapshot(at: $0, cpu: 95) }
        #expect(alerts.count == 1)
        #expect(alerts.first?.metric == .cpu)
    }

    @Test func ignoresAShortBurst() {
        #expect(run(minutes: 30) { snapshot(at: $0, cpu: $0 < 1_000_060 ? 400 : 1) }.isEmpty)
    }

    @Test func reportsAMemoryLeakButNotALargeSteadyApp() {
        #expect(run(minutes: 60) { snapshot(at: $0, memory: 8 << 30) }.isEmpty)
        let alerts = run(minutes: 60) { snapshot(at: $0, memory: UInt64(1 << 30) + UInt64(($0 - 1_000_000) * 1_000_000)) }
        #expect(alerts.first?.metric == .memory)
    }

    @Test func staysQuietWhenTurnedOff() {
        var settings = AlertSettings()
        settings.enabled = false
        #expect(run(settings, minutes: 30) { snapshot(at: $0, cpu: 95) }.isEmpty)
    }
}

struct SessionLogTests {
    private func log(_ directory: URL, boot: String = "A", running: Bool = false) -> SessionLog {
        SessionLog(directory: directory, bootSession: boot, isRunning: { _ in running })
    }

    @Test func tellsEndingsApart() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = log(directory)
        #expect(first.begin(version: "1") == nil)
        first.end("quit")
        first.end("ignored")

        #expect(log(directory).begin(version: "1") == .orderly("quit"))
        guard case .unexpected = log(directory).begin(version: "1") else { Issue.record("expected an unexpected ending"); return }
        #expect(log(directory, boot: "B").begin(version: "1") == .macRestarted)

        let text = try String(contentsOf: first.logURL, encoding: .utf8)
        #expect(text.contains("ended: quit") && text.contains("ended unexpectedly") && text.contains("restart of the Mac"))
    }
}

@MainActor
struct MonitorTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    @Test func deliversToConsumersAndObserversUntilStopped() async throws {
        let consumed = Counter()
        let monitor = Monitor(interactiveInterval: 0.5, backgroundInterval: 0.5, consumers: [{ _ in consumed.add() }])
        var observed = 0
        monitor.observe { _ in observed += 1 }
        monitor.start()
        for _ in 0..<100 where observed < 3 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(observed >= 3)
        #expect(monitor.snapshot.processCount > 50)
        monitor.stop()
        let count = consumed.count
        try await Task.sleep(for: .seconds(1.2))
        #expect(consumed.count == count)
    }

    @Test func aHangingDiskStopsNothingElse() async throws {
        let gate = DispatchSemaphore(value: 0)
        var readers = Readers()
        readers.disk = Readers.Slot<DiskStats>("hanging", timeout: 0.5) { { _ in gate.wait(); return (DiskStats(), .working) } }
        let monitor = Monitor(interactiveInterval: 0.5, backgroundInterval: 0.5, consumers: [], readers: readers)
        var observed = 0
        monitor.observe { _ in observed += 1 }
        monitor.start()
        for _ in 0..<100 where observed < 4 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(observed >= 4)
        guard case .stalled = monitor.snapshot.status(of: .disk) else { Issue.record("the disk should be stalled"); return }
        #expect(monitor.snapshot.status(of: .cpu) == .working)
        #expect(monitor.snapshot.status(of: .processes) == .working)
        #expect(monitor.snapshot.status(of: .volumes) == .working)
        #expect(monitor.recent.diskRead.last == nil)
        #expect(monitor.recent.cpuUser.last != nil)

        let start = ProcessInfo.processInfo.systemUptime
        monitor.stop()
        #expect(ProcessInfo.processInfo.systemUptime - start < 1)
        gate.signal()
    }

    @Test func stopsPromptlyWhileEveryReaderHangs() async throws {
        let gate = DispatchSemaphore(value: 0)
        var readers = Readers()
        readers.cpu = Readers.Slot<CPUStats>("hanging1", timeout: 1) { { _ in gate.wait(); return (CPUStats(), .working) } }
        readers.memory = Readers.Slot<MemoryStats>("hanging2", timeout: 1) { { _ in gate.wait(); return (MemoryStats(), .working) } }
        readers.disk = Readers.Slot<DiskStats>("hanging3", timeout: 1) { { _ in gate.wait(); return (DiskStats(), .working) } }
        let consumed = Counter()
        let monitor = Monitor(interactiveInterval: 0.5, backgroundInterval: 0.5, consumers: [{ _ in consumed.add() }], readers: readers)
        monitor.start()
        try await Task.sleep(for: .milliseconds(300))
        let start = ProcessInfo.processInfo.systemUptime
        monitor.stop()
        #expect(ProcessInfo.processInfo.systemUptime - start < 1.5, "one timeout, not one per reader")
        #expect(consumed.count == 0, "an incomplete sample is not delivered")
        for _ in 0..<3 { gate.signal() }
    }

    @Test func everyReaderWorksOnThisMac() async throws {
        let monitor = Monitor(interactiveInterval: 0.5, backgroundInterval: 0.5)
        monitor.start()
        defer { monitor.stop() }
        let all = Set(Reader.allCases)
        func working() -> Set<Reader> { all.filter { monitor.snapshot.status(of: $0) == .working } }
        for _ in 0..<150 where working() != all { try await Task.sleep(for: .milliseconds(100)) }
        #expect(all.subtracting(working()).isEmpty, "\(monitor.snapshot.readers)")
        #expect(monitor.snapshot.unattributedCPUPercent != nil)
    }
}
