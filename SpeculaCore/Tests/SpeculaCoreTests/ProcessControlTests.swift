import Darwin
import Foundation
import Testing
@testable import SpeculaCore

/// Only ever signals processes started here; permission errors are simulated.
@MainActor
struct ProcessControlTests {
    private func start(_ script: String) async throws -> (process: Process, sample: ProcessSample) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", "$| = 1; \(script); print 'x'; sleep 1 while 1"]
        process.standardOutput = output
        try process.run()
        _ = try output.fileHandleForReading.read(upToCount: 1)  // Its signal handlers are in place now.
        let sample = try #require(ProcessSampler().sample().first { $0.pid == process.processIdentifier })
        return (process, sample)
    }

    private func dev(_ sample: ProcessSample, startTime: Date? = nil) -> DevProcess {
        DevProcess(pid: sample.pid, name: "test", runtime: "other", ports: [], memory: 0, cpuPercent: 0,
                   startTime: startTime ?? sample.startTime, idleSince: nil, commandLine: "")
    }

    private func waitForExit(_ process: Process) async throws {
        for _ in 0..<50 where process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!process.isRunning)
    }

    @Test func quitsWithSIGTERMAndForceQuitsWithSIGKILL() async throws {
        for (force, expected) in [(false, SIGTERM), (true, SIGKILL)] {
            let (process, sample) = try await start("1")
            defer { process.terminate() }
            try ProcessControl.quit(sample, force: force)
            try await waitForExit(process)
            #expect(process.terminationReason == .uncaughtSignal && process.terminationStatus == expected)
        }
    }

    @Test func leavesAProcessThatReusedThePidAlone() async throws {
        let (process, sample) = try await start("1")
        defer { process.terminate() }
        var earlier = sample
        earlier.startTime = try #require(sample.startTime).addingTimeInterval(-0.5)
        #expect(throws: ProcessControlError.alreadyQuit) { try ProcessControl.quit(earlier, force: true) }
        await ProcessControl.stop([dev(earlier)], grace: 0.2)
        try await Task.sleep(for: .milliseconds(200))
        #expect(process.isRunning)
    }

    @Test func refusesItselfTheKernelAndAnUnknownStartTime() async throws {
        let own = try #require(ProcessSampler().sample().first { $0.pid == getpid() })
        #expect(throws: ProcessControlError.notAllowed) { try ProcessControl.quit(own, force: true) }
        var sent = 0
        for (pid, startTime) in [(0, Date()), (-1, Date()), (getpid(), own.startTime), (getppid(), nil)] as [(Int32, Date?)] {
            #expect(throws: ProcessControlError.notAllowed) {
                try ProcessControl.signal(pid, startTime: startTime, force: true, send: { _, _ in sent += 1; return 0 })
            }
        }
        #expect(sent == 0)
    }

    @Test func saysWhyItFailed() async throws {
        let (process, sample) = try await start("1")
        defer { process.terminate() }
        for (code, expected) in [(EPERM, .noPermission), (ESRCH, .alreadyQuit), (EINVAL, .failed(EINVAL))] as [(Int32, ProcessControlError)] {
            #expect(throws: expected) {
                try ProcessControl.signal(sample.pid, startTime: sample.startTime, force: false, send: { _, _ in errno = code; return -1 })
            }
        }
        process.terminate()
        process.waitUntilExit()
        #expect(throws: ProcessControlError.alreadyQuit) { try ProcessControl.quit(sample, force: false) }
    }

    @Test func stopEscalatesOnlyForProcessesThatStay() async throws {
        let polite = try await start("1"), stubborn = try await start("$SIG{TERM} = 'IGNORE'")
        defer { polite.process.terminate(); kill(stubborn.sample.pid, SIGKILL) }
        await ProcessControl.stop([dev(polite.sample), dev(stubborn.sample)], grace: 0.6)
        try await waitForExit(polite.process)
        try await waitForExit(stubborn.process)
        #expect(polite.process.terminationStatus == SIGTERM)
        #expect(stubborn.process.terminationStatus == SIGKILL)
    }

    @Test func stopReturnsOnceEverythingHasExited() async throws {
        let (process, sample) = try await start("1")
        defer { process.terminate() }
        let start = ProcessInfo.processInfo.systemUptime
        await ProcessControl.stop([dev(sample)], grace: 30)
        #expect(ProcessInfo.processInfo.systemUptime - start < 10)
    }

    @Test func cancellingStopDoesNotKill() async throws {
        let (process, sample) = try await start("$SIG{TERM} = 'IGNORE'")
        defer { kill(sample.pid, SIGKILL) }
        let target = dev(sample)
        let task = Task { await ProcessControl.stop([target], grace: 1) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await task.value
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(process.isRunning)
    }

    @Test func offersToQuitOnlyWhatTheUserMayEnd() {
        func group(_ id: String, _ processes: [ProcessSample]) -> AppGroup {
            AppGroup(id: id, name: "test", bundlePath: nil, bundleIdentifier: nil, isSystem: false, processes: processes)
        }
        let own = ProcessSample(pid: 99_998, name: "tool", detail: .full), roots = ProcessSample(pid: 99_997, name: "daemon", detail: .basic)
        #expect(ProcessControl.canQuit(group("a", [roots, own])))
        #expect(!ProcessControl.canQuit(group("a", [roots])))
        #expect(!ProcessControl.canQuit(group("a", [ProcessSample(pid: getpid(), name: "me", detail: .full)])))
        #expect(!ProcessControl.canQuit(group(AppGrouper.systemGroupID, [own])))
        let session = group("com.apple.loginwindow", [ProcessSample(pid: 99_996, name: "loginwindow", detail: .full)])
        #expect(!ProcessControl.canQuit(session))
        #expect(throws: ProcessControlError.groupNotAllowed) { try ProcessControl.quit(session, force: true) }
    }

    @Test func quitsAGroupButNeverMacOSOrASimulator() async throws {
        let (process, sample) = try await start("1")
        defer { process.terminate() }
        func group(_ id: String, _ processes: [ProcessSample]) -> AppGroup {
            AppGroup(id: id, name: "test", bundlePath: nil, bundleIdentifier: nil, isSystem: false, processes: processes)
        }
        for id in [AppGrouper.systemGroupID, AppGrouper.simulatorDeviceGroupPrefix + "ABC"] {
            #expect(throws: ProcessControlError.groupNotAllowed) { try ProcessControl.quit(group(id, [sample]), force: true) }
        }
        #expect(process.isRunning)

        let own = try #require(ProcessSampler().sample().first { $0.pid == getpid() })
        #expect(throws: ProcessControlError.notAllowed) { try ProcessControl.quit(group("exec:test", [own]), force: false) }
        try ProcessControl.quit(group("exec:test", [own, sample]), force: false)
        try await waitForExit(process)
    }
}
