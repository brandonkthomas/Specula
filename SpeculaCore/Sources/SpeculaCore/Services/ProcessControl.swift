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
    /// The process is Specula itself or the kernel.
    case notAllowed
    case alreadyQuit
    case noPermission
    /// The app was asked and refused.
    case refused
    case failed(Int32)
}

@MainActor
public enum ProcessControl {
    /// Whether the group can be quit as a whole.
    public static func canQuit(_ app: AppGroup) -> Bool {
        app.id != AppGrouper.systemGroupID && !app.id.hasPrefix(AppGrouper.simulatorDeviceGroupPrefix)
    }

    /// Quits every process of the app. Force quitting skips the app's own save prompts.
    public static func quit(_ app: AppGroup, force: Bool) throws(ProcessControlError) {
        guard canQuit(app) else { throw .groupNotAllowed }
        var handled = Set<Int32>()
        if let identifier = app.bundleIdentifier {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            where running.processIdentifier != getpid() {
                handled.insert(running.processIdentifier)
                _ = force ? running.forceTerminate() : running.terminate()
            }
        }
        // Helpers usually exit with their app; signal the rest directly (and everything for command-line tools).
        let remaining = app.processes.filter { !handled.contains($0.pid) }
        if handled.isEmpty {
            remaining.forEach { try? signal($0.pid, startTime: $0.startTime, force: force) }
        } else if force {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                remaining.forEach { try? signal($0.pid, startTime: $0.startTime, force: true) }
            }
        }
    }

    public static func quit(_ process: ProcessSample, force: Bool) throws(ProcessControlError) {
        try signal(process.pid, startTime: process.startTime, force: force)
    }

    /// Stops dev servers: SIGTERM first, SIGKILL for anything still running three seconds later.
    public static func stop(_ processes: [DevProcess]) async {
        processes.forEach { try? signal($0.pid, startTime: $0.startTime, force: false) }
        try? await Task.sleep(for: .seconds(3))
        // The start-time check keeps a pid that was reused meanwhile from being killed.
        processes.forEach { try? signal($0.pid, startTime: $0.startTime, force: true) }
    }

    private static func signal(_ pid: Int32, startTime: Date?, force: Bool) throws(ProcessControlError) {
        // kill(0) would signal our own process group, and quitting ourselves from a list is never meant.
        guard pid > 0, pid != getpid() else { throw .notAllowed }
        guard let started = processStartTime(pid) else { throw .alreadyQuit }
        if let startTime, abs(started.timeIntervalSince(startTime)) > 0.001 { throw .alreadyQuit }
        if let running = NSRunningApplication(processIdentifier: pid), running.bundleIdentifier != nil {
            guard force ? running.forceTerminate() : running.terminate() else { throw .refused }
            return
        }
        guard kill(pid, force ? SIGKILL : SIGTERM) != 0 else { return }
        switch errno {
        case EPERM: throw .noPermission
        case ESRCH: throw .alreadyQuit
        case let code: throw .failed(code)
        }
    }

    /// When the process with this pid started, or nil if no such process exists.
    private static func processStartTime(_ pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: (Double(time.tv_sec) * 1e6 + Double(time.tv_usec)) / 1e6)
    }
}
