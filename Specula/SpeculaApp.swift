//
//  SpeculaApp.swift
//  Specula
//

import SwiftUI

@main
struct SpeculaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            AppletView(model: appDelegate.model, preferences: appDelegate.preferences)
        } label: {
            MenuBarLabel(model: appDelegate.model, preferences: appDelegate.preferences)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: appDelegate.model, preferences: appDelegate.preferences)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences = Preferences()
    private(set) lazy var model = AppModel(preferences: preferences)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Previews launch the app too; they bring their own figures.
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
