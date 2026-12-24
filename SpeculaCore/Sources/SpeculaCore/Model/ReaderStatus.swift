//
//  ReaderStatus.swift
//  SpeculaCore
//
//  Whether each source of figures is working. A reader that broke leaves its figures at zero, which
//  is indistinguishable from an idle Mac without this.
//

import Foundation

/// The sources a snapshot is put together from.
public enum Reader: String, CaseIterable, Codable, Sendable {
    case cpu, memory, disk, volumes, network, gpu, battery, sensors, peripherals
    /// The process list, and the figures of the user's own processes.
    case processes
    /// CPU and memory of processes of root and other users (`ps`).
    case otherUsersProcesses
    /// Network use per process (`nettop`).
    case processNetwork
    case projects
}

public enum ReaderStatus: Hashable, Sendable {
    /// No figures yet: rates need two readings.
    case starting
    case working
    /// macOS refused, or answered with something this version doesn't understand. Retried with every sample.
    case failed(String)
    /// A reading that began at this time has not returned. Picked up again when it does.
    case stalled(since: Date)

    /// Whether figures are missing because something is wrong, rather than because it is early.
    public var isBroken: Bool {
        switch self {
        case .starting, .working: return false
        case .failed, .stalled: return true
        }
    }
}
