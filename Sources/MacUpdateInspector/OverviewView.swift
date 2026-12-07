import AppKit
import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var store: InventoryStore
    @Binding var selection: SidebarItem?

    private var userApps: [AppInfo] { store.apps.filter { $0.source != .system } }
    private var signatureIssues: [AppInfo] { userApps.filter { $0.signature.needsAttention } }
    private var intelOnly: [AppInfo] { store.isAppleSiliconMac ? userApps.filter { $0.arch == .intel } : [] }

    var body: some View {
        if store.lastScan == nil && !store.isScanning {
            EmptyStateView(symbol: "magnifyingglass",
                           title: "No scan yet",
                           message: "Press ⌘R to read the apps and packages installed on this Mac. Nothing is changed.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(headline).font(.largeTitle.bold())
                        Text("A read of the software installed on this Mac.")
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                        StatCard(title: "Installed apps", value: "\(userApps.count)",
                                 detail: "\(store.apps.count - userApps.count) built into macOS",
                                 symbol: "square.grid.2x2", tint: .blue)
                        StatCard(title: "Updates available", value: "\(store.updates.count)",
                                 detail: store.isCheckingUpdates ? "Checking…" : "Across all sources",
                                 symbol: "arrow.down.circle", tint: store.updates.isEmpty ? .green : .orange)
                        StatCard(title: "Signature issues", value: "\(signatureIssues.count)",
                                 detail: "Unsigned or broken signatures",
                                 symbol: "checkmark.seal", tint: signatureIssues.isEmpty ? .green : .orange)
                        StatCard(title: "Homebrew packages", value: store.brewAvailable ? "\(store.packages.count)" : "—",
                                 detail: store.brewAvailable ? "Formulae and casks" : "Homebrew not installed",
                                 symbol: "mug", tint: .brown)
                    }

                    GroupBox {
                        if store.updates.isEmpty {
                            Text(store.isCheckingUpdates ? "Checking for updates…" : "Everything is up to date.")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(6)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(store.updates.prefix(6)) { item in
                                    UpdateRow(item: item)
                                    if item.id != store.updates.prefix(6).last?.id { Divider() }
                                }
                                if store.updates.count > 6 {
                                    Button("Show all \(store.updates.count) updates") { selection = .updates }
                                        .buttonStyle(.link)
                                        .padding(.top, 8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(4)
                        }
                    } label: {
                        Label("Updates", systemImage: "arrow.down.circle")
                    }

                    if !signatureIssues.isEmpty || !intelOnly.isEmpty {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(signatureIssues) { app in
                                    attentionRow(app, note: app.signature.label)
                                }
                                ForEach(intelOnly) { app in
                                    attentionRow(app, note: "Intel only — runs under Rosetta")
                                }
                            }
                            .padding(4)
                        } label: {
                            Label("Worth a look", systemImage: "exclamationmark.triangle")
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 1000, alignment: .leading)
            }
        }
    }

    private var headline: String {
        if store.isScanning { return "Scanning your Mac…" }
        if store.updates.isEmpty && signatureIssues.isEmpty { return "Your software is in good shape." }
        return "\(store.updates.count) update\(store.updates.count == 1 ? "" : "s") waiting."
    }

    private func attentionRow(_ app: AppInfo, note: String) -> some View {
        HStack(spacing: 10) {
            AppIcon(path: app.path, size: 22)
            Text(app.name)
            Spacer()
            Text(note).foregroundStyle(.secondary).font(.callout)
        }
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let detail: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}
