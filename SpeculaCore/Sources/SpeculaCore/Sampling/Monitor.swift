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

/// A short in-memory history for live graphs, one value per sample.
public struct RecentSeries: Sendable {
    public private(set) var values: [Double] = []
    public let capacity: Int

    init(capacity: Int = 150) { self.capacity = capacity }

    mutating func append(_ value: Double) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }

    public var last: Double { values.last ?? 0 }
    public var max: Double { values.max() ?? 0 }
}

public struct RecentHistory: Sendable {
    public var cpu = RecentSeries()
    public var cpuUser = RecentSeries()
    public var cpuSystem = RecentSeries()
    public var memory = RecentSeries()
    public var gpu = RecentSeries()
    public var diskRead = RecentSeries()
    public var diskWrite = RecentSeries()
    public var netIn = RecentSeries()
    public var netOut = RecentSeries()
    public var power = RecentSeries()
    public var battery = RecentSeries()
    public var temperature = RecentSeries()

    mutating func append(_ snapshot: SystemSnapshot) {
        cpu.append(snapshot.cpu.total)
        cpuUser.append(snapshot.cpu.user)
        cpuSystem.append(snapshot.cpu.system)
        memory.append(snapshot.memory.usedFraction)
        gpu.append(snapshot.gpu.utilization)
        diskRead.append(snapshot.disk.readRate)
        diskWrite.append(snapshot.disk.writeRate)
        netIn.append(snapshot.network.inRate)
        netOut.append(snapshot.network.outRate)
        power.append(snapshot.battery.systemPower)
        battery.append(snapshot.battery.charge)
        temperature.append(snapshot.sensors.cpuTemperature ?? 0)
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

    public init(interactiveInterval: TimeInterval = 2, backgroundInterval: TimeInterval = 5, consumers: [Consumer] = []) {
        self.interactiveInterval = interactiveInterval
        self.backgroundInterval = backgroundInterval
        sampler = Sampler(consumers: consumers)
    }

    public func start() {
        guard currentInterval == nil else { return }
        sampler.publish = { [weak self] snapshot in
            DispatchQueue.main.async { self?.receive(snapshot) }
        }
        sampler.startHelpers()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [sampler] _ in sampler.sampleNow() }
        currentInterval = wantedInterval
        sampler.schedule(every: wantedInterval)
    }

    /// Stops sampling and the helper process. Returns once a sample in progress has reached the consumers,
    /// so the app can flush them afterwards.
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

/// Owns the samplers. Everything but the entry points runs on `queue`.
private final class Sampler: @unchecked Sendable {
    /// Two samples closer together than this say little: the rates would be noise.
    private static let minimumGap: TimeInterval = 0.25

    /// Set once, before sampling starts.
    var publish: (@Sendable (SystemSnapshot) -> Void)?
    private let consumers: [Monitor.Consumer]
    private let queue = DispatchQueue(label: "com.specula.monitor", qos: .utility)
    private let processNetwork = ProcessNetworkSampler(interval: 2)
    private var timer: DispatchSourceTimer?

    // Created on first use, on `queue`: some (SMC key enumeration in particular) take tens of
    // milliseconds to set up, which would otherwise stall launch on the main thread.
    private lazy var cpuSampler = CPUSampler()
    private lazy var memorySampler = MemorySampler()
    private lazy var processSampler = ProcessSampler()
    private lazy var grouper = AppGrouper()
    private lazy var projectDetector = ProjectDetector()
    private lazy var diskSampler = DiskSampler()
    private lazy var networkSampler = NetworkSampler()
    private lazy var gpuSampler = GPUSampler()
    private lazy var batterySampler = BatterySampler()
    private lazy var sensorSampler = SensorSampler()
    private lazy var peripheralSampler = PeripheralBatterySampler()
    private lazy var machineName = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? Host.current().localizedName ?? "Mac"
    private var tick = 0
    private var lastSample: TimeInterval = -.infinity
    private var lastSensors = SensorStats()
    private var lastPeripherals: [PeripheralBattery] = []

    init(consumers: [Monitor.Consumer]) { self.consumers = consumers }

    func startHelpers() { processNetwork.start() }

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
        queue.sync {
            timer?.cancel()
            timer = nil
        }
        processNetwork.stop()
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
        snapshot.cpu = cpuSampler.sample()
        snapshot.memory = memorySampler.sample()
        snapshot.disk = diskSampler.sample()
        snapshot.network = networkSampler.sample()
        snapshot.battery = batterySampler.sample()
        let gpu = gpuSampler.sample()
        snapshot.gpu = gpu.stats

        // Temperatures and accessory batteries change slowly.
        if tick % 2 == 1 { lastSensors = sensorSampler.sample() }
        if tick % 6 == 1 { lastPeripherals = peripheralSampler.sample() }
        snapshot.sensors = lastSensors
        snapshot.peripherals = lastPeripherals

        var processes = processSampler.sample()
        let network = processNetwork.rates()
        for index in processes.indices {
            let pid = processes[index].pid
            if let rates = network[pid] {
                processes[index].netInRate = rates.inRate
                processes[index].netOutRate = rates.outRate
            }
            if let percent = gpu.perProcess[pid] { processes[index].gpuPercent = percent }
        }
        snapshot.processCount = processes.count
        snapshot.apps = grouper.group(processes)
        snapshot.projects = projectDetector.projects(from: processes, now: snapshot.date)

        for consumer in consumers { consumer(snapshot) }
        publish?(snapshot)
    }
}
