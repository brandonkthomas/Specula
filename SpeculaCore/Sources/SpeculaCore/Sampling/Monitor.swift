//
//  Monitor.swift
//  SpeculaCore
//
//  Runs every sampler on one background queue and publishes a SystemSnapshot to the main thread.
//  Samples at the background interval, and at the interactive one while something on screen shows
//  live figures. What else happens with a snapshot (history, alerts) is up to the app: see `consumers`.
//

import AppKit
import IOKit
import SystemConfiguration

/// A short in-memory history for live graphs, one value per sample; nil where there was no reading.
public struct RecentSeries: Sendable {
    public private(set) var values: [Double?] = []
    public let capacity: Int

    init(capacity: Int = 150) { self.capacity = capacity }

    mutating func append(_ value: Double?) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }

    /// The latest value; nil if the latest sample had none.
    public var last: Double? { values.last ?? nil }
    public var max: Double? { values.lazy.compactMap { $0 }.max() }
}

public struct RecentHistory: Sendable {
    public private(set) var cpu = RecentSeries()
    public private(set) var cpuUser = RecentSeries()
    public private(set) var cpuSystem = RecentSeries()
    public private(set) var memory = RecentSeries()
    public private(set) var gpu = RecentSeries()
    public private(set) var diskRead = RecentSeries()
    public private(set) var diskWrite = RecentSeries()
    public private(set) var netIn = RecentSeries()
    public private(set) var netOut = RecentSeries()
    public private(set) var power = RecentSeries()
    public private(set) var battery = RecentSeries()
    public private(set) var temperature = RecentSeries()

    mutating func append(_ snapshot: SystemSnapshot) {
        func value(_ reader: Reader, _ value: Double) -> Double? { snapshot.status(of: reader) == .working ? value : nil }
        cpu.append(value(.cpu, snapshot.cpu.total))
        cpuUser.append(value(.cpu, snapshot.cpu.user))
        cpuSystem.append(value(.cpu, snapshot.cpu.system))
        memory.append(value(.memory, snapshot.memory.usedFraction))
        gpu.append(value(.gpu, snapshot.gpu.utilization))
        diskRead.append(value(.disk, snapshot.disk.readRate))
        diskWrite.append(value(.disk, snapshot.disk.writeRate))
        netIn.append(value(.network, snapshot.network.inRate))
        netOut.append(value(.network, snapshot.network.outRate))
        power.append(value(.battery, snapshot.battery.systemPower))
        battery.append(snapshot.battery.isPresent ? value(.battery, snapshot.battery.charge) : nil)
        temperature.append(snapshot.sensors.cpuTemperature)
    }
}

@MainActor
public final class Monitor {
    public struct Token: Hashable, Sendable { fileprivate let id = UUID() }

    /// Called with every snapshot on the sampling queue, before observers see it. Keep it quick.
    public typealias Consumer = @Sendable (SystemSnapshot) -> Void

    /// The latest snapshot.
    public private(set) var snapshot = SystemSnapshot()
    public private(set) var recent = RecentHistory()
    public private(set) var hasSample = false

    /// Seconds between samples while something on screen shows live figures.
    public var interactiveInterval: TimeInterval { didSet { updateInterval() } }
    /// Seconds between samples the rest of the time.
    public var backgroundInterval: TimeInterval { didSet { updateInterval() } }

    private var observers: [Token: (SystemSnapshot) -> Void] = [:]
    private var interactiveReasons = Set<String>()
    private let sampler: Sampler
    private var currentInterval: TimeInterval?
    private var wakeObserver: (any NSObjectProtocol)?

    public convenience init(interactiveInterval: TimeInterval = 2, backgroundInterval: TimeInterval = 5, consumers: [Consumer] = []) {
        self.init(interactiveInterval: interactiveInterval, backgroundInterval: backgroundInterval, consumers: consumers, readers: Readers())
    }

    init(interactiveInterval: TimeInterval, backgroundInterval: TimeInterval, consumers: [Consumer], readers: Readers) {
        self.interactiveInterval = interactiveInterval
        self.backgroundInterval = backgroundInterval
        sampler = Sampler(consumers: consumers, readers: readers)
    }

    public func start() {
        guard currentInterval == nil else { return }
        sampler.publish = { [weak self] snapshot in
            DispatchQueue.main.async { self?.receive(snapshot) }
        }
        sampler.start()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [sampler] _ in sampler.sampleNow() }
        currentInterval = wantedInterval
        sampler.schedule(every: wantedInterval)
    }

    /// Stops sampling and the helper process. No consumer is called after this returns, so the app can flush
    /// them. Takes no longer than one reader may (two seconds) even if one hangs.
    public func stop() {
        guard currentInterval != nil else { return }
        currentInterval = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        sampler.stop()
    }

    /// Faster sampling while something on screen shows live figures.
    public func setInteractive(_ interactive: Bool, reason: String) {
        if interactive { interactiveReasons.insert(reason) } else { interactiveReasons.remove(reason) }
        updateInterval()
    }

    public func refreshNow() {
        if currentInterval != nil { sampler.sampleNow() }
    }

    @discardableResult
    public func observe(_ block: @escaping (SystemSnapshot) -> Void) -> Token {
        let token = Token()
        observers[token] = block
        if hasSample { block(snapshot) }
        return token
    }

    public func removeObserver(_ token: Token) {
        observers[token] = nil
    }

    private var wantedInterval: TimeInterval {
        max(0.5, interactiveReasons.isEmpty ? backgroundInterval : interactiveInterval)
    }

    private func updateInterval() {
        guard let currentInterval, currentInterval != wantedInterval else { return }
        self.currentInterval = wantedInterval
        sampler.schedule(every: wantedInterval)
    }

    private func receive(_ snapshot: SystemSnapshot) {
        guard currentInterval != nil else { return }
        self.snapshot = snapshot
        recent.append(snapshot)
        hasSample = true
        for observer in observers.values { observer(snapshot) }
    }

    /// "MacBook Pro (16-inch, 2021)" on Apple silicon, the model identifier elsewhere.
    public nonisolated static let productName: String = {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { if entry != 0 { IOObjectRelease(entry) } }
        if entry != 0,
           let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data {
            let name = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            if !name.isEmpty { return name }
        }
        return Sysctl.string("hw.model") ?? "Mac"
    }()
}

/// One slot per reader, so that one that hangs affects nothing else.
struct Readers: Sendable {
    typealias Slot<Value: Sendable> = ReaderSlot<Void, (value: Value, status: ReaderStatus)>
    typealias ProcessReading = (samples: [ProcessSample], status: ReaderStatus, hiddenStatus: ReaderStatus)

    var cpu = Slot<CPUStats>("cpu") { let reader = CPUSampler(); return { _ in (reader.sample(), reader.status) } }
    var memory = Slot<MemoryStats>("memory") { let reader = MemorySampler(); return { _ in (reader.sample(), reader.status) } }
    var disk = Slot<DiskStats>("disk") { let reader = DiskSampler(); return { _ in (reader.sample(), reader.status) } }
    var volumes = Slot<[VolumeInfo]>("volumes") { let reader = VolumeSampler(); return { _ in (reader.sample(), reader.status) } }
    var network = Slot<NetworkStats>("network") { let reader = NetworkSampler(); return { _ in (reader.sample(), reader.status) } }
    var gpu = Slot<(stats: GPUStats, perProcess: [Int32: Double])>("gpu") {
        let reader = GPUSampler()
        return { _ in (reader.sample(), reader.status) }
    }
    var battery = Slot<BatteryStats>("battery") { let reader = BatterySampler(); return { _ in (reader.sample(), reader.status) } }
    var sensors = Slot<SensorStats>("sensors") { let reader = SensorSampler(); return { _ in (reader.sample(), reader.status) } }
    var peripherals = Slot<[PeripheralBattery]>("peripherals") {
        let reader = PeripheralBatterySampler()
        return { _ in (reader.sample(), reader.status) }
    }
    var processes = ReaderSlot<Void, ProcessReading>("processes") {
        let reader = ProcessSampler()
        return { _ in (reader.sample(), reader.status, reader.hiddenStatus) }
    }
    /// Reads app bundles from disk.
    var grouping = ReaderSlot<[ProcessSample], [AppGroup]>("grouping") { let grouper = AppGrouper(); return { grouper.group($0) } }
    /// Looks through project folders.
    var projects = ReaderSlot<(processes: [ProcessSample], date: Date), [DevProject]>("projects") {
        let detector = ProjectDetector()
        return { detector.projects(from: $0.processes, now: $0.date) }
    }
    var processNetwork = ProcessNetworkSampler(interval: 2)
}

/// Puts snapshots together. Everything but the entry points runs on `queue`.
private final class Sampler: @unchecked Sendable {
    /// Two samples closer together than this say little: the rates would be noise.
    private static let minimumGap: TimeInterval = 0.25

    /// Set once, before sampling starts.
    var publish: (@Sendable (SystemSnapshot) -> Void)?
    private let consumers: [Monitor.Consumer]
    private let readers: Readers
    private let queue = DispatchQueue(label: "com.specula.monitor", qos: .utility)
    private let lock = NSLock()
    /// Guarded by `lock`. Tells a sample in progress not to start on another reader.
    private var isStopped = true

    private var timer: DispatchSourceTimer?
    private lazy var machineName = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Mac"
    private var tick = 0
    private var lastSample: TimeInterval = -.infinity
    private var lastVolumes: [VolumeInfo] = []
    private var lastSensors: (value: SensorStats, status: ReaderStatus) = (SensorStats(), .starting)
    private var lastPeripherals: (value: [PeripheralBattery], status: ReaderStatus) = ([], .starting)

    init(consumers: [Monitor.Consumer], readers: Readers) {
        self.consumers = consumers
        self.readers = readers
    }

    func start() {
        lock.withLock { isStopped = false }
        readers.processNetwork.start()
    }

    func schedule(every interval: TimeInterval) {
        queue.async { [self] in
            timer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(Int(interval * 100)))
            timer.setEventHandler { [weak self] in self?.sample() }
            timer.resume()
            self.timer = timer
        }
    }

    func sampleNow() { queue.async { self.sample() } }

    func stop() {
        lock.withLock { isStopped = true }
        queue.sync {
            timer?.cancel()
            timer = nil
        }
        readers.processNetwork.stop()
    }

    private var isRunning: Bool { lock.withLock { !isStopped } }

    /// The figures and how the reader is doing; `missing` stands in for the figures of one that hangs.
    private func read<Value>(_ slot: Readers.Slot<Value>, missing: Value) -> (value: Value, status: ReaderStatus) {
        guard isRunning else { return (missing, .starting) }
        switch slot.read(()) {
        case .value(let reading): return reading
        case .stalled(let since): return (missing, .stalled(since: since))
        }
    }

    private func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        guard timer != nil, now - lastSample >= Self.minimumGap else { return }
        lastSample = now
        tick += 1

        var snapshot = SystemSnapshot()
        snapshot.date = Date()
        snapshot.uptime = now
        snapshot.machineName = machineName
        (snapshot.cpu, snapshot.readers[.cpu]) = read(readers.cpu, missing: CPUStats())
        (snapshot.memory, snapshot.readers[.memory]) = read(readers.memory, missing: MemoryStats())
        (snapshot.disk, snapshot.readers[.disk]) = read(readers.disk, missing: DiskStats())
        (lastVolumes, snapshot.readers[.volumes]) = read(readers.volumes, missing: lastVolumes)
        snapshot.disk.volumes = lastVolumes
        (snapshot.network, snapshot.readers[.network]) = read(readers.network, missing: NetworkStats())
        (snapshot.battery, snapshot.readers[.battery]) = read(readers.battery, missing: BatteryStats())
        let gpu = read(readers.gpu, missing: (GPUStats(), [:]))
        (snapshot.gpu, snapshot.readers[.gpu]) = (gpu.value.stats, gpu.status)

        // Temperatures and accessory batteries change slowly.
        if tick % 2 == 1 { lastSensors = read(readers.sensors, missing: SensorStats()) }
        if tick % 6 == 1 || lastPeripherals.status == .starting { lastPeripherals = read(readers.peripherals, missing: []) }
        (snapshot.sensors, snapshot.readers[.sensors]) = lastSensors
        (snapshot.peripherals, snapshot.readers[.peripherals]) = lastPeripherals

        addProcesses(to: &snapshot, gpu: gpu.value.perProcess)

        // A sample cut short by stop() is incomplete.
        guard isRunning else { return }
        for consumer in consumers { consumer(snapshot) }
        publish?(snapshot)
    }

    private func addProcesses(to snapshot: inout SystemSnapshot, gpu: [Int32: Double]) {
        let network = readers.processNetwork.sample()
        snapshot.readers[.processNetwork] = network.status
        guard isRunning else { return }

        var processes: [ProcessSample]
        switch readers.processes.read(()) {
        case .stalled(let since):
            for reader in [Reader.processes, .otherUsersProcesses, .projects] { snapshot.readers[reader] = .stalled(since: since) }
            return
        case .value(let reading):
            processes = reading.samples
            snapshot.readers[.processes] = reading.status
            snapshot.readers[.otherUsersProcesses] = reading.hiddenStatus
        }
        for index in processes.indices {
            let pid = processes[index].pid
            if let rates = network.rates[pid] {
                processes[index].netInRate = rates.inRate
                processes[index].netOutRate = rates.outRate
            }
            if let percent = gpu[pid] { processes[index].gpuPercent = percent }
        }
        snapshot.processCount = processes.count

        guard isRunning else { return }
        switch readers.grouping.read(processes) {
        case .value(let apps): snapshot.apps = apps
        case .stalled(let since): snapshot.readers[.processes] = .stalled(since: since)
        }
        guard isRunning else { return }
        switch readers.projects.read((processes, snapshot.date)) {
        case .value(let projects):
            snapshot.projects = projects
            snapshot.readers[.projects] = .working
        case .stalled(let since): snapshot.readers[.projects] = .stalled(since: since)
        }
    }
}
