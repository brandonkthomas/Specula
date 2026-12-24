import Foundation
import Testing
@testable import SpeculaCore

struct HiddenProcessReaderTests {
    @Test func parsesPS() {
        let rows = HiddenProcessReader.parse("  423 763024 914:52.81\n    1  30736  65:05.03\ngarbage\n  9 12 1-02:03:04.50\n")
        #expect(rows.map(\.pid) == [423, 1, 9])
        let kilobytes: [UInt64] = rows.map { $0.residentMemory / 1024 }
        #expect(kilobytes == [763_024, 30_736, 12])
        #expect(rows.map(\.cpuTime) == [54_892.81, 3_905.03, 93_784.5])
    }

    @Test func ratesNeedTwoRunsAndNewProcessesCountFromLaunch() {
        let reader = HiddenProcessReader()
        let old = HiddenProcessReader.Target(pid: 5, start: 100), new = HiddenProcessReader.Target(pid: 6, start: 2_000)
        #expect(reader.update(rows: [.init(pid: 5, residentMemory: 1, cpuTime: 50)], targets: [old], uptime: 10, date: 1_000).isEmpty)
        let figures = reader.update(rows: [.init(pid: 5, residentMemory: 1, cpuTime: 51), .init(pid: 6, residentMemory: 1, cpuTime: 2)],
                                    targets: [old, new], uptime: 15, date: 6_000)
        #expect(figures[5]?.cpuPercent == 20)
        #expect(figures[6]?.cpuPercent == 40)
    }

    @Test func readsLaunchd() async throws {
        let reader = HiddenProcessReader()
        let launchd = try #require(ProcessSampler.allProcesses().first { $0.kp_proc.p_pid == 1 })
        let time = launchd.kp_proc.p_un.__p_starttime
        let target = HiddenProcessReader.Target(pid: 1, start: Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec))
        var usage: HiddenProcessReader.Usage?
        for _ in 0..<50 where usage == nil {
            usage = reader.usage(for: [target]).figures[1]
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(try #require(usage).residentMemory > 1_000_000)
        #expect(try #require(usage).cpuTime > 0)
    }
}

struct ProcessNetworkSamplerTests {
    private func block(_ rows: String...) -> Data {
        Data((",bytes_in,bytes_out,\r\n" + rows.map { $0 + "\r\n" }.joined()).utf8)
    }

    @Test func averagesEveryBlockSinceTheLastRead() {
        let sampler = ProcessNetworkSampler()
        sampler.consume(block("Google Chrome, He.12,1000,100,"), at: 10)
        sampler.consume(block("Google Chrome, He.12,3000,100,"), at: 12)
        sampler.consume(block("Google Chrome, He.12,3000,500,"), at: 14)
        sampler.finishBlock()
        let rates = sampler.sample().rates
        #expect(rates[12]?.inRate == 500)
        #expect(rates[12]?.outRate == 100)
        #expect(sampler.sample().rates[12]?.inRate == 500, "the same figures until a new block arrives")
    }

    @Test func countsAProcessListedForTheFirstTime() {
        let sampler = ProcessNetworkSampler()
        sampler.consume(block("curl.7,900000,0,"), at: 10)
        sampler.consume(block("curl.7,900000,0,", "curl.8,4000,200,"), at: 12)
        sampler.finishBlock()
        let rates = sampler.sample().rates
        #expect(rates[7] == nil, "bytes from before the first block are not recent")
        #expect(rates[8]?.inRate == 2000)
    }

    @Test func saysWhenItCannotReadTheOutput() {
        let sampler = ProcessNetworkSampler()
        sampler.consume(block("curl.8,0,0,"), at: 10)
        sampler.consume(block("curl.8,4000,200,"), at: 12)
        sampler.finishBlock()
        #expect(sampler.sample().status == .working)
        sampler.consume(block("curl|8|4 KB|200 B", "sshd|9|1 KB|1 B"), at: 14)
        sampler.finishBlock()
        #expect(sampler.sample().status.isBroken)
        sampler.consume(block(), at: 16)
        sampler.finishBlock()
        #expect(sampler.sample().status == .working, "no process using the network is fine")
    }

    @Test(arguments: [["/bin/cat"], ["/usr/bin/false"], ["/nonexistent"]])
    func noticesAHelperThatIsSilentOrDies(command: [String]) async throws {
        let sampler = ProcessNetworkSampler(command: command, patience: 0.3)
        sampler.start()
        defer { sampler.stop() }
        for _ in 0..<50 where !sampler.sample().status.isBroken { try await Task.sleep(for: .milliseconds(100)) }
        #expect(sampler.sample().status.isBroken)
    }

    @Test func acceptsOutputSplitAnywhere() {
        let sampler = ProcessNetworkSampler()
        let all = block("a.b.3,10,10,") + block("a.b.3,30,10,")
        let time = 10.0
        for byte in block("a.b.3,0,10,") { sampler.consume(Data([byte]), at: time) }
        for byte in all.prefix(all.count / 2) { sampler.consume(Data([byte]), at: 12) }
        for byte in all.suffix(from: all.count / 2) { sampler.consume(Data([byte]), at: 14) }
        sampler.finishBlock()
        #expect(sampler.sample().rates[3]?.inRate == 7.5)
    }
}

struct ReaderSlotTests {
    private final class Gate: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        var calls = 0
    }

    private func value(_ result: ReaderSlot<Int, Int>.Result) -> Int? {
        if case .value(let value) = result { value } else { nil }
    }

    @Test func givesUpOnAHangingReaderAndPicksItUpLater() async throws {
        let gate = Gate()
        let slot = ReaderSlot<Int, Int>("test", timeout: 0.1) {
            { input in
                gate.calls += 1
                if input == 1 { gate.semaphore.wait() }
                return input
            }
        }
        #expect(value(slot.read(0)) == 0)
        #expect(value(slot.read(1)) == nil)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 { #expect(value(slot.read(2)) == nil) }
        #expect(ProcessInfo.processInfo.systemUptime - start < 0.1, "doesn't wait again for a reading that already timed out")

        gate.semaphore.signal()
        try await Task.sleep(for: .milliseconds(200))
        #expect(value(slot.read(3)) == 1, "the late reading is not lost")
        #expect(value(slot.read(4)) == 4)
        #expect(gate.calls == 3)
    }
}

struct BatterySamplerTests {
    /// As read on a MacBook Pro with an almost empty battery on a 100 W adapter.
    @Test func leavesOutWhatChargesTheBattery() {
        let telemetry: [String: Any] = ["SystemPowerIn": 94_012, "BatteryPower": 83_704, "SystemLoad": 10_308]
        #expect(BatterySampler.systemPower(isPluggedIn: true, telemetry: telemetry, millivolts: 11_746, milliamps: 7_214) == 10.308)
    }

    @Test func doesNotTakeTheChargingCurrentForUse() {
        #expect(BatterySampler.systemPower(isPluggedIn: true, telemetry: nil, millivolts: 11_746, milliamps: 7_214) == 0)
    }

    @Test func chargesOnlyWhileCurrentFlowsIntoTheBattery() {
        #expect(BatterySampler.chargePower(isPluggedIn: true, millivolts: 12_000, milliamps: 7_000) == 84)
        #expect(BatterySampler.chargePower(isPluggedIn: true, millivolts: 12_000, milliamps: -500) == 0)
        #expect(BatterySampler.chargePower(isPluggedIn: false, millivolts: 12_000, milliamps: -500) == 0)
        #expect(BatterySampler.chargePower(isPluggedIn: true, millivolts: nil, milliamps: nil) == 0)
    }

    @Test func onBatteryUsesWhatTheBatteryGives() {
        #expect(BatterySampler.systemPower(isPluggedIn: false, telemetry: nil, millivolts: 12_000, milliamps: -1_000) == 12)
    }
}

struct CoreClusterTests {
    @Test func usesTheNamesMacOSGives() {
        let clusters = CPUSampler.clusters(levels: 2, name: { ["Super", "Performance"][$0] }, cores: { [6, 12][$0] }, total: 18)
        #expect(clusters == [CoreCluster(name: "Super", logicalCores: 6), CoreCluster(name: "Performance", logicalCores: 12)])
    }

    @Test func coversEveryCoreOfThisMac() {
        let stats = CPUSampler().sample()
        #expect(stats.clusters.reduce(0) { $0 + $1.logicalCores } == stats.logicalCores)
    }
}

/// Runs real processes; one at a time so that they don't disturb each other.
@Suite(.serialized)
struct ProcessSamplerTests {
    /// `count` shells in a row, each busy for a moment, run by a parent that waits for them.
    private func shell(_ script: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try process.run()
        return process
    }

    private func cpuTime(_ pid: Int32) throws -> Double {
        let usage = try #require(ProcessSampler.usage(of: pid))
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        let ticks = usage.ri_user_time + usage.ri_system_time + usage.ri_child_user_time + usage.ri_child_system_time
        return Double(ticks) * Double(info.numer) / Double(info.denom) / 1e9
    }

    @Test func accountsForProcessesThatLiveBetweenSamples() async throws {
        let sampler = ProcessSampler()
        _ = sampler.sample()
        // Busy children of about 0.2 s each; no two samples 1 s apart see the same one.
        let parent = try shell("while :; do /usr/bin/perl -e 'my $e=time+0; $i=0; $i++ while $i<3e6'; done")
        defer { parent.terminate() }
        var attributed = 0.0
        var last = ProcessInfo.processInfo.systemUptime
        for _ in 0..<4 {
            try await Task.sleep(for: .seconds(1))
            let samples = sampler.sample()
            let now = ProcessInfo.processInfo.systemUptime
            let family = samples.filter { $0.pid == parent.processIdentifier || $0.ppid == parent.processIdentifier }
            attributed += family.reduce(0) { $0 + $1.cpuPercent } / 100 * (now - last)
            last = now
        }
        let used = try cpuTime(parent.processIdentifier)
        #expect(used > 1)
        #expect(abs(attributed - used) / used < 0.15, "attributed \(attributed) of \(used) CPU seconds")
    }

    @Test func aLongLivedChildIsNotChargedAgainWhenItExits() async throws {
        let sampler = ProcessSampler()
        let parent = try shell("/usr/bin/perl -e '$SIG{ALRM}=sub{exit}; alarm 3; 1 while 1'; sleep 5")
        defer { parent.terminate() }
        _ = sampler.sample()
        var highest = 0.0
        for _ in 0..<9 {
            try await Task.sleep(for: .milliseconds(500))
            let samples = sampler.sample()
            highest = max(highest, samples.first { $0.pid == parent.processIdentifier }?.exitedChildrenCPUPercent ?? 0)
        }
        #expect(highest < 115, "3 s of CPU must not land in one 0.5 s sample")
    }

    @Test func givesFiguresForRootProcesses() async throws {
        let sampler = ProcessSampler()
        var launchd: ProcessSample?
        for _ in 0..<40 where launchd?.detail != .basic {
            launchd = sampler.sample().first { $0.pid == 1 }
            try await Task.sleep(for: .milliseconds(150))
        }
        #expect(try #require(launchd).detail == .basic)
        #expect(try #require(launchd).memory > 1_000_000)
    }

    @Test func readsItself() throws {
        let sampler = ProcessSampler()
        _ = sampler.sample()
        let own = try #require(sampler.sample().first { $0.pid == getpid() })
        #expect(own.detail == .full)
        #expect(own.memory > 0 && own.threads > 0 && own.path != nil)
    }
}
