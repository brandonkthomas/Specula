//
//  Metrics.swift
//  SpeculaCore
//
//  Plain value types shared by the samplers, the history store and the UI.
//  Everything here is a snapshot: immutable once produced by the Monitor.
//

import Foundation

/// The pages of the app. Also used to pick which figure a list is sorted by.
public enum Metric: String, CaseIterable, Codable, Sendable {
    case overview, cpu, memory, disk, network, gpu, battery, sensors, sound, projects

    public var title: String {
        switch self {
        case .overview: return "Overview"
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .disk: return "Disk"
        case .network: return "Network"
        case .gpu: return "GPU"
        case .battery: return "Energy"
        case .sensors: return "Sensors"
        case .sound: return "Sound"
        case .projects: return "Projects"
        }
    }

    public var symbolName: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .disk: return "internaldrive"
        case .network: return "network"
        case .gpu: return "cube.transparent"
        case .battery: return "bolt.fill"
        case .sensors: return "thermometer.medium"
        case .sound: return "speaker.wave.2"
        case .projects: return "hammer"
        }
    }

    /// Metrics that have a per-app figure and an app table.
    public static let appMetrics: [Metric] = [.cpu, .memory, .disk, .network, .gpu, .battery]
}

// MARK: - Processes and apps

/// How much macOS let us read about a process.
public enum ProcessDetail: Sendable {
    /// Every figure, straight from the kernel.
    case full
    /// CPU and resident memory only, by way of `ps` (processes of root and other users).
    case basic
    /// Listed without figures: `kernel_task`, and other users' processes until `ps` has run twice.
    case none
}

public struct ProcessSample: Hashable, Sendable {
    public let pid: Int32
    public var ppid: Int32
    /// The process macOS holds responsible for this one (e.g. Chrome for its helpers, Terminal for a shell).
    public var responsiblePID: Int32
    public var name: String
    public var path: String?
    public var uid: UInt32
    public var startTime: Date?
    public var threads: Int
    /// Percent of one core (150 = one and a half cores busy). Includes `exitedChildrenCPUPercent`.
    public var cpuPercent: Double
    /// The part of `cpuPercent` spent by child processes that have finished: compilers under a build,
    /// commands under a shell. Many of them live and die between two samples and never get a row.
    public var exitedChildrenCPUPercent: Double
    /// Physical footprint in bytes, the figure Activity Monitor calls "Memory". Resident size when `detail` is `.basic`.
    public var memory: UInt64
    public var diskReadRate: Double
    public var diskWriteRate: Double
    public var netInRate: Double
    public var netOutRate: Double
    /// Percent of the GPU (0...100).
    public var gpuPercent: Double
    /// Watts.
    public var power: Double
    /// Total CPU seconds the process itself used since launch.
    public var cpuTime: Double
    public var detail: ProcessDetail
    /// Current working directory, used to find the project a dev server belongs to.
    public var workingDirectory: String?
    /// TCP ports this process is listening on.
    public var listeningPorts: [UInt16]

    public init(pid: Int32, ppid: Int32 = 1, responsiblePID: Int32? = nil, name: String, path: String? = nil, uid: UInt32 = 0,
                startTime: Date? = nil, threads: Int = 0, cpuPercent: Double = 0, exitedChildrenCPUPercent: Double = 0,
                memory: UInt64 = 0, diskReadRate: Double = 0, diskWriteRate: Double = 0, netInRate: Double = 0,
                netOutRate: Double = 0, gpuPercent: Double = 0, power: Double = 0, cpuTime: Double = 0,
                detail: ProcessDetail = .none, workingDirectory: String? = nil, listeningPorts: [UInt16] = []) {
        self.pid = pid
        self.ppid = ppid
        self.responsiblePID = responsiblePID ?? pid
        self.name = name
        self.path = path
        self.uid = uid
        self.startTime = startTime
        self.threads = threads
        self.cpuPercent = cpuPercent
        self.exitedChildrenCPUPercent = exitedChildrenCPUPercent
        self.memory = memory
        self.diskReadRate = diskReadRate
        self.diskWriteRate = diskWriteRate
        self.netInRate = netInRate
        self.netOutRate = netOutRate
        self.gpuPercent = gpuPercent
        self.power = power
        self.cpuTime = cpuTime
        self.detail = detail
        self.workingDirectory = workingDirectory
        self.listeningPorts = listeningPorts
    }

    public func value(for metric: Metric) -> Double {
        switch metric {
        case .cpu: return cpuPercent
        case .memory: return Double(memory)
        case .disk: return diskReadRate + diskWriteRate
        case .network: return netInRate + netOutRate
        case .gpu: return gpuPercent
        case .battery: return power
        default: return 0
        }
    }
}

public struct AppGroup: Identifiable, Hashable, Sendable {
    /// Bundle identifier, bundle path or executable name. Stable across launches.
    public let id: String
    public var name: String
    public var bundlePath: String?
    public var bundleIdentifier: String?
    /// Processes that belong to macOS itself rather than an app the user opened.
    public var isSystem: Bool
    public var processes: [ProcessSample] {
        didSet { updateTotals() }
    }

    // Totals over the processes, kept up to date because lists sort and filter on them constantly.
    public private(set) var cpuPercent: Double = 0
    public private(set) var memory: UInt64 = 0
    public private(set) var diskReadRate: Double = 0
    public private(set) var diskWriteRate: Double = 0
    public private(set) var netInRate: Double = 0
    public private(set) var netOutRate: Double = 0
    public private(set) var gpuPercent: Double = 0
    public private(set) var power: Double = 0
    public var pids: [Int32] { processes.map(\.pid) }

    public init(id: String, name: String, bundlePath: String?, bundleIdentifier: String?, isSystem: Bool, processes: [ProcessSample]) {
        self.id = id
        self.name = name
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.isSystem = isSystem
        self.processes = processes
        updateTotals()
    }

    private mutating func updateTotals() {
        var cpu = 0.0, disk = (read: 0.0, write: 0.0), net = (in: 0.0, out: 0.0), gpu = 0.0, power = 0.0
        var memory: UInt64 = 0
        for process in processes {
            cpu += process.cpuPercent
            memory += process.memory
            disk.read += process.diskReadRate
            disk.write += process.diskWriteRate
            net.in += process.netInRate
            net.out += process.netOutRate
            gpu += process.gpuPercent
            power += process.power
        }
        cpuPercent = cpu
        self.memory = memory
        diskReadRate = disk.read
        diskWriteRate = disk.write
        netInRate = net.in
        netOutRate = net.out
        gpuPercent = gpu
        self.power = power
    }

    public func value(for metric: Metric) -> Double {
        switch metric {
        case .cpu: return cpuPercent
        case .memory: return Double(memory)
        case .disk: return diskReadRate + diskWriteRate
        case .network: return netInRate + netOutRate
        case .gpu: return gpuPercent
        case .battery: return power
        default: return 0
        }
    }
}

// MARK: - System figures

public struct CPUStats: Hashable, Sendable {
    /// Fractions of total capacity, 0...1.
    public var user: Double = 0
    public var system: Double = 0
    public var total: Double { min(1, user + system) }
    /// 1, 5 and 15 minute load averages.
    public var loadAverage: [Double] = [0, 0, 0]
    public var logicalCores: Int = 0
    /// Core types, fastest first, under the names macOS gives them ("Super", "Performance", "Efficiency").
    /// One unnamed cluster on Intel.
    public var clusters: [CoreCluster] = []
    /// Busy fraction for every logical core, 0...1.
    public var perCore: [Double] = []
    public var modelName: String = ""
}

public struct CoreCluster: Hashable, Sendable {
    public var name: String
    public var logicalCores: Int
}

public enum MemoryPressure: Int, Codable, Sendable {
    case normal = 1, warning = 2, critical = 4

    public var title: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}

public struct MemoryStats: Hashable, Sendable {
    public var total: UInt64 = 0
    /// App + wired + compressed, which is what "Memory Used" means in Activity Monitor.
    public var used: UInt64 { app + wired + compressed }
    public var app: UInt64 = 0
    public var wired: UInt64 = 0
    public var compressed: UInt64 = 0
    /// File cache that macOS hands back as soon as something needs it.
    public var cached: UInt64 = 0
    public var free: UInt64 = 0
    public var swapUsed: UInt64 = 0
    public var swapTotal: UInt64 = 0
    public var pressure: MemoryPressure = .normal
    public var usedFraction: Double { total == 0 ? 0 : Double(used) / Double(total) }
}

public struct VolumeInfo: Hashable, Sendable {
    public var name: String
    public var path: String
    public var total: UInt64
    /// Free space including purgeable space macOS will clear on demand.
    public var free: UInt64
    public var isInternal: Bool
    public var isRoot: Bool
    public var used: UInt64 { total > free ? total - free : 0 }

    public init(name: String, path: String, total: UInt64, free: UInt64, isInternal: Bool, isRoot: Bool) {
        self.name = name
        self.path = path
        self.total = total
        self.free = free
        self.isInternal = isInternal
        self.isRoot = isRoot
    }
}

public struct DiskStats: Hashable, Sendable {
    public var volumes: [VolumeInfo] = []
    /// Bytes per second across all physical disks.
    public var readRate: Double = 0
    public var writeRate: Double = 0
    /// Bytes since boot.
    public var totalRead: UInt64 = 0
    public var totalWritten: UInt64 = 0
    public var rootVolume: VolumeInfo? { volumes.first(where: \.isRoot) ?? volumes.first }
}

public struct NetworkStats: Hashable, Sendable {
    /// Bytes per second.
    public var inRate: Double = 0
    public var outRate: Double = 0
    /// BSD name of the primary interface, e.g. "en0".
    public var interfaceName: String = ""
    /// Human name, e.g. "Wi-Fi" or "Ethernet".
    public var interfaceKind: String = ""
    public var localAddress: String?
    /// Bytes since boot across all physical interfaces.
    public var totalIn: UInt64 = 0
    public var totalOut: UInt64 = 0
}

public struct GPUStats: Hashable, Sendable {
    public var name: String = ""
    /// 0...1.
    public var utilization: Double = 0
    public var memoryInUse: UInt64 = 0
    public var coreCount: Int?
}

public struct BatteryStats: Hashable, Sendable {
    public var isPresent: Bool = false
    /// 0...1.
    public var charge: Double = 0
    public var isCharging: Bool = false
    public var isPluggedIn: Bool = false
    public var isFullyCharged: Bool = false
    /// Seconds until empty (on battery) or full (charging). nil while macOS is still estimating.
    public var timeRemaining: TimeInterval?
    public var cycleCount: Int = 0
    /// Maximum capacity relative to design capacity, 0...1.
    public var health: Double = 0
    /// Degrees Celsius.
    public var temperature: Double?
    /// Watts the Mac uses, without what goes into charging the battery. Zero when unknown.
    public var systemPower: Double = 0
    /// Watts going into the battery. Zero when it isn't charging.
    public var chargePower: Double = 0
    /// False on a Mac without a battery, which doesn't report its power draw.
    public var hasPowerReading: Bool { systemPower > 0 }
    public var adapterWatts: Double?
    public var condition: String = "Normal"
}

public enum SensorKind: String, Codable, Hashable, Sendable {
    case cpu, gpu, memory, battery, storage, ambient, other
}

public struct TemperatureReading: Hashable, Sendable {
    public var name: String
    public var kind: SensorKind
    /// Degrees Celsius.
    public var celsius: Double
}

public struct FanReading: Hashable, Sendable {
    public var name: String
    public var rpm: Double
    public var minRPM: Double
    public var maxRPM: Double
}

public struct SensorStats: Hashable, Sendable {
    public var temperatures: [TemperatureReading] = []
    public var fans: [FanReading] = []
    /// Average of the CPU die sensors.
    public var cpuTemperature: Double?
    public var gpuTemperature: Double?
}

public struct PeripheralBattery: Hashable, Sendable {
    public var name: String
    /// e.g. "AirPods", "Mouse", "Keyboard", "Trackpad", "Headphones", "Other".
    public var kind: String
    /// 0...1.
    public var charge: Double
    public var isCharging: Bool
}

// MARK: - Dev servers

public struct DevProcess: Hashable, Sendable {
    public var pid: Int32
    public var name: String
    /// "node", "python", "go", "ruby", "java", "bun", "deno", "php", "rust", "dotnet", "elixir", "other".
    public var runtime: String
    public var ports: [UInt16]
    public var memory: UInt64
    public var cpuPercent: Double
    public var startTime: Date?
    /// Last time the process used a meaningful amount of CPU. nil while it is working.
    public var idleSince: Date?
    public var commandLine: String
}

public struct DevProject: Hashable, Identifiable, Sendable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var processes: [DevProcess]
    public var memory: UInt64 { processes.reduce(0) { $0 + $1.memory } }
    public var ports: [UInt16] { processes.flatMap(\.ports).sorted() }
    public var isIdle: Bool { !processes.isEmpty && processes.allSatisfy { $0.idleSince != nil } }
}

// MARK: - Snapshot

public struct SystemSnapshot: Sendable {
    public var date: Date = Date()
    public var uptime: TimeInterval = 0
    public var machineName: String = ""
    public var cpu = CPUStats()
    public var memory = MemoryStats()
    public var disk = DiskStats()
    public var network = NetworkStats()
    public var gpu = GPUStats()
    public var battery = BatteryStats()
    public var sensors = SensorStats()
    public var peripherals: [PeripheralBattery] = []
    public var apps: [AppGroup] = []
    public var processCount: Int = 0
    public var projects: [DevProject] = []

    public init() {}

    /// Whether each source worked for this snapshot. Figures of one that is not `.working` are zero or empty,
    /// except for the volumes, which stay as last read.
    public var readers: [Reader: ReaderStatus] = [:]

    public func status(of reader: Reader) -> ReaderStatus { readers[reader] ?? .starting }

    /// CPU in use that no listed process accounts for, in percent of one core: `kernel_task`, interrupts,
    /// and short-lived processes of root and other users. nil while either side of the sum is missing.
    public var unattributedCPUPercent: Double? {
        guard status(of: .cpu) == .working, status(of: .processes) == .working else { return nil }
        return max(0, cpu.total * Double(cpu.logicalCores) * 100 - apps.reduce(0) { $0 + $1.cpuPercent })
    }

    public func topApps(by metric: Metric, limit: Int = .max) -> [AppGroup] {
        Array(apps.sorted { $0.value(for: metric) > $1.value(for: metric) }.prefix(limit))
    }
}
