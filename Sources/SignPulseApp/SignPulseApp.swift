import AppKit
import SwiftUI

final class SignPulseAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate menu bar icons if user launches the app while already running.
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApplication.shared.terminate(nil)
                return
            }
        }
        NSApplication.shared.setActivationPolicy(.accessory)
    }
}

@main
struct SignPulseApp: App {
    @NSApplicationDelegateAdaptor(SignPulseAppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverDashboardView(model: model)
        } label: {
            MenuBarIconView(model: model)
        }
        .menuBarExtraStyle(.window)

        Window("配置 iOS 项目", id: "app-editor") {
            AddOrEditAppWindowView(model: model)
        }
        .windowResizability(.contentSize)

        Window("SignPulse 控制台", id: "settings-logs") {
            SettingsAndLogsWindowView(model: model)
        }
        .windowResizability(.contentSize)
    }
}
