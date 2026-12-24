//
//  TypingCatcher.swift
//  Specula
//
//  Notices keys typed anywhere in the applet, whatever has the focus, so that typing starts a search.
//

import AppKit
import SwiftUI

struct TypingCatcher: NSViewRepresentable {
    /// Text typed while no text field had the focus.
    let onText: (String) -> Void
    /// Returns whether there was anything to cancel; if not, Escape does what it usually does.
    let onEscape: () -> Bool

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onText = onText
        view.onEscape = onEscape
    }

    final class CatcherView: NSView {
        var onText: ((String) -> Void)?
        var onEscape: (() -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { stop() }
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window else { return false }
            if event.keyCode == 53 { return onEscape?() ?? false }
            guard !(window.firstResponder is NSText),
                  event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
                  let text = event.characters, text.contains(where: \.isLetter) else { return false }
            onText?(text)
            return true
        }
    }
}
