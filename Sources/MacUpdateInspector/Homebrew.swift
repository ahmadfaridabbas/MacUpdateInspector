import Foundation

/// Talks to the Homebrew command-line tool, if it is installed.
enum Homebrew {
    static var executable: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    private static let env = [
        "HOMEBREW_NO_AUTO_UPDATE": "1",
        "HOMEBREW_NO_ENV_HINTS": "1",
        "HOMEBREW_NO_ANALYTICS": "1",
        "HOMEBREW_NO_COLOR": "1",
    ]

    struct Snapshot: Sendable {
        var packages: [BrewPackage]
        /// App bundle file name (e.g. "Firefox.app") → cask token (e.g. "firefox").
        var caskApps: [String: String]
    }

    static func snapshot() async throws -> Snapshot? {
        guard let brew = executable else { return nil }

        let infoJSON = try await Shell.run(brew, ["info", "--installed", "--json=v2"], env: env, acceptOutputOnFailure: true)
        let outdatedJSON = (try? await Shell.run(brew, ["outdated", "--json=v2"], env: env, acceptOutputOnFailure: true)) ?? "{}"

        var latest: [String: String] = [:]
        if let outdated = parse(outdatedJSON) {
            for f in outdated["formulae"] as? [[String: Any]] ?? [] {
                if let name = f["name"] as? String, let v = f["current_version"] as? String { latest["f:" + name] = v }
            }
            for c in outdated["casks"] as? [[String: Any]] ?? [] {
                if let name = c["name"] as? String, let v = c["current_version"] as? String { latest["c:" + name] = v }
            }
        }

        guard let info = parse(infoJSON) else {
            throw Shell.Failure(message: "Could not read Homebrew's list of installed packages.")
        }

        var packages: [BrewPackage] = []
        var caskApps: [String: String] = [:]

        for f in info["formulae"] as? [[String: Any]] ?? [] {
            guard let name = f["name"] as? String else { continue }
            let installed = f["installed"] as? [[String: Any]] ?? []
            packages.append(BrewPackage(
                name: name,
                version: installed.last?["version"] as? String ?? "?",
                isCask: false,
                latest: latest["f:" + name],
                summary: f["desc"] as? String ?? "",
                onRequest: installed.last?["installed_on_request"] as? Bool ?? true
            ))
        }

        for c in info["casks"] as? [[String: Any]] ?? [] {
            guard let token = c["token"] as? String else { continue }
            packages.append(BrewPackage(
                name: token,
                version: c["installed"] as? String ?? "?",
                isCask: true,
                latest: latest["c:" + token],
                summary: c["desc"] as? String ?? "",
                onRequest: true
            ))
            for artifact in c["artifacts"] as? [Any] ?? [] {
                guard let dict = artifact as? [String: Any], let apps = dict["app"] as? [Any] else { continue }
                for entry in apps {
                    if let file = entry as? String, file.hasSuffix(".app") {
                        caskApps[(file as NSString).lastPathComponent] = token
                    } else if let target = (entry as? [String: Any])?["target"] as? String {
                        caskApps[(target as NSString).lastPathComponent] = token
                    }
                }
            }
        }

        packages.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return Snapshot(packages: packages, caskApps: caskApps)
    }

    static func upgrade(_ name: String, cask: Bool) async throws {
        guard let brew = executable else { throw Shell.Failure(message: "Homebrew is not installed.") }
        _ = try await Shell.run(brew, cask ? ["upgrade", "--cask", name] : ["upgrade", name], env: env)
    }

    /// Refreshes Homebrew's package index so `brew outdated` knows about new releases.
    static func updateIndex() async throws {
        guard let brew = executable else { throw Shell.Failure(message: "Homebrew is not installed.") }
        _ = try await Shell.run(brew, ["update"], env: env)
    }

    private static func parse(_ text: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    }
}
