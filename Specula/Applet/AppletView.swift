//
//  AppletView.swift
//  Specula
//
//  The window under the menu bar item.
//

import SpeculaCore
import SwiftUI

struct AppletView: View {
    let model: AppModel
    @Bindable var preferences: Preferences

    static let width: CGFloat = 300

    var body: some View {
        let snapshot = model.snapshot
        let metrics = preferences.appletMetrics.visible
        // The metric looked at last may have been switched off since.
        let metric = metrics.contains(preferences.selectedMetric) ? preferences.selectedMetric : metrics.first

        VStack(spacing: 8) {
            if let metric {
                if metrics.count > 1 {
                    MetricPicker(metrics: metrics, selected: metric) { preferences.selectedMetric = $0 }
                }
                MetricCard(
                    metric: metric,
                    status: metric.systemStatus(in: snapshot),
                    value: metric.value(in: snapshot),
                    detail: metric.detail(in: snapshot),
                    graph: metric.graph(from: model.recent, endingAt: snapshot.date),
                    appStatus: metric.appStatus(in: snapshot),
                    apps: AppRow.Content.top(preferences.appCount, by: metric, in: snapshot, includingSystem: preferences.showsSystem),
                    appCount: preferences.appCount)
            }
            if preferences.showsAlerts {
                AlertsCard(alerts: model.alerts)
            }
            TileGrid(tiles: preferences.appletTiles.visible.map { TileGrid.Item(tile: $0, content: $0.content(in: snapshot)) })
            AppletFooter()
        }
        .padding(8)
        .frame(width: Self.width)
        .onAppear { model.setAppletOpen(true) }
        .onDisappear { model.setAppletOpen(false) }
    }
}

private struct AppletFooter: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 12) {
            Text("Specula \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")",
                 comment: "App name and version number")
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Settings", systemImage: "slider.horizontal.3") {
                // An app without a Dock icon isn't brought forward by itself.
                NSApp.activate()
                openSettings()
            }
            .keyboardShortcut(",")
            Button("Quit Specula", systemImage: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .imageScale(.large)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

/// The rounded, outlined surface everything in the applet sits on.
struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(.primary.opacity(0.06), in: shape)
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.primary.opacity(0.08), .primary.opacity(0.16)], startPoint: .top, endPoint: .bottom))
            }
    }
}

extension View {
    func card(cornerRadius: CGFloat = 14) -> some View { modifier(CardBackground(cornerRadius: cornerRadius)) }
}

#if DEBUG
#Preview {
    let preferences = Preferences(defaults: UserDefaults(suiteName: "preview")!)
    AppletView(model: .sample(preferences: preferences), preferences: preferences)
}
#endif
