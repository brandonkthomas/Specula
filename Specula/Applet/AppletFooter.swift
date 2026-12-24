//
//  AppletFooter.swift
//  Specula
//

import SwiftUI

struct AppletFooter: View {
    @Environment(\.openSettings) private var openSettings
    /// The button under the pointer. Its name takes the place of the app's.
    @State private var hovered: FooterItem?

    var body: some View {
        HStack(spacing: 2) {
            Group {
                if let hovered {
                    Text(hovered.title)
                } else {
                    Text("Specula \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")",
                         comment: "App name and version number")
                        .foregroundStyle(.secondary)
                }
            }
            .fontWeight(.semibold)
            .lineLimit(1)
            Spacer()
            FooterButton(item: .settings, hovered: $hovered) {
                // An app without a Dock icon isn't brought forward by itself.
                NSApp.activate()
                openSettings()
            }
            .keyboardShortcut(",")
            FooterButton(item: .quit, hovered: $hovered) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(.leading, 8)
    }
}

private enum FooterItem {
    case settings, quit

    var title: LocalizedStringResource {
        switch self {
        case .settings: "Settings…"
        case .quit: "Quit Specula"
        }
    }

    var symbol: String {
        switch self {
        case .settings: "slider.horizontal.3"
        case .quit: "power"
        }
    }
}

private struct FooterButton: View {
    let item: FooterItem
    @Binding var hovered: FooterItem?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: item.symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.primary.opacity(hovered == item ? 0.12 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isInside in
            if isInside { hovered = item } else if hovered == item { hovered = nil }
        }
        .accessibilityLabel(Text(item.title))
    }
}
