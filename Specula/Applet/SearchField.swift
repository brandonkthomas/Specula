//
//  SearchField.swift
//  Specula
//

import SwiftUI

struct SearchField: View {
    @Binding var query: String
    let close: () -> Void

    @FocusState private var isFocused: Bool
    @State private var selection: TextSelection?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search apps", text: $query, selection: $selection)
                .textFieldStyle(.plain)
                .focused($isFocused)
            Button("Close search", systemImage: "xmark.circle.fill", action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(.primary.opacity(0.08), in: .rect(cornerRadius: 8, style: .continuous))
        .onAppear { isFocused = true }
        .onChange(of: isFocused) {
            // Taking the focus selects everything; the next letter would replace the one that started the search.
            if isFocused { selection = TextSelection(insertionPoint: query.endIndex) }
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
