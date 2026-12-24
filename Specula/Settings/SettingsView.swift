//
//  SettingsView.swift
//  Specula
//

import SpeculaCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let preferences: Preferences
    let loginItem: LoginItem

    /// Set on each tab, or the window takes the tab's name. On the `TabView` it has no effect.
    private static let title = Text(verbatim: "Specula")

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings(preferences: preferences, loginItem: loginItem)
                    .navigationTitle(Self.title)
            }
            Tab("Menu Bar", systemImage: "menubar.rectangle") {
                MenuBarSettings(model: model, preferences: preferences)
                    .navigationTitle(Self.title)
            }
            Tab("Applet", systemImage: "rectangle.portrait.topthird.inset.filled") {
                AppletSettings(preferences: preferences)
                    .navigationTitle(Self.title)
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
                Text("Drag to reorder. With no figures, Specula will show its own icon.")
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
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
#Preview {
    let preferences = Preferences(defaults: UserDefaults(suiteName: "preview")!)
    SettingsView(model: .sample(preferences: preferences), preferences: preferences, loginItem: LoginItem())
}
#endif
