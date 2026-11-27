import AppKit
import SwiftUI

@main
struct SampleHarvesterApp: App {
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
