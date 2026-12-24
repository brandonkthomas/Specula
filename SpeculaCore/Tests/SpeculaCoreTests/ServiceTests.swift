import Foundation
import SQLite3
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
    private let now = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 60).rounded(.down) * 60 + 30)

    private func working(_ secondsAgo: TimeInterval, cpu: Double = 0, netIn: Double = 0) -> SystemSnapshot {
        var sample = snapshot(at: now.timeIntervalSince1970 - secondsAgo, cpu: cpu, memory: 100 << 20, netIn: netIn)
        for reader in Reader.allCases { sample.readers[reader] = .working }
        sample.cpu.user = cpu / 100
        return sample
    }

    private func averages(_ history: RecentHistory, _ figure: RecentFigure) -> [Double?] {
        history.averages(of: figure, count: 60, width: 60, endingAt: now)
    }

    @Test func restoresTheLastHourAfterARelaunch() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        var store: HistoryStore? = HistoryStore(url: url)
        for second in stride(from: 90.0 * 60, through: 0, by: -5) { store?.record(working(second, cpu: second > 600 ? 50 : 20, netIn: 3_000)) }
        store?.flush()
        store = nil

        let history = HistoryStore(url: url).load(now: now)
        let cpu = averages(history, .cpuUser)
        #expect(cpu.allSatisfy { $0 != nil })
        #expect(abs(try #require(cpu[10]) - 0.5) < 0.001)
        #expect(abs(try #require(cpu[58]) - 0.2) < 0.001)
        #expect(abs(try #require(averages(history, .netIn)[30]) - 3_000) < 1)
        // Nothing older than the hour is kept.
        #expect(history.averages(of: .cpuUser, count: 80, width: 60, endingAt: now).prefix(15).allSatisfy { $0 == nil })

        let usage = try #require(history.apps.usages(from: now.addingTimeInterval(-300), to: now).first)
        #expect(usage.id == "exec:tool" && usage.name == "Tool")
        #expect(abs(usage.cpuPercent - 20) < 0.001 && abs(usage.netInRate - 3_000) < 1 && abs(usage.memory - 104_857_600) < 1)
    }

    @Test func goesOnWhereTheRestoredHourEnds() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(url: directory.appendingPathComponent("history.sqlite"))
        for second in stride(from: 600.0, to: 120, by: -5) { store.record(working(second, cpu: 40)) }
        store.flush()
        var history = store.load(now: now.addingTimeInterval(-100))
        for second in stride(from: 100.0, through: 0, by: -5) { history.append(working(second, cpu: 80)) }
        let cpu = history.averages(of: .cpuUser, count: 10, width: 60, endingAt: now)
        #expect(abs(try #require(cpu[5]) - 0.4) < 0.001)
        #expect(abs(try #require(cpu[9]) - 0.8) < 0.001)
    }

    @Test func leavesSleepAndBrokenReadersEmpty() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HistoryStore(url: directory.appendingPathComponent("history.sqlite"))
        for second in stride(from: 1_800.0, to: 1_200, by: -5) { store.record(working(second, cpu: 40)) }
        for second in stride(from: 600.0, through: 0, by: -5) {
            var sample = working(second, cpu: 0)
            sample.readers[.cpu] = .failed("test")
            store.record(sample)
        }
        store.flush()
        let history = store.load(now: now)
        #expect(averages(history, .cpuUser)[35] != nil)
        #expect(averages(history, .cpuUser)[45] == nil, "asleep")
        #expect(averages(history, .cpuUser)[55] == nil, "broken")
        #expect(averages(history, .memory)[55] != nil)
    }

    @Test func replacesTheFormerFormat() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        sqlite3_exec(db, """
            CREATE TABLE system_minute (ts INTEGER PRIMARY KEY, seconds REAL, cpu REAL); INSERT INTO system_minute VALUES (1, 2, 3);
            CREATE TABLE app_hour (ts INTEGER, app INTEGER); CREATE TABLE apps (id INTEGER PRIMARY KEY); PRAGMA user_version = 1;
            """, nil, nil, nil)
        sqlite3_close(db)
        let store = HistoryStore(url: url)
        store.record(working(5, cpu: 30))
        store.record(working(0, cpu: 30))
        store.flush()
        #expect(averages(store.load(now: now), .cpuUser)[59] == 0.3)
    }

    @Test func recreatesADamagedFile() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.sqlite")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: 8_192).write(to: url)
        let store = HistoryStore(url: url)
        store.record(working(0, cpu: 30))
        store.flush()
        #expect(averages(store.load(now: now), .cpuUser)[59] == 0.3)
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
        #expect(monitor.recent.last(.diskRead) == nil)
        #expect(monitor.recent.last(.cpuUser) != nil)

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
