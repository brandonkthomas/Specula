//
//  LoginItem.swift
//  Specula
//
//  Whether macOS opens Specula at login. macOS keeps the setting, and the user can change it in
//  System Settings as well, so it is read from there rather than remembered here.
//

import Darwin
import Observation
import ServiceManagement

@Observable
final class LoginItem {
    private(set) var status = SMAppService.mainApp.status
    /// Why the last change failed.
    private(set) var problem: String?

    var isEnabled: Bool {
        get { status == .enabled }
        set { set(newValue) }
    }

    /// On unless the user says otherwise. Only the first launch turns it on: later, off means off.
    /// Runs from Xcode don't count: they would have macOS open a build product at login.
    func enableOnFirstLaunch(defaults: UserDefaults = .standard) {
        let key = "loginItem.wasOffered"
        guard !Self.isBeingDebugged, !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        set(true)
    }

    private static var isBeingDebugged: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return false }
        return info.kp_proc.p_flag & P_TRACED != 0
    }

    func refresh() { status = SMAppService.mainApp.status }

    private func set(_ isEnabled: Bool) {
        do {
            if isEnabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        refresh()
    }
}
