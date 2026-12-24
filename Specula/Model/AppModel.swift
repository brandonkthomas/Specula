//
//  AppModel.swift
//  Specula
//
//  Connects SpeculaCore to the views.
//

import Foundation
import Observation
import SpeculaCore

@Observable
final class AppModel {
    private(set) var snapshot = SystemSnapshot()
    private(set) var recent = RecentHistory()
    /// Newest first.
    private(set) var alerts: [AppAlert] = []

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var services: Services?

    private struct Services {
        let monitor: Monitor
        let history: HistoryStore
        let sessions: SessionLog
    }

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Shows fixed figures instead of live ones, for previews.
    init(preferences: Preferences, snapshot: SystemSnapshot, recent: RecentHistory) {
        self.preferences = preferences
        self.snapshot = snapshot
        self.recent = recent
    }

    func start() {
        guard services == nil else { return }
        let history = HistoryStore(url: HistoryStore.defaultURL)
        let sessions = SessionLog()
        sessions.begin()
        sessions.recordTerminationSignals()
        let engine = AlertEngine { [weak self] alert in
            Task { @MainActor in self?.receive(alert) }
        }
        let monitor = Monitor(
            interactiveInterval: preferences.updateInterval.seconds,
            consumers: [{ history.record($0) }, { engine.evaluate($0) }, { _ in sessions.heartbeat() }])
        monitor.observe { [weak self, unowned monitor] snapshot in
            self?.snapshot = snapshot
            self?.recent = monitor.recent
        }
        services = Services(monitor: monitor, history: history, sessions: sessions)
        monitor.start()
    }

    func stop() {
        guard let services else { return }
        services.monitor.stop()
        services.history.flush()
        services.sessions.end("quit")
        self.services = nil
    }

    /// Samples faster while the applet is open.
    func setAppletOpen(_ isOpen: Bool) {
        services?.monitor.interactiveInterval = preferences.updateInterval.seconds
        services?.monitor.setInteractive(isOpen, reason: "applet")
    }

    private func receive(_ alert: AppAlert) {
        alerts.insert(alert, at: 0)
        if alerts.count > 20 { alerts.removeLast() }
    }
}
