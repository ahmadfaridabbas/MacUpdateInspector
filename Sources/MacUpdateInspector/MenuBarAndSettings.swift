import AppKit
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var store: InventoryStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if store.isScanning {
            Text("Scanning…")
        } else if store.lastScan == nil {
            Text("Not scanned yet")
        } else if store.updates.isEmpty {
            Text("Everything is up to date")
        } else {
            Text("\(store.updates.count) update\(store.updates.count == 1 ? "" : "s") available")
            ForEach(store.updates.prefix(8)) { item in
                Button("\(item.name)   \(item.current) → \(item.latest)") { showMainWindow() }
            }
            if store.updates.count > 8 {
                Text("and \(store.updates.count - 8) more…")
            }
        }

        Divider()
        Button("Scan Now") { Task { await store.scan() } }
            .keyboardShortcut("r")
        Button("Open MacUpdate Inspector") { showMainWindow() }
            .keyboardShortcut("o")
        Divider()
        Button("Quit") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Menu bar icon. When updates exist it adds a small dot in the corner. The image is a
/// template, so macOS draws it in the normal menu bar color (no red, no number).
enum MenuBarIcon {
    static func image(hasUpdates: Bool) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: "arrow.down.circle",
                                   accessibilityDescription: "MacUpdate Inspector")?
            .withSymbolConfiguration(config) else {
            return NSImage()
        }
        guard hasUpdates else {
            symbol.isTemplate = true
            return symbol
        }

        let dot: CGFloat = 6
        let gap: CGFloat = 1.5
        let size = NSSize(width: symbol.size.width + 2, height: symbol.size.height + 1)
        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(in: NSRect(origin: .zero, size: symbol.size))
            let dotRect = NSRect(x: size.width - dot, y: size.height - dot, width: dot, height: dot)
            // Cut a thin gap around the dot so it reads as separate from the circle.
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dotRect.insetBy(dx: -gap, dy: -gap)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MacUpdate Inspector, updates available"
        return image
    }
}

struct SettingsView: View {
    @AppStorage("showSystemApps") private var showSystemApps = false
    @AppStorage("scanOnLaunch") private var scanOnLaunch = true

    var body: some View {
        Form {
            Toggle("Scan when Inspector opens", isOn: $scanOnLaunch)
            Toggle("Show built-in macOS apps in Applications", isOn: $showSystemApps)
            Section {
                Text("Inspector reads app bundles, code signatures and Homebrew's package list. It only changes your Mac when you press Upgrade on a Homebrew package. Update checks contact the App Store and each app's own update feed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .padding()
    }
}
