import AppKit
import SwiftUI

struct UpdatesView: View {
    @EnvironmentObject private var store: InventoryStore
    @State private var confirmUpgradeAll = false
    @State private var showIssues = false

    private var brewItems: [UpdateItem] { store.updates.filter { $0.brewName != nil } }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Updates", subtitle: subtitle) {
                HStack {
                    if store.isCheckingUpdates { ProgressView().controlSize(.small) }
                    Button("Check Again") { Task { await store.checkUpdates() } }
                        .disabled(store.isCheckingUpdates)
                    Button("Upgrade All Homebrew") { confirmUpgradeAll = true }
                        .disabled(brewItems.isEmpty || !store.busy.isEmpty)
                }
            }
            Divider()

            if store.updates.isEmpty {
                EmptyStateView(
                    symbol: store.updateIssues.isEmpty ? "checkmark.seal" : "exclamationmark.triangle",
                    title: store.isCheckingUpdates ? "Checking…"
                        : (store.updateIssues.isEmpty ? "Everything is up to date" : "No updates found"),
                    message: store.updateIssues.isEmpty
                        ? "Inspector checks Homebrew, the Mac App Store and each app's own update feed."
                        : "Some apps couldn't be checked, so they may still have updates."
                )
            } else {
                List {
                    ForEach(UpdateChannel.allCases, id: \.self) { channel in
                        let items = store.updates.filter { $0.channel == channel }
                        if !items.isEmpty {
                            Section(channel.rawValue) {
                                ForEach(items) { UpdateRow(item: $0) }
                            }
                        }
                    }
                }
            }

            if !store.updateIssues.isEmpty && !store.isCheckingUpdates {
                Divider()
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(issueSummary)
                    Spacer()
                    Button("Details") { showIssues = true }
                        .popover(isPresented: $showIssues, arrowEdge: .top) { IssueList(issues: store.updateIssues) }
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .confirmationDialog("Upgrade \(brewItems.count) Homebrew package\(brewItems.count == 1 ? "" : "s")?",
                            isPresented: $confirmUpgradeAll) {
            Button("Upgrade All") { Task { await store.upgradeAllHomebrew() } }
        } message: {
            Text("This runs brew upgrade for each outdated package. Casks that need an administrator password may fail; run those in Terminal.")
        }
    }

    private var issueSummary: String {
        let n = store.updateIssues.count
        return "Couldn't check \(n) item\(n == 1 ? "" : "s")"
    }

    private var subtitle: String {
        let n = store.updates.count
        return n == 0 ? "No updates found" : "\(n) update\(n == 1 ? "" : "s") available"
    }
}

struct UpdateRow: View {
    @EnvironmentObject private var store: InventoryStore
    let item: UpdateItem

    var body: some View {
        HStack(spacing: 10) {
            if let path = item.appPath {
                AppIcon(path: path, size: 28)
            } else {
                Image(systemName: "shippingbox")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).fontWeight(.medium)
                Text("\(item.current)  →  \(item.latest)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            action
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var action: some View {
        switch item.channel {
        case .homebrewCask, .homebrewFormula:
            if store.busy.contains(item.id) {
                ProgressView().controlSize(.small)
            } else {
                Button("Upgrade") { Task { await store.upgrade(item) } }
            }
        case .appStore:
            if let link = item.link {
                Button("Open App Store") { NSWorkspace.shared.open(link) }
            }
        case .sparkle:
            HStack {
                if let path = item.appPath {
                    Button("Open App") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                        .help("Most apps offer the update themselves when opened.")
                }
                if let link = item.link {
                    Button("Download") { NSWorkspace.shared.open(link) }
                }
            }
        }
    }
}

/// Why each app or source couldn't be checked.
struct IssueList: View {
    let issues: [UpdateCheckIssue]

    var body: some View {
        List(issues) { issue in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(issue.name).fontWeight(.medium)
                    Spacer()
                    Text(issue.source).font(.caption).foregroundStyle(.secondary)
                }
                Text(issue.reason).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
        .frame(width: 380, height: min(CGFloat(issues.count) * 46 + 20, 360))
    }
}
