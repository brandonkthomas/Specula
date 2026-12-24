//
//  ReaderSlot.swift
//  SpeculaCore
//
//  Runs one reader on a queue of its own and waits for it only so long. Any call into macOS can
//  hang (a dying disk, a wedged driver); this keeps one that does from taking the others with it.
//

import Foundation

final class ReaderSlot<Input: Sendable, Output: Sendable>: @unchecked Sendable {
    enum Result {
        case value(Output)
        /// Still busy with a reading that began at this time.
        case stalled(since: Date)
    }

    private struct Run {
        var date: Date
        var uptime: TimeInterval
    }

    /// Long enough for a slow reading on a loaded Mac.
    static var defaultTimeout: TimeInterval { 2 }
    /// A reading that comes in late is used if it is younger than this. Readers report the change since
    /// their previous reading, so throwing one away loses what happened in between.
    private static var maximumAge: TimeInterval { 10 }

    private let queue: DispatchQueue
    private let timeout: TimeInterval
    private let lock = NSLock()
    // Guarded by `lock`.
    private var running: Run?
    private var finished: (run: Run, output: Output)?
    // Confined to `queue`.
    private let make: () -> (Input) -> Output
    private var reader: ((Input) -> Output)?

    /// `make` runs on the slot's queue with the first reading, so creating a reader may be slow, too.
    init(_ name: String, timeout: TimeInterval = defaultTimeout, make: @escaping () -> (Input) -> Output) {
        queue = DispatchQueue(label: "com.specula.reader.\(name)", qos: .utility)
        self.timeout = timeout
        self.make = make
    }

    func read(_ input: Input) -> Result {
        let run = Run(date: Date(), uptime: ProcessInfo.processInfo.systemUptime)
        let earlier = lock.withLock { () -> Result? in
            if let late = finished {
                finished = nil
                if run.uptime - late.run.uptime < Self.maximumAge { return .value(late.output) }
            }
            if let running { return .stalled(since: running.date) }
            running = run
            return nil
        }
        if let earlier { return earlier }

        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            autoreleasepool {
                let reader = self.reader ?? make()
                self.reader = reader
                let output = reader(input)
                lock.withLock {
                    finished = (run, output)
                    running = nil
                }
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout)
        return lock.withLock {
            guard let output = finished?.output else { return .stalled(since: run.date) }
            finished = nil
            return .value(output)
        }
    }
}
