import AppKit
import SwiftUI

enum SidebarItem: String, CaseIterable, Hashable {
    case overview = "Overview"
    case applications = "Applications"
    case updates = "Updates"
    case homebrew = "Homebrew"

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .applications: return "square.grid.2x2"
        case .updates: return "arrow.down.circle"
        case .homebrew: return "mug"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: InventoryStore
    @AppStorage("scanOnLaunch") private var scanOnLaunch = true
    @State private var selection: SidebarItem? = .overview

    var body: some View {
        VStack(spacing: 0) {
            splitView
            Divider()
            licenseFooter
        }
    }

    private var licenseFooter: some View {
        Text("MIT License • © 2026 Ahmad Farid Abbas")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
    }

    private var splitView: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Inspector") {
                    ForEach(SidebarItem.allCases, id: \.self) { item in
                        Label(item.rawValue, systemImage: item.symbol)
                            .badge(item == .updates ? store.updates.count : 0)
                            .tag(item)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { statusFooter }
        } detail: {
            switch selection ?? .overview {
            case .overview: OverviewView(selection: $selection)
            case .applications: ApplicationsView()
            case .updates: UpdatesView()
            case .homebrew: HomebrewView()
            }
        }
        .toolbar {
            ToolbarItemGroup {
                if store.isScanning || store.isCheckingUpdates {
                    ProgressView().controlSize(.small)
                }
                Button {
                    Task { await store.scan() }
                } label: {
                    Label("Scan", systemImage: "arrow.clockwise")
                }
                .help("Scan this Mac (⌘R)")
                .disabled(store.isScanning)
            }
        }
        .task {
            if scanOnLaunch && store.lastScan == nil { await store.scan() }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.lastError != nil },
            set: { if !$0 { store.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lastError ?? "")
        }
    }

    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.isScanning ? Color.orange : (store.lastScan == nil ? Color.secondary : Color.green))
                    .frame(width: 7, height: 7)
                Text(store.isScanning ? "Scanning…" : "\(store.apps.count) apps · \(store.packages.count) packages")
                    .font(.caption)
            }
            Text(store.lastScan.map { "Last scan \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not scanned yet")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}

// MARK: - Shared pieces

struct AppIcon: View {
    let path: String
    var size: CGFloat = 20

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

struct SignatureBadge: View {
    let status: SignatureStatus

    var body: some View {
        Label(status.label, systemImage: status.symbol)
            .foregroundStyle(status.needsAttention ? Color.orange : (status == .unchecked ? Color.secondary : Color.green))
            .lineLimit(1)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.bold())
                Text(subtitle).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
