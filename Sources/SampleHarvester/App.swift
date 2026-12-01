import AppKit
import SwiftUI

/// Quit when the window closes, so a scan still running can't update a window that's gone.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SampleHarvesterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = HarvestModel()

    var body: some Scene {
        WindowGroup("Sample Harvester") {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Folders or Files…") { model.chooseSources() }
                    .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}
