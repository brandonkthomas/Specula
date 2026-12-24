//
//  Card.swift
//  Specula
//
//  The look and the motion the parts of the applet share.
//

import SwiftUI

/// The rounded, outlined surface everything in the applet sits on.
struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat
    var isHighlighted: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(.primary.opacity(isHighlighted ? 0.12 : 0.06), in: shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.primary.opacity(0.08), .primary.opacity(0.16)], startPoint: .top, endPoint: .bottom))
            }
    }
}

/// A card that lights up under the pointer: at once, like a menu item.
private struct HoverCard: ViewModifier {
    var cornerRadius: CGFloat
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .modifier(CardBackground(cornerRadius: cornerRadius, isHighlighted: isHovered))
            .onHover { isHovered = $0 }
    }
}

extension View {
    func card(cornerRadius: CGFloat = 14, isHighlighted: Bool = false) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius, isHighlighted: isHighlighted))
    }

    func hoverCard(cornerRadius: CGFloat = 14) -> some View { modifier(HoverCard(cornerRadius: cornerRadius)) }
}

extension Animation {
    /// For everything that folds and unfolds in the applet.
    static let unfold = Animation.easeOut(duration: 0.2)
}
