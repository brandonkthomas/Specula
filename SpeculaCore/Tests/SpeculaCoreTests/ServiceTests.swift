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

    /// A whole minute, so that windows are easy to count.
    private static let start: TimeInterval = 1_000_020
    private static let megabyte = 1_048_576.0

    /// One process of an app. Times are minutes since the start of the test.
    private struct Tool {
        var pid: Int32 = 99_999
        var launched = -600.0
        var quits = Double.infinity
        var cpu: (Double) -> Double = { _ in 0 }
        var megabytes: (Double) -> Double = { _ in 200 }
        var writes: (Double) -> Double = { _ in 0 }
    }

    private func run(_ settings: AlertSettings = AlertSettings(), minutes: Double, asleep: Range<Double>? = nil, isSystem: Bool = false,
                     pressure: (Double) -> MemoryPressure = { _ in .normal }, _ tools: Tool...) -> [AppAlert] {
        let box = Box()
        let engine = AlertEngine(settings: settings) { box.alerts.append($0) }
        for second in stride(from: 0, to: minutes * 60, by: 5) {
            let minute = second / 60
            if asleep?.contains(minute) == true { continue }
            var snapshot = SystemSnapshot()
            snapshot.date = Date(timeIntervalSince1970: Self.start + second)
            snapshot.memory.pressure = pressure(minute)
            let processes = tools.filter { $0.launched <= minute && minute < $0.quits }.map { tool in
                ProcessSample(pid: tool.pid, name: "tool\(tool.pid)", startTime: Date(timeIntervalSince1970: Self.start + tool.launched * 60),
                              cpuPercent: tool.cpu(minute), memory: UInt64(tool.megabytes(minute) * Self.megabyte),
                              diskWriteRate: tool.writes(minute) * Self.megabyte, detail: .full)
            }
            if !processes.isEmpty {
                snapshot.apps = [AppGroup(id: "app", name: "App", bundlePath: nil, bundleIdentifier: nil, isSystem: isSystem, processes: processes)]
            }
            engine.evaluate(snapshot)
        }
        return box.alerts
    }

    private func minute(of alert: AppAlert?) -> Double? { alert.map { ($0.date.timeIntervalSince1970 - Self.start) / 60 } }

    // MARK: CPU, disk, network

    @Test func reportsABusyStretchOnceHoweverLongItLasts() {
        let alerts = run(minutes: 200, Tool(cpu: { _ in 95 }))
        #expect(alerts.map(\.metric) == [.cpu])
        #expect(alerts.first?.body == "High CPU: 95% for 10 min")
        #expect(minute(of: alerts.first).map { $0 <= 11 } == true)
    }

    @Test func aBurstIsNotAStretch() {
        // 3 minutes at 400% average 120% over 10.
        #expect(run(minutes: 60, Tool(cpu: { $0 < 3 ? 400 : 1 })).isEmpty)
        // Busy half of the time.
        #expect(run(minutes: 60, Tool(cpu: { Int($0) % 2 == 0 ? 400 : 1 })).isEmpty)
    }

    @Test func oneQuietMinuteDoesNotHideAStretch() {
        #expect(run(minutes: 12, Tool(cpu: { Int($0) == 5 ? 0 : 95 })).count == 1)
    }

    @Test func reportsTheNextStretchAfterAnHour() {
        // From 0 to 20, 40 to 60 (too soon) and 90 to 120.
        let alerts = run(minutes: 130, Tool(cpu: { (0..<20).contains($0) || (40..<60).contains($0) || (90..<120).contains($0) ? 95 : 1 }))
        #expect(alerts.count == 2)
        #expect(minute(of: alerts.last).map { (99...101).contains($0) } == true)
    }

    @Test func aStretchDoesNotReachAcrossSleep() {
        #expect(run(minutes: 80, asleep: 6..<72, Tool(cpu: { _ in 95 })).isEmpty)
    }

    @Test func reportsSustainedWritesButNotACopy() {
        #expect(run(minutes: 8, Tool(writes: { _ in 80 })).map(\.metric) == [.disk])
        #expect(run(minutes: 20, Tool(writes: { $0 < 2 ? 1_000 : 0 })).isEmpty)
    }

    @Test func leavesMacOSAloneExceptForLeaks() {
        #expect(run(minutes: 60, isSystem: true, Tool(cpu: { _ in 300 }, writes: { _ in 300 })).isEmpty)
        let alerts = run(minutes: 60, isSystem: true, Tool(megabytes: { 200 + 50 * $0 }))
        #expect(alerts.map(\.title) == ["tool99999"])
    }

    // MARK: Memory

    @Test func reportsALeak() {
        let alerts = run(minutes: 60, Tool(megabytes: { 1_000 + 50 * $0 }))
        #expect(alerts.map(\.metric) == [.memory])
        #expect(alerts.first?.body.hasPrefix("Memory growing: +1.42 GB in 30 min") == true, "\(alerts.map(\.body))")
    }

    @Test func openingAnAppWhoseHelperRanForDaysIsNoLeak() {
        // Xcode: a 15 MB preview extension from last week, then the app itself.
        let helper = Tool(pid: 1, launched: -8_000, megabytes: { _ in 15 })
        let app = Tool(pid: 2, launched: 45, megabytes: { min(1_300, 200 + ($0 - 45) * 400) })
        #expect(run(minutes: 180, helper, app).isEmpty)
    }

    @Test func loadingIsNoLeak() {
        // Fills up over its first quarter of an hour, watched from the start or from halfway.
        #expect(run(minutes: 120, Tool(launched: 0, megabytes: { min(6_000, 200 + $0 * 400) })).isEmpty)
        #expect(run(minutes: 120, Tool(launched: -7, megabytes: { min(6_000, 200 + ($0 + 7) * 400) })).isEmpty)
    }

    @Test func openingAProjectIsNoLeak() {
        #expect(run(minutes: 180, Tool(megabytes: { $0 < 90 ? 500 : min(4_000, 500 + ($0 - 90) * 700) })).isEmpty)
    }

    @Test func memoryThatIsGivenBackIsNoLeak() {
        // Fills up by 2 GB and is cleaned up every 7 minutes.
        #expect(run(minutes: 180, Tool(megabytes: { 500 + 290 * $0.truncatingRemainder(dividingBy: 7) })).isEmpty)
    }

    @Test func moreProcessesAreNoLeak() {
        // A browser with a new 300 MB tab every 5 minutes.
        let box = Box()
        let engine = AlertEngine { box.alerts.append($0) }
        for second in stride(from: 0.0, to: 7_200, by: 5) {
            var snapshot = SystemSnapshot()
            snapshot.date = Date(timeIntervalSince1970: Self.start + second)
            snapshot.apps = [AppGroup(id: "app", name: "App", bundlePath: nil, bundleIdentifier: nil, isSystem: false, processes: (0...Int(second / 300)).map {
                ProcessSample(pid: Int32($0 + 10), name: "tab", startTime: Date(timeIntervalSince1970: Self.start + Double($0) * 300),
                              memory: 300 << 20, detail: .full)
            })]
            engine.evaluate(snapshot)
        }
        #expect(box.alerts.isEmpty)
    }

    @Test func aLargeProcessMayGrowALittle() {
        #expect(run(minutes: 120, Tool(megabytes: { _ in 8_000 })).isEmpty)
        // 1.2 GB in half an hour, of 30 GB.
        #expect(run(minutes: 60, Tool(megabytes: { 30_000 + 40 * $0 })).isEmpty)
    }

    @Test func aLeakIsReportedAgainOnlyAfterGrowingAsMuchAgain() {
        // Leaks for 45 minutes and then holds on to it.
        #expect(run(minutes: 300, Tool(megabytes: { 1_000 + 50 * min(45, $0) })).count == 1)
        #expect(run(minutes: 150, Tool(megabytes: { 1_000 + 60 * $0 })).count == 2)
    }

    @Test func aLaterProcessWithTheSameNumberStartsOver() {
        let first = Tool(quits: 25, megabytes: { 1_000 + 50 * $0 })
        let second = Tool(launched: 25, megabytes: { 1_000 + 50 * $0 })
        #expect(run(minutes: 50, first, second).isEmpty)
    }

    // MARK: The whole Mac

    @Test func reportsLowMemoryButNotAcrossSleep() {
        #expect(run(minutes: 5, pressure: { _ in .critical }, Tool()).map(\.appID) == [AlertEngine.systemAppID])
        #expect(run(minutes: 61, asleep: 1..<60, pressure: { _ in .critical }, Tool()).isEmpty)
        #expect(run(minutes: 10, pressure: { Int($0) % 2 == 0 ? .critical : .normal }, Tool()).isEmpty)
    }

    @Test func staysQuietWhenTurnedOff() {
        var settings = AlertSettings()
        settings.enabled = false
        #expect(run(settings, minutes: 60, Tool(cpu: { _ in 95 }, megabytes: { 1_000 + 50 * $0 })).isEmpty)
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
