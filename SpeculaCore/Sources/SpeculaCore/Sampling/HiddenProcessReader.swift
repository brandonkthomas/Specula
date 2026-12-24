//
//  HiddenProcessReader.swift
//  SpeculaCore
//
//  CPU and resident memory of processes that belong to root and other users (WindowServer,
//  Spotlight, most daemons). macOS refuses to report on those to an ordinary app, but `/bin/ps` is
//  setuid root and may ask. One run costs about 6 ms of CPU for 300 processes, so it runs at most
//  every five seconds, off the sampling queue, and only for the processes we could not read.
//  ps has no figures for disk, energy or physical footprint.
//

import Foundation

final class HiddenProcessReader: @unchecked Sendable {
    struct Target: Hashable {
        var pid: Int32
        /// Start time in microseconds since 1970.
        var start: Int64
    }

    struct Usage: Equatable {
        var start: Int64
        var cpuPercent: Double
        var cpuTime: Double
        var residentMemory: UInt64
    }

    struct Row: Equatable {
        var pid: Int32
        var residentMemory: UInt64
        var cpuTime: Double
    }

    private static let timeout: TimeInterval = 10
    /// Slightly under the background sampling interval, so timer leeway doesn't make it skip a sample.
    private let period: TimeInterval
    /// Rates need two runs; the second follows sooner.
    private let warmUp: TimeInterval = 1

    private let queue = DispatchQueue(label: "Specula.HiddenProcessReader", qos: .utility)
    private let lock = NSLock()
    // Guarded by `lock`.
    private var latest: [Int32: Usage] = [:]
    private var isRunning = false
    private var lastRequest: TimeInterval = -.infinity
    private var runs = 0
    private var state = ReaderStatus.starting
    // Confined to `queue`.
    private var previous: [Int32: (start: Int64, cpuTime: Double)] = [:]
    private var previousUptime: TimeInterval?
    private var previousDate: Int64 = 0

    init(period: TimeInterval = 4.5) { self.period = period }

    /// The latest figures. Starts another run when they are due; never waits for it.
    func usage(for targets: [Target]) -> (figures: [Int32: Usage], status: ReaderStatus) {
        guard !targets.isEmpty else { return ([:], .working) }  // Running as root: nothing is hidden.
        let now = ProcessInfo.processInfo.systemUptime
        let (figures, status, due) = lock.withLock { () -> ([Int32: Usage], ReaderStatus, Bool) in
            if isRunning, now - lastRequest > Self.timeout + 5 {
                return ([:], .stalled(since: Date(timeIntervalSinceNow: lastRequest - now)), false)
            }
            let wait = runs < 2 ? warmUp : period
            let due = !isRunning && now - lastRequest >= wait
            if due {
                isRunning = true
                lastRequest = now
            }
            return (latest, state, due)
        }
        if due { queue.async { self.run(targets) } }
        return (figures, status)
    }

    private func run(_ targets: [Target]) {
        // A few targets may have exited; if most are missing, ps no longer prints what we expect.
        let rows = Self.runPS(targets.map(\.pid)).flatMap { $0.count * 2 >= targets.count ? $0 : nil }
        let uptime = ProcessInfo.processInfo.systemUptime
        let date = Int64(Date().timeIntervalSince1970 * 1e6)
        // Better no figures than frozen ones when ps fails.
        let figures = rows.map { update(rows: $0, targets: targets, uptime: uptime, date: date) } ?? [:]
        lock.withLock {
            latest = figures
            isRunning = false
            runs += 1
            state = rows == nil ? .failed("ps returned no usable figures") : runs < 2 && figures.isEmpty ? .starting : .working
        }
    }

    /// Figures over the time since the previous call. On `queue`; separate from `run` for tests.
    func update(rows: [Row], targets: [Target], uptime: TimeInterval, date: Int64) -> [Int32: Usage] {
        let starts = Dictionary(targets.map { ($0.pid, $0.start) }, uniquingKeysWith: { first, _ in first })
        var figures: [Int32: Usage] = [:]
        var next: [Int32: (start: Int64, cpuTime: Double)] = [:]
        for row in rows {
            guard let start = starts[row.pid] else { continue }
            next[row.pid] = (start, row.cpuTime)
            guard let previousUptime, uptime > previousUptime else { continue }
            let before: Double
            if let known = previous[row.pid], known.start == start {
                before = known.cpuTime
            } else if start >= previousDate {
                before = 0  // Launched since the last run: all of its CPU time is recent.
            } else {
                before = row.cpuTime
            }
            figures[row.pid] = Usage(start: start,
                                     cpuPercent: max(0, row.cpuTime - before) / (uptime - previousUptime) * 100,
                                     cpuTime: row.cpuTime,
                                     residentMemory: row.residentMemory)
        }
        previous = next
        previousUptime = uptime
        previousDate = date
        return figures
    }

    private static func runPS(_ pids: [Int32]) -> [Row]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", pids.map(String.init).joined(separator: ","), "-o", "pid=,rss=,time="]
        process.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let pid = process.processIdentifier
        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + timeout)
        // Allowed although ps runs as root: its real user is still ours.
        watchdog.setEventHandler { kill(pid, SIGTERM) }
        watchdog.resume()
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        watchdog.cancel()
        process.waitUntilExit()
        // The status is 1 when any of the pids has exited, so judge by the output.
        guard process.terminationReason == .exit else { return nil }
        let rows = parse(String(decoding: data, as: UTF8.self))
        return rows.isEmpty ? nil : rows
    }

    /// Lines of "  423 763024 914:52.81": pid, resident kilobytes, CPU time.
    static func parse(_ output: String) -> [Row] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ")
            guard fields.count == 3, let pid = Int32(fields[0]), let kilobytes = UInt64(fields[1]),
                  let time = seconds(fields[2]) else { return nil }
            return Row(pid: pid, residentMemory: kilobytes * 1024, cpuTime: time)
        }
    }

    /// "[[days-]hours:]minutes:seconds.hundredths"
    static func seconds(_ text: Substring) -> Double? {
        var days = 0.0
        var clock = text
        if let dash = text.firstIndex(of: "-") {
            guard let value = Double(text[..<dash]) else { return nil }
            days = value
            clock = text[text.index(after: dash)...]
        }
        var total = 0.0
        for part in clock.split(separator: ":", omittingEmptySubsequences: false) {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return days * 86_400 + total
    }
}
