import AppKit
import SwiftUI

struct ApplicationsView: View {
    @EnvironmentObject private var store: InventoryStore
    @AppStorage("showSystemApps") private var showSystemApps = false
    @State private var search = ""
    @State private var source: AppSource?
    @State private var selection: AppInfo.ID?
    @State private var sortOrder = [KeyPathComparator(\AppInfo.name)]

    private var rows: [AppInfo] {
        store.apps.filter { app in
            (showSystemApps || app.source != .system)
                && (source == nil || app.source == source)
                && (search.isEmpty
                    || app.name.localizedCaseInsensitiveContains(search)
                    || app.bundleID.localizedCaseInsensitiveContains(search))
        }
        .sorted(using: sortOrder)
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Picker("Source", selection: $source) {
                        Text("All sources").tag(AppSource?.none)
                        Divider()
                        ForEach(AppSource.allCases) { s in
                            Label(s.rawValue, systemImage: s.symbol).tag(AppSource?.some(s))
                        }
                    }
                    .frame(width: 220)
                    Toggle("Include macOS apps", isOn: $showSystemApps)
                    Spacer()
                    Text("\(rows.count) apps").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Table(rows, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name) { app in
                        HStack(spacing: 8) {
                            AppIcon(path: app.path, size: 18)
                            Text(app.name)
                        }
                    }
                    .width(min: 160, ideal: 220)
                    TableColumn("Version", value: \.version) { app in
                        Text(app.version).monospacedDigit()
                    }
                    .width(min: 70, ideal: 90)
                    TableColumn("Source", value: \.source.rawValue)
                        .width(min: 80, ideal: 110)
                    TableColumn("Architecture", value: \.arch.rawValue)
                        .width(min: 80, ideal: 100)
                    TableColumn("Signature") { app in
                        SignatureBadge(status: app.signature)
                    }
                    .width(min: 120, ideal: 170)
                    TableColumn("Update") { app in
                        if let update = store.update(for: app) {
                            Text(update.latest).foregroundStyle(.orange).monospacedDigit()
                        } else {
                            Text("—").foregroundStyle(.tertiary)
                        }
                    }
                    .width(min: 60, ideal: 80)
                }
            }
            .frame(minWidth: 560)

            if let id = selection, let app = store.apps.first(where: { $0.id == id }) {
                AppDetailView(app: app)
                    .frame(minWidth: 290, idealWidth: 330, maxWidth: 440)
            }
        }
        .searchable(text: $search, prompt: "Search apps or bundle IDs")
        .overlay {
            if store.apps.isEmpty && !store.isScanning {
                EmptyStateView(symbol: "square.grid.2x2", title: "No apps yet",
                               message: "Run a scan (⌘R) to list the applications on this Mac.")
            }
        }
    }
}

struct AppDetailView: View {
    @EnvironmentObject private var store: InventoryStore
    let app: AppInfo
    @State private var size: Int64?
    // Keyed by app ID: this view is reused when the selection changes, so a
    // full verification must only show on the app it was started for.
    @State private var deepResult: (id: AppInfo.ID, status: SignatureStatus)?
    @State private var verifyingID: AppInfo.ID?

    private var deepSignature: SignatureStatus? {
        deepResult?.id == app.id ? deepResult?.status : nil
    }

    private var verifying: Bool { verifyingID == app.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    AppIcon(path: app.path, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title3.bold())
                        Text(app.bundleID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }

                if let update = store.update(for: app) {
                    Label("Update available: \(update.latest) (\(update.channel.rawValue))",
                          systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(.orange)
                }

                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                    row("Version", versionText)
                    row("Source", app.caskName.map { "Homebrew cask “\($0)”" } ?? app.source.rawValue)
                    row("Architecture", app.arch.rawValue)
                    GridRow {
                        Text("Signature").foregroundStyle(.secondary)
                        SignatureBadge(status: deepSignature ?? app.signature)
                    }
                    row("Minimum macOS", app.minimumOS ?? "—")
                    row("Size", size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Calculating…")
                    row("Modified", app.modified?.formatted(date: .abbreviated, time: .omitted) ?? "—")
                    row("Update feed", app.feedURL?.host ?? "None")
                    row("Location", app.path)
                }

                HStack {
                    Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: app.path)) }
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                    }
                }

                Button {
                    verifySignature()
                } label: {
                    if verifying {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Verifying every file…") }
                    } else {
                        Text(deepSignature == nil ? "Verify signature fully" : "Verified fully")
                    }
                }
                .disabled(verifying || deepSignature != nil)
                .help("Checks every file in the app against its signature. Can take a while for large apps.")
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: app.id) {
            size = nil
            let path = app.path
            size = await Task.detached(priority: .utility) { AppScanner.size(ofPath: path) }.value
        }
    }

    private var versionText: String {
        if app.build.isEmpty || app.build == app.version { return app.version }
        return "\(app.version) (build \(app.build))"
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).lineLimit(3)
        }
    }

    private func verifySignature() {
        let id = app.id
        verifyingID = id
        let url = URL(fileURLWithPath: app.path)
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                AppScanner.signature(of: url, deep: true)
            }.value
            deepResult = (id, result)
            if verifyingID == id { verifyingID = nil }
        }
    }
}
