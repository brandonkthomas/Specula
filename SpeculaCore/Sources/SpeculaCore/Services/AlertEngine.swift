//
//  AlertEngine.swift
//  SpeculaCore
//
//  Decides when something deserves an alert. Everything is judged by the finished minutes of the clock:
//
//    - CPU, disk writes and network: an app is at or above the limit in nearly every minute of the window.
//      An average would let one short burst pass for ten busy minutes. One stretch gives one alert, however
//      long it lasts.
//    - Memory: one process grows steadily for half an hour or more. What counts is the least it held in each
//      ten minutes, so memory it takes and gives back doesn't add up, and a jump (opening a project) isn't
//      steady. It is judged by process, not by app: helpers can run for days before their app is opened,
//      and an app that opens more windows starts more processes without any of them leaking.
//    - The whole Mac: memory pressure has been critical for two minutes.
//
//  Not reported:
//    - A process's first ten minutes of memory use, while it is still loading.
//    - Specula itself and kernel_task.
//    - macOS's own processes (`AppGroup.isSystem`) for CPU, disk and network: indexing, backups and updates
//      are meant to be busy and there is nothing the user can do. A leak is worth knowing about, and
//      fixed by a restart. For processes of root and other users that goes by resident memory, which
//      does not show memory that has been compressed.
//    - Anything across a gap (sleep, a stall): the minutes on both sides don't add up to a window.
//
//  The engine only decides; the app shows the alert (see `onAlert`) and stores the settings.
//

import Foundation

/// What to watch for. Out-of-range values are clamped when used, so a bad preference can't make every sample alert.
public struct AlertSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var cpu = true
    /// Percent of one core, in nearly every one of `cpuMinutes`.
    public var cpuThreshold = 70.0
    public var cpuMinutes = 10
    public var memory = true
    /// Steady growth of one process within the hour, in GB (2^30 bytes, as `ByteCountFormatter` shows memory).
    public var memoryGrowthGB = 1.0
    public var disk = true
    /// Writes in every one of 5 minutes, in MB/s (2^20 bytes).
    public var diskMBps = 50.0
    public var network = true
    /// Traffic (in + out) in every one of 5 minutes, in MB/s (2^20 bytes).
    public var networkMBps = 10.0
    /// Memory pressure critical for 2 minutes.
    public var systemMemory = true

    public init() {}

    var clamped: AlertSettings {
        var copy = self
        copy.cpuThreshold = max(5, cpuThreshold)
        copy.cpuMinutes = min(120, max(1, cpuMinutes))
        copy.memoryGrowthGB = max(0.1, memoryGrowthGB)
        copy.diskMBps = max(1, diskMBps)
        copy.networkMBps = max(0.1, networkMBps)
        return copy
    }
}

/// Something worth telling the user. Alerts about the whole Mac use the app id `AlertEngine.systemAppID`.
public struct AppAlert: Identifiable, Sendable {
    public let id = UUID()
    public var appID: String
    public var appName: String
    public var metric: Metric
    public var title: String
    public var body: String
    public var date: Date
}

/// Thread-safe: all state is guarded by a lock.
public final class AlertEngine: @unchecked Sendable {
    /// `AppAlert.appID` of alerts about the whole Mac.
    public static let systemAppID = "system"

    public var settings: AlertSettings {
        get { lock.withLock { currentSettings } }
        set { lock.withLock { currentSettings = newValue } }
    }

    /// Recent alerts, newest first, at most 50.
    public var recentAlerts: [AppAlert] { lock.withLock { recent } }

    /// The same kind of alert for the same app comes at most this often.
    static let cooldown: TimeInterval = 60 * 60
    static let sustainedMinutes = 5
    static let criticalPressureDuration: TimeInterval = 2 * 60
    /// How long a process may take to load before its memory is watched.
    static let settlingTime: TimeInterval = 10 * 60
    /// Processes smaller than this are not watched for growth.
    static let memoryFloor: UInt64 = 100 * 1_048_576
    /// Samples further apart than this have a gap between them.
    static let longestPause: TimeInterval = 60
    /// Apps and processes not seen for this long are forgotten.
    static let forgetAfter: TimeInterval = 2 * 60

    private let lock = NSLock()
    private var currentSettings: AlertSettings
    private var recent: [AppAlert] = []
    // Evaluation state, guarded by `lock`.
    private var apps: [String: AppState] = [:]
    private var processes: [ProcessKey: ProcessState] = [:]
    private var lastAlerts: [String: TimeInterval] = [:]
    private var criticalSince: TimeInterval?
    private var lastEvaluation: TimeInterval?

    private let onAlert: @Sendable (AppAlert) -> Void
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let ownBundleID = Bundle.main.bundleIdentifier

    /// `onAlert` is called on whichever thread calls `evaluate`.
    public init(settings: AlertSettings = AlertSettings(), onAlert: @escaping @Sendable (AppAlert) -> Void) {
        currentSettings = settings
        self.onAlert = onAlert
    }

    /// Feed every sample. Meant to be a consumer of `Monitor`.
    public func evaluate(_ snapshot: SystemSnapshot) {
        let alerts = lock.withLock {
            let alerts = judge(snapshot, at: snapshot.date.timeIntervalSince1970)
            recent = Array((alerts.reversed() + recent).prefix(50))
            return alerts
        }
        alerts.forEach(onAlert)
    }

    // MARK: - Judging (called with `lock` held)

    private func judge(_ snapshot: SystemSnapshot, at now: TimeInterval) -> [AppAlert] {
        let settings = currentSettings.clamped
        guard settings.enabled else {
            apps.removeAll()
            processes.removeAll()
            criticalSince = nil
            return []
        }
        if let last = lastEvaluation, now < last || now - last > Self.longestPause { criticalSince = nil }
        lastEvaluation = now

        var alerts: [AppAlert] = []
        for app in snapshot.apps where !isOwnApp(app) {
            let members = app.processes.filter { $0.pid > 0 && $0.pid != ownPID }
            guard !members.isEmpty else { continue }
            if !app.isSystem { alerts += sustainedUse(of: app, by: members, settings, now: now) }
            if settings.memory { alerts += memoryGrowth(in: app, by: members, settings, now: now) }
        }
        if let alert = lowMemory(snapshot, settings, now: now) { alerts.append(alert) }

        // Forget what quit and cooldowns that ran out.
        func isCurrent(_ lastSeen: TimeInterval) -> Bool { lastSeen <= now && now - lastSeen <= Self.forgetAfter }
        apps = apps.filter { isCurrent($0.value.lastSeen) }
        processes = processes.filter { isCurrent($0.value.lastSeen) }
        lastAlerts = lastAlerts.filter { $0.value <= now && now - $0.value < Self.cooldown }
        return alerts
    }

    private func sustainedUse(of app: AppGroup, by members: [ProcessSample], _ settings: AlertSettings, now: TimeInterval) -> [AppAlert] {
        var state = apps[app.id] ?? AppState()
        defer { apps[app.id] = state }
        state.lastSeen = now

        func check(_ metric: Metric, _ stretch: WritableKeyPath<AppState, Stretch>, _ value: (ProcessSample) -> Double,
                   isOn: Bool, limit: Double, minutes: Int, text: (_ average: Double) -> String) -> AppAlert? {
            guard let average = state[keyPath: stretch].add(members.reduce(0) { $0 + value($1) }, at: now, limit: limit, minutes: minutes),
                  isOn, claimCooldown(app.id, metric, now: now) else { return nil }
            state[keyPath: stretch].isReported = true
            return AppAlert(appID: app.id, appName: app.name, metric: metric, title: app.name,
                            body: "\(text(average)) for \(minutes) min", date: Date(timeIntervalSince1970: now))
        }
        return [
            check(.cpu, \.cpu, \.cpuPercent, isOn: settings.cpu, limit: settings.cpuThreshold, minutes: settings.cpuMinutes) {
                "High CPU: \(Int($0.rounded()))%"
            },
            check(.disk, \.diskWrites, \.diskWriteRate, isOn: settings.disk, limit: settings.diskMBps * 1_048_576, minutes: Self.sustainedMinutes) {
                "Writing a lot to disk: \(Self.bytes($0))/s"
            },
            check(.network, \.network, { $0.netInRate + $0.netOutRate }, isOn: settings.network, limit: settings.networkMBps * 1_048_576,
                  minutes: Self.sustainedMinutes) {
                "Using a lot of network: \(Self.bytes($0))/s"
            },
        ].compactMap { $0 }
    }

    private func memoryGrowth(in app: AppGroup, by members: [ProcessSample], _ settings: AlertSettings, now: TimeInterval) -> [AppAlert] {
        var alerts: [AppAlert] = []
        for process in members where process.detail != .none {
            // The start time tells a process from a later one with the same number.
            let key = ProcessKey(pid: process.pid, start: process.startTime)
            var state = processes[key] ?? ProcessState(firstSeen: now)
            state.lastSeen = now
            defer { processes[key] = state }
            // Once watched it stays watched: a gap would look like sleep.
            guard process.memory >= Self.memoryFloor || !state.memory.isEmpty,
                  now - (process.startTime?.timeIntervalSince1970 ?? state.firstSeen) >= Self.settlingTime,
                  state.memory.add(Double(process.memory), at: now),
                  let growth = state.memory.steadyGrowth(atLeast: settings.memoryGrowthGB * 1_073_741_824) else { continue }
            // macOS as a whole is no culprit; the process is.
            let culprit = app.isSystem ? (id: "\(app.id):\(process.name)", name: process.name) : (id: app.id, name: app.name)
            guard claimCooldown(culprit.id, .memory, now: now) else { continue }
            state.memory = Minutes()  // The next alert takes as much growth again.
            alerts.append(AppAlert(
                appID: culprit.id, appName: culprit.name, metric: .memory, title: culprit.name,
                body: "Memory growing: +\(Self.bytes(growth.bytes)) in \(growth.minutes) min, now \(Self.bytes(Double(process.memory)))",
                date: Date(timeIntervalSince1970: now)))
        }
        return alerts
    }

    private func lowMemory(_ snapshot: SystemSnapshot, _ settings: AlertSettings, now: TimeInterval) -> AppAlert? {
        guard snapshot.memory.pressure == .critical else {
            criticalSince = nil
            return nil
        }
        let since = criticalSince ?? now
        criticalSince = since
        guard settings.systemMemory, now - since >= Self.criticalPressureDuration,
              claimCooldown(Self.systemAppID, .memory, now: now) else { return nil }
        var body = "Critical for \(Int(((now - since) / 60).rounded())) min"
        if let top = snapshot.apps.filter({ !isOwnApp($0) && $0.id != AppGrouper.systemGroupID }).max(by: { $0.memory < $1.memory }) {
            body += ". Top app: \(top.name), \(Self.bytes(Double(top.memory)))"
        }
        return AppAlert(appID: Self.systemAppID, appName: "macOS", metric: .memory,
                        title: "Low memory", body: body, date: Date(timeIntervalSince1970: now))
    }

    /// Only our own bundle. When Specula is started from a terminal or an editor it is grouped
    /// under that app, which must still be watched; our pid is left out of the sums instead.
    private func isOwnApp(_ group: AppGroup) -> Bool {
        guard let ownBundleID else { return false }
        return group.bundleIdentifier == ownBundleID
    }

    /// True (and starts the cooldown) when this kind of alert for the app is not cooling down.
    private func claimCooldown(_ appID: String, _ metric: Metric, now: TimeInterval) -> Bool {
        let key = "\(metric.rawValue)|\(appID)"
        if let last = lastAlerts[key], now - last < Self.cooldown, last <= now { return false }
        lastAlerts[key] = now
        return true
    }

    private static func bytes(_ value: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, value).rounded()), countStyle: .memory)
    }
}

// MARK: - State

private struct AppState {
    var lastSeen: TimeInterval = 0
    var cpu = Stretch()
    var diskWrites = Stretch()
    var network = Stretch()
}

private struct ProcessKey: Hashable {
    var pid: Int32
    var start: Date?
}

private struct ProcessState {
    let firstSeen: TimeInterval
    var lastSeen: TimeInterval = 0
    var memory = Minutes()
}

/// Watches for a stretch of minutes at or above a limit.
private struct Stretch {
    private var minutes = Minutes()
    /// Set once the stretch has led to an alert; cleared when it ends.
    var isReported = false

    /// The average over the window if this sample completes a stretch that hasn't been reported.
    mutating func add(_ value: Double, at time: TimeInterval, limit: Double, minutes count: Int) -> Double? {
        guard minutes.add(value, at: time, keeping: count) else { return nil }
        let averages = minutes.finished(count).compactMap { $0?.average }
        let busy = averages.count { $0 >= limit }
        // One quiet or missing minute in ten doesn't end it.
        guard busy >= count - count / 10 else {
            if busy <= count / 2 { isReported = false }
            return nil
        }
        return isReported ? nil : averages.reduce(0, +) / Double(averages.count)
    }
}

/// Samples folded into the minutes of the clock, oldest first.
private struct Minutes {
    struct Minute {
        /// Minutes since 1970.
        var number: Int
        var sum: Double
        var count: Int
        var least: Double
        var average: Double { sum / Double(count) }
    }

    private static let block = 10
    private static let blockCount = 6

    /// The last one is still going on.
    private var minutes: [Minute] = []

    var isEmpty: Bool { minutes.isEmpty }

    /// True when the sample starts a new minute, which is when there is something new to judge.
    mutating func add(_ value: Double, at time: TimeInterval, keeping count: Int = block * blockCount) -> Bool {
        guard value.isFinite else { return false }
        let number = Int((time / 60).rounded(.down))
        if let last = minutes.last {
            if last.number == number {
                minutes[minutes.count - 1].sum += value
                minutes[minutes.count - 1].count += 1
                minutes[minutes.count - 1].least = min(last.least, value)
                return false
            }
            // The clock was set back: start over rather than mix timelines.
            if last.number > number { minutes = [] }
        }
        minutes.append(Minute(number: number, sum: value, count: 1, least: value))
        minutes.removeAll { $0.number < number - count }
        return true
    }

    /// The last finished minutes, newest first; nil where there were no samples.
    func finished(_ count: Int) -> [Minute?] {
        guard let current = minutes.last?.number else { return [] }
        var result = [Minute?](repeating: nil, count: count)
        for minute in minutes.dropLast() where current - minute.number <= count { result[current - minute.number - 1] = minute }
        return result
    }

    /// Growth over the last 30, 40 or 50 minutes, if it was steady and at least the limit and a fifth of what was there.
    func steadyGrowth(atLeast limit: Double) -> (bytes: Double, minutes: Int)? {
        let finished = finished(Self.block * Self.blockCount)
        guard !finished.isEmpty else { return nil }
        // The least of each ten minutes, newest first, back to the first ten that weren't fully watched.
        var floors: [Double] = []
        for start in stride(from: 0, to: finished.count, by: Self.block) {
            let watched = finished[start..<start + Self.block].compactMap { $0?.least }
            guard watched.count >= Self.block - 1, let least = watched.min() else { break }
            floors.append(least)
        }
        for steps in 3..<Self.blockCount where steps < floors.count {
            let growth = floors[0] - floors[steps]
            guard growth >= max(limit, floors[steps] / 5) else { continue }
            let isSteady = (0..<steps).allSatisfy {
                let step = floors[$0] - floors[$0 + 1]
                return step >= growth / 10 && step <= growth * 0.6
            }
            if isSteady { return (growth, steps * Self.block) }
        }
        return nil
    }
}
