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
                    MetricPicker(items: metrics.map { MetricPicker.Item(metric: $0, value: $0.value(in: snapshot) ?? "–") },
                                 selected: metric) { preferences.selectedMetric = $0 }
                }
                MetricCard(metric: metric, snapshot: snapshot, recent: model.recent,
                           appCount: preferences.appCount, includesSystem: preferences.showsSystem,
                           graphScale: preferences.graphScale, temperatureUnit: preferences.temperatureUnit,
                           range: $preferences.graphRange, quit: model.quit)
            }
            if preferences.showsAlerts {
                AlertsCard(alerts: model.alerts, now: snapshot.date)
            }
            let tiles = preferences.appletTiles.visible
            if !tiles.isEmpty {
                TileGrid(tiles: tiles.map {
                    TileGrid.Item(tile: $0, content: $0.content(in: snapshot, temperatureUnit: preferences.temperatureUnit),
                                  opensTab: metrics.contains($0.metric))
                }) { preferences.selectedMetric = $0 }
            }
            AppletFooter()
        }
        .padding(8)
        .frame(width: Self.width)
        .onAppear { model.setAppletOpen(true) }
        .onDisappear { model.setAppletOpen(false) }
    }
}

#if DEBUG
#Preview {
    let preferences = Preferences(defaults: UserDefaults(suiteName: "preview")!)
    AppletView(model: .sample(preferences: preferences), preferences: preferences)
}
#endif
