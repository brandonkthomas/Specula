//
//  CPULedger.swift
//  SpeculaCore
//
//  Turns cumulative CPU counters into CPU time per process per sample, without losing processes
//  that start or finish in between:
//    - a process launched since the last sample is charged from launch;
//    - the kernel adds a finished child's whole CPU time (and that of the children it waited for) to
//      its parent's "children" counter. What was already charged to that child while it was alive is
//      taken back off, and the rest is charged to the parent as `exited`.
//  Processes reaped by launchd are not covered: launchd's counters are not readable without root.
//

struct CPULedger {
    struct Reading {
        var pid: Int32
        /// Tells a reused pid apart.
        var start: Int64
        var ppid: Int32
        /// CPU used by the process, and by the children it has waited for. Same unit throughout.
        var own: UInt64
        var children: UInt64
        /// Started after the previous sample was taken.
        var isNew: Bool
        /// Counters are unknown (another user's process).
        var isHidden = false
    }

    struct Charge: Equatable {
        var own: UInt64 = 0
        var exited: UInt64 = 0
    }

    private var previous: [Int32: Reading] = [:]
    /// Already-charged time of exited children that their parent has not waited for yet. Kept for one more sample.
    private var carried: [Int32: UInt64] = [:]

    /// `isGone` is asked about the live children of a parent whose children counter moved. It closes the
    /// gap between reading a child and reading its parent a few milliseconds later: a child that exited in
    /// between would otherwise have its whole lifetime charged a second time.
    mutating func advance(_ readings: [Reading], isGone: (Int32) -> Bool = { _ in false }) -> [Int32: Charge] {
        var current = Dictionary(readings.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })

        var waiting = Set<Int32>()
        for reading in readings where !reading.isHidden {
            if let before = previous[reading.pid], before.start == reading.start, reading.children > before.children {
                waiting.insert(reading.pid)
            }
        }
        if !waiting.isEmpty {
            for reading in readings where waiting.contains(reading.ppid) && isGone(reading.pid) {
                current[reading.pid] = nil
            }
        }

        // Take what vanished processes were already charged off the nearest ancestor still running.
        var owed: [Int32: UInt64] = [:]
        var unreliable = Set<Int32>()
        for (pid, gone) in previous where current[pid]?.start != gone.start {
            var parent = gone.ppid
            var hops = 0
            while let ancestor = previous[parent], current[parent]?.start != ancestor.start, hops < 32 {
                parent = ancestor.ppid
                hops += 1
            }
            guard previous[parent] != nil else { continue }
            owed[parent, default: 0] &+= gone.own &+ gone.children
            // Nothing is known about a hidden child's past, so its parent's counter says nothing useful either.
            if gone.isHidden { unreliable.insert(parent) }
        }

        var charges: [Int32: Charge] = [:]
        charges.reserveCapacity(current.count)
        var nextCarried: [Int32: UInt64] = [:]
        for (pid, reading) in current where !reading.isHidden {
            var charge = Charge()
            if let before = previous[pid], before.start == reading.start, !before.isHidden {
                charge.own = Self.delta(reading.own, before.own)
                let gained = Self.delta(reading.children, before.children)
                let fresh = owed[pid] ?? 0
                let debt = fresh &+ (carried[pid] ?? 0)
                charge.exited = unreliable.contains(pid) ? 0 : Self.delta(gained, debt)
                let left = min(Self.delta(debt, gained), fresh)
                if left > 0 { nextCarried[pid] = left }
            } else if reading.isNew {
                charge.own = reading.own
                charge.exited = reading.children
            }
            if charge != Charge() { charges[pid] = charge }
        }
        previous = current
        carried = nextCarried
        return charges
    }

    private static func delta(_ now: UInt64, _ before: UInt64) -> UInt64 { now > before ? now - before : 0 }
}
