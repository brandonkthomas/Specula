//
//  ProcessControl.swift
//  SpeculaCore
//
//  Quitting apps, processes and dev servers. Everything here acts at once: asking the user first is
//  the caller's job.
//

import AppKit

public enum ProcessControlError: Error, Equatable {
    /// macOS's own processes and simulator devices can only be stopped one process at a time.
    case groupNotAllowed
    /// The process is Specula itself or the kernel, or it isn't known which process was meant.
    case notAllowed
    case alreadyQuit
    case noPermission
    /// The app was asked and refused.
    case refused
    case failed(Int32)
}

@MainActor
public enum ProcessControl {
    /// Whether the group may be quit as a whole. macOS and simulator devices may not, nor what would end
    /// the user's session.
    private static func isAllowed(_ app: AppGroup) -> Bool {
        app.id != AppGrouper.systemGroupID && !app.id.hasPrefix(AppGrouper.simulatorDeviceGroupPrefix)
            && !app.processes.contains { $0.name == "loginwindow" }
    }

    /// Whether it makes sense to offer quitting the app: it is allowed, and at least one of its processes
    /// belongs to the user and isn't Specula itself.
    public static func canQuit(_ app: AppGroup) -> Bool {
        isAllowed(app) && app.processes.contains { $0.detail == .full && $0.pid != getpid() }
    }

    /// Quits every process of the app. Force quitting skips the app's own save prompts.
    /// Throws only if not a single process could be asked.
    public static func quit(_ app: AppGroup, force: Bool) throws(ProcessControlError) {
        guard isAllowed(app) else { throw .groupNotAllowed }
        var handled = Set<Int32>()
        var accepted = false
        if let identifier = app.bundleIdentifier {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            where running.processIdentifier != getpid() {
                handled.insert(running.processIdentifier)
                if force ? running.forceTerminate() : running.terminate() { accepted = true }
            }
        }
        // Helpers usually exit with their app; signal the rest directly (and everything for command-line tools).
        let remaining = app.processes.filter { !handled.contains($0.pid) }
        guard handled.isEmpty else {
            if force {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    remaining.forEach { try? signal($0.pid, startTime: $0.startTime, force: true) }
                }
            }
            if !accepted { throw .refused }
            return
        }
        var problem: ProcessControlError?
        for process in remaining {
            do {
                try signal(process.pid, startTime: process.startTime, force: force)
                accepted = true
            } catch { problem = problem ?? error }
        }
        if !accepted { throw problem ?? .alreadyQuit }
    }

    public static func quit(_ process: ProcessSample, force: Bool) throws(ProcessControlError) {
        try signal(process.pid, startTime: process.startTime, force: force)
    }

    /// Stops dev servers: SIGTERM first, SIGKILL for anything still running three seconds later. Returns as
    /// soon as all have exited. Cancelling the task gives up on the second step rather than hurrying it.
    public static func stop(_ processes: [DevProcess]) async {
        await stop(processes, grace: 3)
    }

    static func stop(_ processes: [DevProcess], grace: TimeInterval) async {
        processes.forEach { try? signal($0.pid, startTime: $0.startTime, force: false) }
        let deadline = ProcessInfo.processInfo.systemUptime + grace
        while processes.contains(where: { isRunning($0.pid, startTime: $0.startTime) }) {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                // Checks the start time again, which keeps a pid that was reused meanwhile from being killed.
                processes.forEach { try? signal($0.pid, startTime: $0.startTime, force: true) }
                return
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
    }

    /// `send` is replaced in tests.
    static func signal(_ pid: Int32, startTime: Date?, force: Bool,
                       send: (Int32, Int32) -> Int32 = { kill($0, $1) }) throws(ProcessControlError) {
        // kill(0) would signal our own process group, and quitting ourselves from a list is never meant.
        // Without a start time there is no telling whether the pid still belongs to the same process.
        guard pid > 0, pid != getpid(), let startTime else { throw .notAllowed }
        guard isRunning(pid, startTime: startTime) else { throw .alreadyQuit }
        if let running = NSRunningApplication(processIdentifier: pid), running.bundleIdentifier != nil {
            guard force ? running.forceTerminate() : running.terminate() else { throw .refused }
            return
        }
        guard send(pid, force ? SIGKILL : SIGTERM) != 0 else { return }
        switch errno {
        case EPERM: throw .noPermission
        case ESRCH: throw .alreadyQuit
        case let code: throw .failed(code)
        }
    }

    /// Whether the pid still belongs to the process that started then.
    private static func isRunning(_ pid: Int32, startTime: Date?) -> Bool {
        guard let startTime, let started = processStartTime(pid) else { return false }
        return abs(started.timeIntervalSince(startTime)) < 0.001
    }

    /// When the process with this pid started, or nil if there is none or it has exited.
    private static func processStartTime(_ pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0,
              Int32(info.kp_proc.p_stat) != SZOMB else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: (Double(time.tv_sec) * 1e6 + Double(time.tv_usec)) / 1e6)
    }
}
