import Foundation

/// Where an installed application came from.
enum AppSource: String, CaseIterable, Identifiable, Sendable {
    case appStore = "App Store"
    case homebrew = "Homebrew"
    case direct = "Direct download"
    case system = "macOS"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .appStore: return "bag"
        case .homebrew: return "mug"
        case .direct: return "arrow.down.app"
        case .system: return "apple.logo"
        }
    }
}

enum Architecture: String, Sendable {
    case universal = "Universal"
    case appleSilicon = "Apple Silicon"
    case intel = "Intel"
    case unknown = "Unknown"
}

enum SignatureStatus: Hashable, Sendable {
    case unchecked
    case valid(team: String?)
    case adHoc
    case unsigned
    case invalid

    var label: String {
        switch self {
        case .unchecked: return "Not checked"
        case .valid(let team): return team.map { "Signed · \($0)" } ?? "Signed by Apple"
        case .adHoc: return "Ad-hoc signed"
        case .unsigned: return "Unsigned"
        case .invalid: return "Signature broken"
        }
    }

    var symbol: String {
        switch self {
        case .valid: return "checkmark.seal.fill"
        case .unchecked: return "questionmark.circle"
        case .adHoc: return "exclamationmark.triangle"
        case .unsigned, .invalid: return "xmark.seal.fill"
        }
    }

    var needsAttention: Bool {
        switch self {
        case .adHoc, .unsigned, .invalid: return true
        default: return false
        }
    }
}

struct AppInfo: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let bundleID: String
    let version: String
    let build: String
    let path: String
    var source: AppSource
    let arch: Architecture
    let signature: SignatureStatus
    let feedURL: URL?
    let minimumOS: String?
    let modified: Date?
    var caskName: String?

    var fileName: String { (path as NSString).lastPathComponent }
}

struct BrewPackage: Identifiable, Hashable, Sendable {
    var id: String { (isCask ? "cask:" : "formula:") + name }
    let name: String
    let version: String
    let isCask: Bool
    let latest: String?
    let summary: String
    let onRequest: Bool

    var kindLabel: String { isCask ? "Cask" : (onRequest ? "Formula" : "Dependency") }
    var isOutdated: Bool { latest != nil }
}

enum UpdateChannel: String, CaseIterable, Sendable {
    case homebrewCask = "Homebrew casks"
    case homebrewFormula = "Homebrew formulae"
    case appStore = "App Store"
    case sparkle = "Developer update feeds"
}

struct UpdateItem: Identifiable, Hashable, Sendable {
    var id: String { channel.rawValue + "|" + name }
    let name: String
    let current: String
    let latest: String
    let channel: UpdateChannel
    var appPath: String?
    let link: URL?
    let brewName: String?
}

/// An app or source whose update check couldn't finish, so "no update" can't be trusted for it.
struct UpdateCheckIssue: Identifiable, Hashable, Sendable {
    var id: String { source + "|" + name }
    let name: String
    var appPath: String?
    let source: String
    let reason: String
}
