//
//  AppletPanel.swift
//  Specula
//
//  The window the applet is drawn in. It reaches from the menu bar to the bottom of the screen and is
//  transparent but for the applet at its top: a window that changed its size along with the applet
//  would lag behind the animation inside it. Clicks go through where nothing is drawn.
//

import AppKit
import SwiftUI

final class AppletPanel: NSPanel {
    /// Escape, when nothing in the applet had a use for it.
    private let onCancel: () -> Void

    init(frame: NSRect, content: some View, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = NSHostingView(rootView: AppletWindow { content })
        // The size is the panel's, whatever the applet needs.
        view.sizingOptions = []
        contentView = view
        setFrame(frame, display: false)
    }

    /// Borderless windows can't by default; without it there is no typing.
    override var canBecomeKey: Bool { true }

    /// Shortcuts come first: a text field with the focus would keep them to itself.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.contains(.command), performKeyEquivalent(with: event) { return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel() }
}

/// The applet on the surface of a menu, at the top of the panel.
private struct AppletWindow<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The height of the surface, which follows that of the content. SwiftUI animates what it draws itself
    /// when a view changes size, but a native view like the material jumps, unless its size is animated.
    @State private var height: CGFloat?

    private static var cornerRadius: CGFloat { 20 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        // The content is offered the whole panel, so that it can tell how much room there is; it takes what it needs.
        Color.clear
            .overlay(alignment: .top) {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                        withAnimation(height == nil || reduceMotion ? nil : .unfold) { height = newHeight }
                    }
                    .background(alignment: .top) {
                        MenuMaterial(cornerRadius: Self.cornerRadius)
                            .frame(height: height)
                    }
                    .overlay(alignment: .top) {
                        shape.strokeBorder(.primary.opacity(0.15))
                            .frame(height: height)
                            .allowsHitTesting(false)
                    }
                    .mask(alignment: .top) { shape.frame(height: height) }
            }
            .ignoresSafeArea()
    }
}

/// Blurs what is behind the window, which SwiftUI's own materials don't.
private struct MenuMaterial: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = MaterialView()
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.mask(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    /// A rounded square that stretches in the middle.
    private static func mask(cornerRadius: CGFloat) -> NSImage {
        let side = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }

    private final class MaterialView: NSVisualEffectView {
        /// The window's shadow follows the shape of what it shows, but only looks when told to.
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            window?.invalidateShadow()
        }
    }
}
