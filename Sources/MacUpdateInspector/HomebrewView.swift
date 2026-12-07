import SwiftUI

struct HomebrewView: View {
    @EnvironmentObject private var store: InventoryStore
    @State private var search = ""
    @State private var outdatedOnly = false
    @State private var hideDependencies = true
    @State private var sortOrder = [KeyPathComparator(\BrewPackage.name)]

    private var rows: [BrewPackage] {
        store.packages.filter { pkg in
            (!outdatedOnly || pkg.isOutdated)
                && (!hideDependencies || pkg.onRequest)
                && (search.isEmpty
                    || pkg.name.localizedCaseInsensitiveContains(search)
                    || pkg.summary.localizedCaseInsensitiveContains(search))
        }
        .sorted(using: sortOrder)
    }

    var body: some View {
        if !store.brewAvailable {
            EmptyStateView(
                symbol: "mug",
                title: "Homebrew not found",
                message: "Inspector looks for brew in /opt/homebrew and /usr/local. Install it from brew.sh, then scan again."
            )
        } else {
            VStack(spacing: 0) {
                PageHeader(title: "Homebrew",
                           subtitle: "\(store.packages.filter(\.isOutdated).count) outdated of \(store.packages.count) installed") {
                    HStack(spacing: 12) {
                        Toggle("Outdated only", isOn: $outdatedOnly)
                        Toggle("Hide dependencies", isOn: $hideDependencies)
                        if store.busy.contains("brew-update") {
                            ProgressView().controlSize(.small)
                        }
                        Button("Refresh Index") { Task { await store.refreshHomebrewIndex() } }
                            .help("Runs brew update so new releases show up")
                            .disabled(store.busy.contains("brew-update"))
                    }
                }
                Divider()
                Table(rows, sortOrder: $sortOrder) {
                    TableColumn("Package", value: \.name) { pkg in
                        Text(pkg.name).fontWeight(.medium)
                    }
                    .width(min: 120, ideal: 170)
                    TableColumn("Installed", value: \.version) { pkg in
                        Text(pkg.version).monospacedDigit()
                    }
                    .width(min: 70, ideal: 100)
                    TableColumn("Latest") { pkg in
                        if let latest = pkg.latest {
                            Text(latest).foregroundStyle(.orange).monospacedDigit()
                        } else {
                            Text("Current").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 70, ideal: 100)
                    TableColumn("Kind", value: \.kindLabel)
                        .width(min: 70, ideal: 90)
                    TableColumn("Description", value: \.summary) { pkg in
                        Text(pkg.summary).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .searchable(text: $search, prompt: "Search packages")
        }
    }
}
