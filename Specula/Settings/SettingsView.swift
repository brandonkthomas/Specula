//
//  SettingsView.swift
//  Specula
//

import SpeculaCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let preferences: Preferences

    var body: some View {
        TabView {
            Tab("Menu Bar", systemImage: "menubar.rectangle") {
                MenuBarSettings(model: model, preferences: preferences)
            }
            Tab("Applet", systemImage: "rectangle.portrait.topthird.inset.filled") {
                AppletSettings(preferences: preferences)
            }
        }
        .frame(width: 440)
    }
}

private struct MenuBarSettings: View {
    let model: AppModel
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                MenuBarPreview(model: model, preferences: preferences)
            }
            Section {
                ArrangementList(arrangement: $preferences.menuBarModules, title: \.title, symbol: \.symbol) { module in
                    Picker(selection: $preferences[styleOf: module]) {
                        ForEach(module.styles) { Text($0.title).tag($0) }
                    } label: {
                        Text("Style of \(String(localized: module.title))")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!preferences.menuBarModules[isVisible: module])
                }
            } header: {
                Text("Figures")
            } footer: {
                Text("Drag to change the order. With everything off, Specula shows its own icon.")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MenuBarPreview: View {
    let model: AppModel
    let preferences: Preferences

    var body: some View {
        let items = MenuBarItem.items(for: preferences, snapshot: model.snapshot, recent: model.recent)
        Group {
            if items.isEmpty {
                Image(systemName: "binoculars.fill")
            } else {
                MenuBarFigures(items: items)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .accessibilityLabel("Preview of the menu bar item")
    }
}

private struct AppletSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section("Metrics") {
                ArrangementList(arrangement: $preferences.appletMetrics, title: \.title, symbol: \.symbol) { _ in EmptyView() }
            }
            Section("Tiles") {
                ArrangementList(arrangement: $preferences.appletTiles, title: \.title, symbol: \.symbol) { _ in EmptyView() }
            }
            Section {
                Picker("Top apps", selection: $preferences.appCount) {
                    ForEach(Preferences.appCounts, id: \.self) { Text($0, format: .number).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Include macOS", isOn: $preferences.showsSystem)
                Toggle("Show recent alerts", isOn: $preferences.showsAlerts)
                Picker("Temperature", selection: $preferences.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases) { Text($0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Update every", selection: $preferences.updateInterval) {
                    ForEach(UpdateInterval.allCases) { interval in
                        Text(Duration.seconds(interval.rawValue), format: .units(allowed: [.seconds], width: .wide)).tag(interval)
                    }
                }
            } footer: {
                Text("While the applet is closed, the menu bar updates every 5 seconds to save energy.")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Switches in an order the user can change by dragging.
private struct ArrangementList<Item: RawRepresentable & CaseIterable & Hashable & Identifiable, Accessory: View>: View where Item.RawValue == String {
    @Binding var arrangement: Arrangement<Item>
    let title: (Item) -> LocalizedStringResource
    let symbol: (Item) -> String
    @ViewBuilder let accessory: (Item) -> Accessory

    var body: some View {
        List {
            ForEach(arrangement.order) { item in
                HStack {
                    Toggle(isOn: $arrangement[isVisible: item]) {
                        Label { Text(title(item)) } icon: { Image(systemName: symbol(item)).frame(width: 20) }
                    }
                    Spacer()
                    accessory(item)
                }
            }
            .onMove { arrangement.move(from: $0, to: $1) }
        }
    }
}

#if DEBUG
#Preview {
    let preferences = Preferences(defaults: UserDefaults(suiteName: "preview")!)
    SettingsView(model: .sample(preferences: preferences), preferences: preferences)
}
#endif
