//
//  StatusItemController.swift
//  Specula
//
//  The menu bar item, and the applet that opens under it.
//

import AppKit
import SwiftUI

final class StatusItemController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let preferences: Preferences
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: AppletPanel?
    private var clickMonitors: [Any] = []
    private var closedAt: TimeInterval = -.infinity
    /// What the image shows, so that it is only drawn again when a figure changes.
    private var shownItems: [MenuBarItem]?

    /// A click on the item can close the applet before the item hears of it, and must not open it again.
    private static let reopenDelay: TimeInterval = 0.15
    private static let fadeDuration: TimeInterval = 0.12
    /// Between the menu bar and the applet, and between the applet and the edge of the screen.
    private static let gap: CGFloat = 2, margin: CGFloat = 8

    init(model: AppModel, preferences: Preferences) {
        self.model = model
        self.preferences = preferences
        super.init()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        // Like a menu, which opens as soon as the button is pressed.
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        updateImage()
    }

    // MARK: - Item

    /// Runs again whenever something it read has changed.
    private func updateImage() {
        let items = withObservationTracking {
            MenuBarItem.items(for: preferences, snapshot: model.snapshot, recent: model.recent)
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateImage() }
        }
        guard items != shownItems, let button = statusItem.button else { return }
        shownItems = items
        button.image = MenuBarFigures.image(of: items, scale: button.window?.backingScaleFactor ?? 2)
        button.setAccessibilityLabel(
            items.isEmpty ? "Specula" : items.map { "\(String(localized: $0.module.title)) \($0.value)" }.formatted(.list(type: .and, width: .narrow)))
    }

    // MARK: - Applet

    @objc private func toggle() {
        let clicked = clickedMetric()
        if panel != nil {
            // Another part of the item switches to its metric; the same one closes the applet.
            if let clicked, clicked != preferences.selectedMetric { preferences.selectedMetric = clicked } else { close() }
        } else if ProcessInfo.processInfo.systemUptime - closedAt > Self.reopenDelay {
            if let clicked { preferences.selectedMetric = clicked }
            open()
        }
    }

    /// The metric of the part of the item under the pointer, if the applet shows it.
    private func clickedMetric() -> AppletMetric? {
        guard let button = statusItem.button, let window = button.window, let image = button.image, let shownItems else { return nil }
        // The event's own location isn't always in the button's window. The pointer isn't either when the
        // click is VoiceOver's.
        guard (window.frame.minX...window.frame.maxX).contains(NSEvent.mouseLocation.x) else { return nil }
        let location = button.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let x = location.x - (button.bounds.width - image.size.width) / 2
        guard let metric = MenuBarFigures.item(at: x, in: shownItems)?.module.metric else { return nil }
        return preferences.appletMetrics[isVisible: metric] ? metric : nil
    }

    private func open() {
        guard let button = statusItem.button, let anchor = button.window?.frame, let screen = button.window?.screen ?? .main else { return }
        let top = anchor.minY - Self.gap
        let x = min(max(anchor.minX, screen.frame.minX + Self.margin), screen.frame.maxX - Self.margin - AppletView.width)
        let bottom = screen.visibleFrame.minY
        let panel = AppletPanel(
            frame: NSRect(x: x, y: bottom, width: AppletView.width, height: top - bottom),
            content: AppletView(model: model, preferences: preferences),
            onCancel: { [weak self] in self?.close() })
        panel.delegate = self
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        // The button takes its highlight back when the click that is being handled ends.
        DispatchQueue.main.async { [weak self] in
            if self?.panel != nil { button.highlight(true) }
        }

        // Clicks elsewhere, whether they take the keyboard away from the applet or not.
        clickMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() },
        ].compactMap { $0 }
    }

    private func close() {
        guard let panel else { return }
        self.panel = nil
        closedAt = ProcessInfo.processInfo.systemUptime
        panel.delegate = nil
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        statusItem.button?.highlight(false)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                // Takes the views down too, so that nothing is drawn while the applet is closed.
                panel.orderOut(nil)
                panel.contentView = nil
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) { close() }
}
