import Foundation
import Security

/// Reads application bundles straight from disk. Read-only: nothing is modified.
enum AppScanner {
    private static var roots: [(url: URL, isSystem: Bool)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            (URL(fileURLWithPath: "/Applications"), false),
            (URL(fileURLWithPath: "/Applications/Utilities"), false),
            (home.appendingPathComponent("Applications"), false),
            (URL(fileURLWithPath: "/System/Applications"), true),
            (URL(fileURLWithPath: "/System/Applications/Utilities"), true),
        ]
    }

    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        var seen = Set<String>()
        var result: [AppInfo] = []

        func consider(_ url: URL, system: Bool) {
            let path = url.resolvingSymlinksInPath().path
            guard seen.insert(path).inserted, let app = inspect(url, isSystem: system) else { return }
            result.append(app)
        }

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(
                at: root.url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { continue }

            for url in items {
                if url.pathExtension == "app" {
                    consider(url, system: root.isSystem)
                } else if !root.isSystem, url.lastPathComponent != "Utilities",
                          (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    // Suites such as "Adobe Photoshop 2025/" or "Microsoft Office/" keep apps one level down.
                    let nested = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                    for inner in nested where inner.pathExtension == "app" {
                        consider(inner, system: false)
                    }
                }
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func inspect(_ url: URL, isSystem: Bool) -> AppInfo? {
        // Read Info.plist directly: Bundle(url:) caches, so a rescan after an update would show stale versions.
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plistURL) as? [String: Any] else { return nil }

        let name = url.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
        let build = (info["CFBundleVersion"] as? String) ?? ""
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? ""
        let feed = (info["SUFeedURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }

        var arch = Architecture.unknown
        if let exe = info["CFBundleExecutable"] as? String {
            arch = architecture(of: url.appendingPathComponent("Contents/MacOS").appendingPathComponent(exe))
        }

        let source: AppSource
        if isSystem {
            source = .system
        } else if FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path) {
            source = .appStore
        } else {
            source = .direct
        }

        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        return AppInfo(
            name: name,
            bundleID: bundleID,
            version: version,
            build: build,
            path: url.path,
            source: source,
            arch: arch,
            signature: signature(of: url, deep: false),
            feedURL: feed,
            minimumOS: info["LSMinimumSystemVersion"] as? String,
            modified: modified,
            caskName: nil
        )
    }

    // MARK: - Mach-O architecture

    static func architecture(of executable: URL) -> Architecture {
        guard let handle = try? FileHandle(forReadingFrom: executable) else { return .unknown }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096), data.count >= 8 else { return .unknown }
        let bytes = [UInt8](data)

        func be32(_ offset: Int) -> UInt32 {
            guard offset + 4 <= bytes.count else { return 0 }
            return bytes[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        func le32(_ offset: Int) -> UInt32 {
            guard offset + 4 <= bytes.count else { return 0 }
            return bytes[offset..<offset + 4].reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }

        let cpuARM64: UInt32 = 0x0100_000C
        let cpuX86_64: UInt32 = 0x0100_0007
        var cpus: [UInt32] = []

        switch be32(0) {
        case 0xCAFE_BABE, 0xCAFE_BABF: // fat / fat64 (big-endian headers)
            let stride = be32(0) == 0xCAFE_BABF ? 32 : 20
            let count = min(Int(be32(4)), 16)
            for i in 0..<count { cpus.append(be32(8 + i * stride)) }
        default:
            if le32(0) == 0xFEED_FACF { cpus.append(le32(4)) } // thin 64-bit, little-endian
        }

        let arm = cpus.contains(cpuARM64)
        let intel = cpus.contains(cpuX86_64)
        switch (arm, intel) {
        case (true, true): return .universal
        case (true, false): return .appleSilicon
        case (false, true): return .intel
        default: return .unknown
        }
    }

    // MARK: - Code signature

    /// Quick check reads the signature only; deep check also hashes every file (slow for large apps).
    static func signature(of url: URL, deep: Bool) -> SignatureStatus {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let code = staticCode else { return .unchecked }

        let flags: UInt32 = deep
            ? UInt32(kSecCSCheckAllArchitectures) | UInt32(kSecCSCheckNestedCode) | UInt32(kSecCSStrictValidate)
            : UInt32(kSecCSDoNotValidateExecutable) | UInt32(kSecCSDoNotValidateResources)

        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), nil)
        if Int(status) == Int(errSecCSUnsigned) { return .unsigned }
        guard status == errSecSuccess else { return .invalid }

        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)), &info)
        let dict = (info as? [String: Any]) ?? [:]
        let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        let codeFlags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if team == nil && (codeFlags & 0x2) != 0 { return .adHoc } // kSecCodeSignatureAdhoc
        return .valid(team: team)
    }

    // MARK: - Size

    static func size(ofPath path: String) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: Array(keys)
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
