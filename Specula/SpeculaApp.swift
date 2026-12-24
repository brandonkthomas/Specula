//
//  SpeculaApp.swift
//  Specula
//

import SwiftUI

@main
struct SpeculaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(model: appDelegate.model, preferences: appDelegate.preferences, loginItem: appDelegate.loginItem)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences = Preferences()
    let loginItem = LoginItem()
    private(set) lazy var model = AppModel(preferences: preferences)
    private var statusItemController: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Previews launch the app too; they bring their own figures.
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        loginItem.enableOnFirstLaunch()
        model.start()
        statusItemController = StatusItemController(model: model, preferences: preferences)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
