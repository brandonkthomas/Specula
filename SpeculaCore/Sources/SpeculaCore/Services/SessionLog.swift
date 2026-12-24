//
//  SessionLog.swift
//  SpeculaCore
//
//  Records every launch and every orderly exit, so that a run that just disappeared can be told
//  apart from a quit, a termination signal or a restart of the Mac. macOS keeps crash reports only
//  for a while and none at all for an app that was killed.
//
//    let previous = log.begin()          // at launch
//    log.recordTerminationSignals()
//    log.heartbeat()                     // with every sample
//    log.end("quit")                     // in applicationWillTerminate
//

import Foundation

public final class SessionLog: @unchecked Sendable {
    public enum Ending: Equatable, Sendable {
        /// Ended by `end(_:)`, with its reason.
        case orderly(String)
        /// The Mac was restarted or shut down, or lost power, while the app ran.
        case macRestarted
        /// Crashed, or was killed in a way that leaves no trace. `lastSeen` is accurate to a minute.
        case unexpected(lastSeen: Date)
        /// Another copy of the app is still running.
        case stillRunning
    }

    private struct Session: Codable {
        var pid: Int32
        var version: String
        var bootSession: String
        var started: Date
        var lastSeen: Date
        var ending: String?
    }

    private static let heartbeatInterval: TimeInterval = 60
    private static let maximumLines = 500

    /// The current session, rewritten in place.
    private let sessionURL: URL
    /// One line per launch and exit, for people to read.
    public let logURL: URL
    private let bootSession: String
    private let isRunning: (Int32) -> Bool
    private let lock = NSLock()
    private var session: Session?
    private var signalSources: [DispatchSourceSignal] = []

    /// ~/Library/Application Support/Specula
    public convenience init() {
        self.init(directory: HistoryStore.defaultURL.deletingLastPathComponent())
    }

    init(directory: URL, bootSession: String? = nil, isRunning: ((Int32) -> Bool)? = nil) {
        sessionURL = directory.appendingPathComponent("session.json")
        logURL = directory.appendingPathComponent("sessions.log")
        self.bootSession = bootSession ?? Sysctl.string("kern.bootsessionuuid") ?? ""
        self.isRunning = isRunning ?? { pid in
            // A reused pid is another program, not another copy of this one.
            var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            return length > 0 && String(decoding: buffer.prefix(Int(length)), as: UTF8.self) == Bundle.main.executablePath
        }
    }

    /// Starts a session. Returns how the previous one ended, or nil if there was none.
    @discardableResult
    public func begin(version: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?") -> Ending? {
        lock.withLock {
            try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let ending = previousEnding()
            // The other copy keeps the file; it is the one whose ending matters.
            if ending != .stillRunning {
                let now = Date()
                session = Session(pid: getpid(), version: version, bootSession: bootSession, started: now, lastSeen: now)
                save()
            }
            switch ending {
            case .unexpected(let date): append("previous session ended unexpectedly, last seen \(date.formatted(.iso8601))")
            case .macRestarted: append("previous session ended with a restart of the Mac")
            default: break
            }
            append("launched, version \(version), pid \(getpid())")
            return ending
        }
    }

    /// Notes that the app is alive. Cheap: writes at most once a minute.
    public func heartbeat() {
        lock.withLock {
            guard let last = session?.lastSeen, session?.ending == nil,
                  abs(last.timeIntervalSinceNow) >= Self.heartbeatInterval else { return }
            session?.lastSeen = Date()
            save()
        }
    }

    /// Ends the session in an orderly way. Only the first reason counts.
    public func end(_ reason: String) {
        lock.withLock {
            guard session != nil, session?.ending == nil else { return }
            session?.ending = reason
            session?.lastSeen = Date()
            save()
            append("ended: \(reason)")
        }
    }

    /// Records SIGTERM, SIGINT and SIGHUP, which end an app without a word, then lets them do so.
    public func recordTerminationSignals() {
        lock.withLock {
            guard signalSources.isEmpty else { return }
            for (number, name) in [(SIGTERM, "SIGTERM"), (SIGINT, "SIGINT"), (SIGHUP, "SIGHUP")] {
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
                source.setEventHandler { [weak self] in
                    self?.end("signal \(name)")
                    signal(number, SIG_DFL)
                    kill(getpid(), number)
                }
                source.resume()
                signalSources.append(source)
            }
        }
    }

    // MARK: - Files (called with `lock` held)

    private func previousEnding() -> Ending? {
        guard let data = try? Data(contentsOf: sessionURL),
              let previous = try? JSONDecoder().decode(Session.self, from: data) else { return nil }
        if let ending = previous.ending { return .orderly(ending) }
        if previous.bootSession != bootSession { return .macRestarted }
        if previous.pid != getpid(), isRunning(previous.pid) { return .stillRunning }
        return .unexpected(lastSeen: previous.lastSeen)
    }

    private func save() {
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        do { try data.write(to: sessionURL, options: .atomic) } catch {
            NSLog("SessionLog: cannot write %@: %@", sessionURL.path, error.localizedDescription)
        }
    }

    private func append(_ text: String) {
        var lines = (try? String(contentsOf: logURL, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        lines.append("\(Date().formatted(.iso8601)) \(text)")
        try? (lines.suffix(Self.maximumLines).joined(separator: "\n") + "\n").write(to: logURL, atomically: true, encoding: .utf8)
    }
}
