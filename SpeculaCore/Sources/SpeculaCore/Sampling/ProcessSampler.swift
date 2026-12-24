//
//  ProcessSampler.swift
//  SpeculaCore
//
//  Every process on the Mac with its CPU, memory, disk and energy figures. macOS reports full
//  figures only for processes the user owns; CPU and memory of the rest come from `ps`
//  (HiddenProcessReader).
//

import Darwin
import Foundation

final class ProcessSampler {
    private struct Counters {
        var start: Int64
        var diskRead: UInt64
        var diskWrite: UInt64
        var energy: UInt64
    }

    private struct Identity {
        var start: Int64
        var comm: Comm
        var name: String
        var path: String?
        /// Whether the process could be a dev server, which decides if its ports are scanned.
        var mayServe: Bool
        var isRuntime: Bool
        var responsible: (pid: Int32, start: Int64)?
    }

    /// p_comm as two words and a byte: cheap to compare, unlike a String.
    private struct Comm: Equatable {
        var low: UInt64
        var high: UInt64
        var last: UInt8
    }

    private var previous: [Int32: Counters] = [:]
    private var previousUptime: TimeInterval?
    /// mach_absolute_time() just before the previous process list was read.
    private var previousListTime: UInt64 = 0
    private var ledger = CPULedger()
    private let hiddenReader: HiddenProcessReader
    private var identities: [Int32: Identity] = [:]
    private var ports: [Int32: (start: Int64, ports: [UInt16])] = [:]
    private var directories: [Int32: (start: Int64, path: String?)] = [:]
    private var lastPortScan: TimeInterval = -.infinity
    /// Seconds per tick of the kernel's CPU counters.
    private let tick: Double
    private let ownUID = getuid()

    private(set) var status = ReaderStatus.starting
    /// Whether figures for other users' processes are coming in.
    private(set) var hiddenStatus = ReaderStatus.starting

    /// How often listening ports and working directories are refreshed. Scanning file descriptors is
    /// expensive, so it runs less often than the figures.
    var portScanInterval: TimeInterval = 8
    /// What macOS holds responsible for a process can still change right after launch.
    private static let settlingTime: Int64 = 10_000_000

    init(hiddenReader: HiddenProcessReader = HiddenProcessReader()) {
        self.hiddenReader = hiddenReader
        var info = mach_timebase_info()
        mach_timebase_info(&info)
        tick = Double(info.numer) / Double(info.denom) / 1e9
    }

    func sample() -> [ProcessSample] {
        // Monotonic, so clock changes neither stall the port scan nor zero the rates.
        let now = ProcessInfo.processInfo.systemUptime
        let listTime = mach_absolute_time()
        let date = Int64(Date().timeIntervalSince1970 * 1e6)
        let entries = Self.allProcesses()
        let elapsed = previousUptime.map { now - $0 } ?? 0
        let scanPorts = now - lastPortScan >= portScanInterval
        if scanPorts {
            lastPortScan = now
            ports.removeAll(keepingCapacity: true)
        }

        let starts = Dictionary(entries.map { ($0.kp_proc.p_pid, Self.startTime($0)) }, uniquingKeysWith: { first, _ in first })
        var samples: [ProcessSample] = []
        samples.reserveCapacity(entries.count)
        var readings: [CPULedger.Reading] = []
        readings.reserveCapacity(entries.count)
        var hidden: [HiddenProcessReader.Target] = []

        for entry in entries {
            let pid = entry.kp_proc.p_pid
            guard pid > 0 || entry.kp_proc.p_stat != 0 else { continue }
            let start = Self.startTime(entry)
            let identity = identity(of: entry, start: start, starts: starts, date: date)
            var sample = ProcessSample(
                pid: pid,
                ppid: entry.kp_eproc.e_ppid,
                responsiblePID: identity.responsible?.pid ?? pid,
                name: identity.name,
                path: identity.path,
                uid: entry.kp_eproc.e_ucred.cr_uid,
                startTime: start > 0 ? Date(timeIntervalSince1970: TimeInterval(start) / 1e6) : nil
            )

            if let usage = Self.usage(of: pid) {
                sample.detail = .full
                sample.cpuTime = Double(usage.ri_user_time &+ usage.ri_system_time) * tick
                sample.memory = usage.ri_phys_footprint
                let isNew = previousUptime != nil && usage.ri_proc_start_abstime >= previousListTime
                readings.append(CPULedger.Reading(
                    pid: pid, start: start, ppid: sample.ppid,
                    own: usage.ri_user_time &+ usage.ri_system_time,
                    children: usage.ri_child_user_time &+ usage.ri_child_system_time,
                    isNew: isNew))

                let counters = Counters(start: start, diskRead: usage.ri_diskio_bytesread,
                                        diskWrite: usage.ri_diskio_byteswritten, energy: usage.ri_energy_nj)
                var before = previous[pid].flatMap { $0.start == start ? $0 : nil }
                // Everything a process launched since the last sample did is recent.
                if before == nil, isNew { before = Counters(start: start, diskRead: 0, diskWrite: 0, energy: 0) }
                if let before, elapsed > 0 {
                    sample.diskReadRate = Double(Self.delta(counters.diskRead, before.diskRead)) / elapsed
                    sample.diskWriteRate = Double(Self.delta(counters.diskWrite, before.diskWrite)) / elapsed
                    sample.power = Double(Self.delta(counters.energy, before.energy)) / 1e9 / elapsed
                }
                previous[pid] = counters

                var task = proc_taskinfo()
                if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(MemoryLayout<proc_taskinfo>.size)) > 0 {
                    sample.threads = Int(task.pti_threadnum)
                }

                if sample.uid == ownUID, identity.mayServe {
                    if scanPorts {
                        let listening = Self.listeningPorts(pid: pid)
                        if !listening.isEmpty { ports[pid] = (start, listening) }
                        if !listening.isEmpty || identity.isRuntime {
                            directories[pid] = (start, Self.workingDirectory(pid: pid))
                        } else {
                            directories[pid] = nil
                        }
                    }
                    if let entry = ports[pid], entry.start == start { sample.listeningPorts = entry.ports }
                    if let entry = directories[pid], entry.start == start { sample.workingDirectory = entry.path }
                }
            } else if errno == ESRCH {
                continue  // Exited since the list was read.
            } else {
                readings.append(CPULedger.Reading(pid: pid, start: start, ppid: sample.ppid, own: 0, children: 0,
                                                  isNew: false, isHidden: true))
                if pid > 0 { hidden.append(HiddenProcessReader.Target(pid: pid, start: start)) }
            }
            samples.append(sample)
        }

        let charges = ledger.advance(readings, isGone: { Self.usage(of: $0) == nil && errno == ESRCH })
        let (hiddenUsage, hiddenStatus) = hiddenReader.usage(for: hidden)
        self.hiddenStatus = hiddenStatus
        // This process can always read itself, so no readable process at all means the interface changed.
        status = readings.allSatisfy(\.isHidden) ? .failed("macOS returned no process figures") : previousUptime == nil ? .starting : .working
        for index in samples.indices {
            let pid = samples[index].pid
            if let charge = charges[pid], elapsed > 0 {
                let exited = Double(charge.exited) * tick / elapsed * 100
                samples[index].cpuPercent = Double(charge.own) * tick / elapsed * 100 + exited
                samples[index].exitedChildrenCPUPercent = exited
            } else if samples[index].detail == .none, let usage = hiddenUsage[pid], usage.start == starts[pid] {
                samples[index].detail = .basic
                samples[index].cpuPercent = usage.cpuPercent
                samples[index].cpuTime = usage.cpuTime
                samples[index].memory = usage.residentMemory
            }
        }

        previousUptime = now
        previousListTime = listTime
        if max(previous.count, identities.count) > starts.count + 64 {
            previous = previous.filter { starts[$0.key] != nil }
            identities = identities.filter { starts[$0.key] != nil }
            directories = directories.filter { starts[$0.key] != nil }
        }
        return samples
    }

    private static func delta(_ now: UInt64, _ before: UInt64) -> UInt64 { now >= before ? now - before : 0 }

    private static func startTime(_ entry: kinfo_proc) -> Int64 {
        let time = entry.kp_proc.p_un.__p_starttime
        return Int64(time.tv_sec) * 1_000_000 + Int64(time.tv_usec)
    }

    /// nil when the process is gone (ESRCH) or belongs to someone else (EPERM).
    static func usage(of pid: Int32) -> rusage_info_v6? {
        var usage = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        return status == 0 ? usage : nil
    }

    /// Name and path change when a pid is reused or the process execs another program (which keeps
    /// the pid and start time but changes p_comm), so they are cached by all three.
    private func identity(of entry: kinfo_proc, start: Int64, starts: [Int32: Int64], date: Int64) -> Identity {
        let pid = entry.kp_proc.p_pid
        let comm = withUnsafeBytes(of: entry.kp_proc.p_comm) { raw in
            Comm(low: raw.loadUnaligned(as: UInt64.self), high: raw.loadUnaligned(fromByteOffset: 8, as: UInt64.self), last: raw[16])
        }
        if var cached = identities[pid], cached.start == start, cached.comm == comm {
            // Asking takes a system call per process; the answer holds while the responsible process lives.
            if date - start > Self.settlingTime, let known = cached.responsible, starts[known.pid] == known.start { return cached }
            cached.responsible = Self.responsible(for: pid, starts: starts)
            identities[pid] = cached
            return cached
        }

        let shortName = withUnsafeBytes(of: entry.kp_proc.p_comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        let path = length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
        var name = shortName
        // p_comm is cut at 16 characters; the executable name is the full one.
        if let path {
            let executable = (path as NSString).lastPathComponent
            if executable.hasPrefix(name) || name.isEmpty { name = executable }
        }
        if pid == 0 { name = "kernel_task" }
        let isRuntime = DevRuntime.detect(name: name, path: path) != nil
        // App helpers and Apple's own binaries are never shown as dev servers, so their file
        // descriptors aren't worth scanning.
        let mayServe = isRuntime || !(path.map(Self.isAppOrSystemBinary) ?? true)
        let identity = Identity(start: start, comm: comm, name: name, path: path, mayServe: mayServe, isRuntime: isRuntime,
                                responsible: Self.responsible(for: pid, starts: starts))
        identities[pid] = identity
        return identity
    }

    private static func responsible(for pid: Int32, starts: [Int32: Int64]) -> (pid: Int32, start: Int64)? {
        let responsible = Responsibility.responsiblePID(for: pid)
        return starts[responsible].map { (responsible, $0) }
    }

    private static func isAppOrSystemBinary(_ path: String) -> Bool {
        path.contains(".app/Contents/")
            || ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    static func allProcesses() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        for _ in 0..<4 {
            var size = 0
            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
            // Leave room for processes started between the two calls.
            size += size / 8
            var buffer = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
            var actual = buffer.count * MemoryLayout<kinfo_proc>.stride
            if sysctl(&mib, 3, &buffer, &actual, nil, 0) == 0 {
                return Array(buffer.prefix(actual / MemoryLayout<kinfo_proc>.stride))
            }
            guard errno == ENOMEM else { return [] }
        }
        return []
    }

    static func listeningPorts(pid: Int32) -> [UInt16] {
        let bufferSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferSize > 0 else { return [] }
        let capacity = Int(bufferSize) / MemoryLayout<proc_fdinfo>.stride + 16
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(capacity * MemoryLayout<proc_fdinfo>.stride))
        guard used > 0 else { return [] }
        let count = Int(used) / MemoryLayout<proc_fdinfo>.stride

        var result = Set<UInt16>()
        for fd in fds.prefix(count) where fd.proc_fdtype == PROX_FDTYPE_SOCKET {
            var info = socket_fdinfo()
            let size = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, Int32(MemoryLayout<socket_fdinfo>.size))
            guard size == Int32(MemoryLayout<socket_fdinfo>.size),
                  info.psi.soi_kind == SOCKINFO_TCP,
                  info.psi.soi_family == AF_INET || info.psi.soi_family == AF_INET6 else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
            if port > 0 { result.insert(port) }
        }
        return result.sorted()
    }

    static func workingDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size))
        guard size == Int32(MemoryLayout<proc_vnodepathinfo>.size) else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    /// The full command line, e.g. "node /Users/me/site/node_modules/.bin/vite --port 4321".
    static func commandLine(pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }

        let argc = buffer.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        var index = MemoryLayout<Int32>.size
        // Skip the executable path and the padding after it.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }

        var arguments: [String] = []
        var start = index
        while index < size, arguments.count < argc {
            if buffer[index] == 0 {
                arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }
        return arguments
    }
}

enum Responsibility {
    private typealias Function = @convention(c) (pid_t) -> pid_t

    private static let function: Function? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: Function.self)
    }()

    static func responsiblePID(for pid: Int32) -> Int32 {
        guard let function, pid > 0 else { return pid }
        let responsible = function(pid)
        return responsible > 0 ? responsible : pid
    }
}
