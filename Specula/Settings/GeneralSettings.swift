//
//  GeneralSettings.swift
//  Specula
//

import ServiceManagement
import SwiftUI

struct GeneralSettings: View {
    @Bindable var preferences: Preferences
    @Bindable var loginItem: LoginItem

    var body: some View {
        VStack(spacing: 0) {
            AppHeader()
            Form {
                Section {
                    Toggle("Launch at login", isOn: $loginItem.isEnabled)
                } footer: {
                    if loginItem.status == .requiresApproval {
                        HStack {
                            Text("Turned off in System Settings.")
                            Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                                .buttonStyle(.link)
                        }
                    } else if let problem = loginItem.problem {
                        Text(problem)
                    }
                }
                Section {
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
                    Text("While closed, the menu bar updates every 5 seconds.")
                }
                Section {
                    Picker("Graph maximum", selection: $preferences.graphScale) {
                        ForEach(GraphScale.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("Applies to CPU and GPU. Memory is always out of 100%.")
                }
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
        }
        // It may have been changed in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in loginItem.refresh() }
        .onAppear { loginItem.refresh() }
    }
}

private struct AppHeader: View {
    var body: some View {
        VStack(spacing: 8) {
            // Exports of the app icon. `applicationIconImage` doesn't follow dark mode.
            Image(.appLogo)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack {
                Text("Specula",
                     comment: "App name")
                    .font(.title3.weight(.semibold))
                Text("v\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))",
                     comment: "Version number and build number")
                    .font(.caption)
                Text("by @brandonkthomas & Claude",
                     comment: "Authors")
                    .font(.caption)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 16)
    }

    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
    }
}
