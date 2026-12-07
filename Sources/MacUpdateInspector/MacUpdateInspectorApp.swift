import AppKit
import SwiftUI

@main
struct MacUpdateInspectorApp: App {
    @StateObject private var store = InventoryStore()

    init() {
        // Lets `swift run` show a normal Dock app even without an .app bundle.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("MacUpdate Inspector", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 920, minHeight: 580)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Now") { Task { await store.scan() } }
                    .keyboardShortcut("r")
                Button("Check for Updates") { Task { await store.checkUpdates() } }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarView().environmentObject(store)
        } label: {
            Image(nsImage: MenuBarIcon.image(hasUpdates: !store.updates.isEmpty))
        }

        Settings {
            SettingsView()
        }
    }
}
