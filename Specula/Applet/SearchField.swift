//
//  SearchField.swift
//  Specula
//

import AppKit
import SwiftUI

struct SearchField: View {
    @Binding var query: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            EagerTextField(text: $query, prompt: String(localized: "Search apps"))
            Button("Close search", systemImage: "xmark.circle.fill", action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(.primary.opacity(0.08), in: .rect(cornerRadius: 8, style: .continuous))
    }
}

/// A text field that takes the keyboard as soon as it is in a window, with the cursor at the end.
/// SwiftUI's own way of asking for the focus fails now and then when a button has it and the field
/// appears in an animation.
private struct EagerTextField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.placeholderString = prompt
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.lineBreakMode = .byTruncatingHead
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Not in the middle of SwiftUI's update.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, window.makeFirstResponder(self) else { return }
                currentEditor()?.selectedRange = NSRange(location: stringValue.utf16.count, length: 0)
            }
        }
    }
}

struct SearchButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { GraphButtonLabel(symbol: "magnifyingglass") }
            .buttonStyle(.plain)
            .accessibilityLabel("Search apps")
    }
}
