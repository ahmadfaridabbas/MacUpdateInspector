import AppKit
import Foundation
import SwiftUI

@MainActor
final class InventoryStore: ObservableObject {
    @Published private(set) var apps: [AppInfo] = []
    @Published private(set) var packages: [BrewPackage] = []
    @Published private(set) var updates: [UpdateItem] = [] {
        didSet { updateDockBadge() }
    }
    /// Apps and sources the last update check couldn't reach. Empty means every check finished.
    @Published private(set) var updateIssues: [UpdateCheckIssue] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isCheckingUpdates = false
    @Published private(set) var lastScan: Date?
    @Published private(set) var brewAvailable = Homebrew.executable != nil
    @Published private(set) var busy: Set<String> = []
    @Published var lastError: String?

    var isAppleSiliconMac: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    // MARK: - Scanning

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        var scanned = await Task.detached(priority: .userInitiated) { AppScanner.scan() }.value

        brewAvailable = Homebrew.executable != nil
        var snapshot: Homebrew.Snapshot?
        do {
            snapshot = try await Homebrew.snapshot()
        } catch {
            lastError = "Homebrew: \(error.localizedDescription)"
        }

        if let caskApps = snapshot?.caskApps {
            for i in scanned.indices where scanned[i].source == .direct {
                if let token = caskApps[scanned[i].fileName] {
                    scanned[i].source = .homebrew
                    scanned[i].caskName = token
                }
            }
        }

        apps = scanned
        packages = snapshot?.packages ?? []
        lastScan = Date()
        await checkUpdates(using: snapshot)
    }

    /// Re-checks every update channel. Pass a fresh Homebrew snapshot to avoid running brew twice.
    func checkUpdates(using snapshot: Homebrew.Snapshot? = nil) async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }

        var issues: [UpdateCheckIssue] = []
        if snapshot == nil, brewAvailable {
            do {
                if let fresh = try await Homebrew.snapshot() { packages = fresh.packages }
            } catch {
                issues.append(UpdateCheckIssue(name: "Homebrew", appPath: nil, source: "Homebrew",
                                               reason: error.localizedDescription))
            }
        }

        let currentApps = apps
        let caskToPath = Dictionary(
            currentApps.compactMap { app in app.caskName.map { ($0, app.path) } },
            uniquingKeysWith: { first, _ in first }
        )

        var found: [UpdateItem] = packages.compactMap { pkg in
            guard let latest = pkg.latest else { return nil }
            return UpdateItem(
                name: pkg.name, current: pkg.version, latest: latest,
                channel: pkg.isCask ? .homebrewCask : .homebrewFormula,
                appPath: pkg.isCask ? caskToPath[pkg.name] : nil,
                link: nil, brewName: pkg.name
            )
        }

        async let store = UpdateChecker.appStoreUpdates(for: currentApps.filter { $0.source == .appStore })
        async let feeds = UpdateChecker.sparkleUpdates(for: currentApps.filter {
            ($0.source == .direct || $0.source == .homebrew) && $0.feedURL != nil
        })
        let (storeUpdates, feedUpdates) = await (store, feeds)

        // Homebrew already covers a cask's app, so drop a duplicate feed result for it.
        let coveredPaths = Set(found.compactMap(\.appPath))
        found += storeUpdates.updates
        found += feedUpdates.updates.filter { !coveredPaths.contains($0.appPath ?? "") }
        issues += storeUpdates.issues
        issues += feedUpdates.issues.filter { !coveredPaths.contains($0.appPath ?? "") }

        let byName: (String, String) -> Bool = { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        updates = found.sorted { byName($0.name, $1.name) }
        updateIssues = issues.sorted { byName($0.name, $1.name) }
    }

    /// Shows the number of available updates on the Dock icon, or clears it when there are none.
    private func updateDockBadge() {
        NSApp?.dockTile.badgeLabel = updates.isEmpty ? nil : "\(updates.count)"
    }

    func update(for app: AppInfo) -> UpdateItem? {
        updates.first { $0.appPath == app.path }
    }

    // MARK: - Homebrew actions

    func upgrade(_ item: UpdateItem) async {
        guard let name = item.brewName else { return }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        do {
            try await Homebrew.upgrade(name, cask: item.channel == .homebrewCask)
            await scan()
        } catch {
            lastError = "Could not upgrade \(name): \(error.localizedDescription)"
        }
    }

    func upgradeAllHomebrew() async {
        for item in updates where item.brewName != nil {
            busy.insert(item.id)
            do {
                try await Homebrew.upgrade(item.brewName!, cask: item.channel == .homebrewCask)
            } catch {
                lastError = "Could not upgrade \(item.name): \(error.localizedDescription)"
            }
            busy.remove(item.id)
        }
        await scan()
    }

    func refreshHomebrewIndex() async {
        busy.insert("brew-update")
        defer { busy.remove("brew-update") }
        do {
            try await Homebrew.updateIndex()
            await checkUpdates()
        } catch {
            lastError = "brew update failed: \(error.localizedDescription)"
        }
    }
}
