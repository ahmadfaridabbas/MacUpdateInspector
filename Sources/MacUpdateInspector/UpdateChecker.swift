import Foundation

/// Finds newer versions from the App Store and from apps' own Sparkle update feeds.
enum UpdateChecker {
    /// What one channel found: the updates, plus the apps it couldn't check and why.
    struct CheckResult: Sendable {
        var updates: [UpdateItem] = []
        var issues: [UpdateCheckIssue] = []
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "MacUpdateInspector/1.0"]
        return URLSession(configuration: config)
    }()

    // MARK: - Version comparison

    /// "2.1.0" equals "2.1", "2.10" is newer than "2.9", and "1.0b2" is older than "1.0".
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = AppVersion(candidate), let b = AppVersion(current) else { return false }
        return a > b
    }

    // MARK: - Networking

    enum CheckError: LocalizedError {
        case http(Int)
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .http(let code) where code == 403 || code == 429:
                return "The server is limiting requests (HTTP \(code)). Try again in a few minutes."
            case .http(let code):
                return "The server answered HTTP \(code)."
            case .unreadable(let message):
                return message
            }
        }
    }

    /// Fetches a URL, retrying twice with backoff on rate limits, server errors and timeouts.
    private static func fetch(_ url: URL) async throws -> Data {
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(from: url)
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 200
                if (200..<300).contains(status) { return data }
                let retryable = status == 403 || status == 429 || status >= 500
                guard retryable, attempt < 2 else { throw CheckError.http(status) }
                let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap { Double($0) }
                try await backoff(attempt: attempt, hint: retryAfter)
            } catch let error as URLError where attempt < 2 && (error.code == .timedOut || error.code == .networkConnectionLost) {
                try await backoff(attempt: attempt, hint: nil)
            }
            attempt += 1
        }
    }

    private static func backoff(attempt: Int, hint: Double?) async throws {
        let seconds = min(hint ?? (attempt == 0 ? 3 : 10), 30)
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? CheckError { return error.errorDescription ?? "Unknown error." }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet: return "No internet connection."
            case .timedOut: return "The request timed out."
            case .cannotFindHost, .dnsLookupFailed: return "Couldn't find the server."
            case .secureConnectionFailed, .serverCertificateUntrusted: return "Secure connection failed."
            default: return error.localizedDescription
            }
        }
        return error.localizedDescription
    }

    /// Runs `transform` over `items` with at most `limit` running at once, keeping input order.
    /// `pause` holds each slot a little longer after its request, to space requests out.
    private static func throttledMap<T: Sendable, R: Sendable>(
        _ items: [T], limit: Int, pause: Double = 0,
        _ transform: @escaping @Sendable (T) async -> R
    ) async -> [R] {
        let run: @Sendable (Int, T) async -> (Int, R) = { index, item in
            let value = await transform(item)
            if pause > 0 { try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
            return (index, value)
        }
        return await withTaskGroup(of: (Int, R).self) { group in
            var results = [R?](repeating: nil, count: items.count)
            var pending: [(offset: Int, element: T)] = Array(items.enumerated().reversed())
            for _ in 0..<max(1, limit) {
                guard let next = pending.popLast() else { break }
                group.addTask { await run(next.offset, next.element) }
            }
            while let finished = await group.next() {
                results[finished.0] = finished.1
                if let next = pending.popLast() {
                    group.addTask { await run(next.offset, next.element) }
                }
            }
            return results.compactMap { $0 }
        }
    }

    // MARK: - Mac App Store

    /// Apps are looked up in batches, two requests at a time, to stay under Apple's rate limit.
    private static let appStoreBatchSize = 20

    static func appStoreUpdates(for apps: [AppInfo]) async -> CheckResult {
        let candidates = apps.filter { !$0.bundleID.isEmpty }
        let batches = stride(from: 0, to: candidates.count, by: appStoreBatchSize).map {
            Array(candidates[$0..<min($0 + appStoreBatchSize, candidates.count)])
        }
        let partials = await throttledMap(batches, limit: 2, pause: 0.5) { await appStoreBatch($0) }
        var total = CheckResult()
        for part in partials {
            total.updates += part.updates
            total.issues += part.issues
        }
        return total
    }

    private static var region: String? { Locale.current.region?.identifier }

    private static func lookupURL(bundleIDs: [String]) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        var query = [URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ","))]
        if let region { query.append(URLQueryItem(name: "country", value: region)) }
        components.queryItems = query
        return components.url
    }

    private static func appStoreBatch(_ apps: [AppInfo]) async -> CheckResult {
        guard let url = lookupURL(bundleIDs: apps.map(\.bundleID)) else { return CheckResult() }
        var output = CheckResult()
        do {
            let data = try await fetch(url)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]]
            else { throw CheckError.unreadable("The App Store sent a response Inspector couldn't read.") }

            var byBundle: [String: [String: Any]] = [:]
            for result in results {
                if let id = result["bundleId"] as? String { byBundle[id.lowercased()] = result }
            }
            for app in apps {
                if let result = byBundle[app.bundleID.lowercased()] {
                    if let item = appStoreItem(app, result) { output.updates.append(item) }
                } else {
                    let place = region.map { " for region \($0)" } ?? ""
                    output.issues.append(issue(app, .appStore, "Not listed in the App Store\(place)."))
                }
            }
        } catch CheckError.http(400) where apps.count > 1 {
            // The batched form was rejected: look each app up on its own, one at a time.
            for app in apps {
                let single = await appStoreBatch([app])
                output.updates += single.updates
                output.issues += single.issues
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        } catch {
            let reason = describe(error)
            output.issues += apps.map { issue($0, .appStore, reason) }
        }
        return output
    }

    private static func appStoreItem(_ app: AppInfo, _ result: [String: Any]) -> UpdateItem? {
        guard let latest = result["version"] as? String, isNewer(latest, than: app.version) else { return nil }
        if let minimum = result["minimumOsVersion"] as? String, !systemSatisfies(minimum: minimum, maximum: nil) {
            return nil
        }
        let link = (result["trackId"] as? Int).flatMap { URL(string: "macappstore://apps.apple.com/app/id\($0)") }
        return UpdateItem(name: app.name, current: app.version, latest: latest, channel: .appStore,
                          appPath: app.path, link: link, brewName: nil)
    }

    private static func issue(_ app: AppInfo, _ channel: UpdateChannel, _ reason: String) -> UpdateCheckIssue {
        UpdateCheckIssue(name: app.name, appPath: app.path, source: channel.rawValue, reason: reason)
    }

    // MARK: - Sparkle feeds

    private enum FeedOutcome: Sendable {
        case update(UpdateItem)
        case failed(UpdateCheckIssue)
        case upToDate
    }

    static func sparkleUpdates(for apps: [AppInfo]) async -> CheckResult {
        let withFeeds: [(AppInfo, URL)] = apps.compactMap { app in app.feedURL.map { (app, $0) } }
        let outcomes = await throttledMap(withFeeds, limit: 6) { pair in await sparkleLookup(pair.0, feed: pair.1) }
        var total = CheckResult()
        for outcome in outcomes {
            switch outcome {
            case .update(let item): total.updates.append(item)
            case .failed(let problem): total.issues.append(problem)
            case .upToDate: break
            }
        }
        return total
    }

    private static func sparkleLookup(_ app: AppInfo, feed: URL) async -> FeedOutcome {
        let data: Data
        do {
            data = try await fetch(feed)
        } catch {
            return .failed(issue(app, .sparkle, describe(error)))
        }
        let parser = XMLParser(data: data)
        let delegate = AppcastParser()
        parser.delegate = delegate
        guard parser.parse() else {
            return .failed(issue(app, .sparkle, "The update feed isn't a readable Sparkle appcast."))
        }

        // Betas are only offered to someone already running a beta, and only builds this Mac can run count.
        let onBeta = AppVersion(app.version)?.isPrerelease ?? false
        let eligible = delegate.entries.filter { entry in
            (onBeta || !entry.isPrerelease)
                && systemSatisfies(minimum: entry.minimumSystemVersion, maximum: entry.maximumSystemVersion)
        }
        guard let newest = eligible.max(by: { isNewer($1.sortKey(against: $0), than: $0.sortKey(against: $1)) })
        else { return .upToDate }

        var latest: String?
        if let short = newest.shortVersion, !app.version.isEmpty, isNewer(short, than: app.version) {
            latest = short
        } else if newest.shortVersion == nil, let build = newest.build, isNewer(build, than: app.build) {
            latest = build
        }
        guard let latest else { return .upToDate }

        return .update(UpdateItem(name: app.name, current: app.version, latest: latest, channel: .sparkle,
                                  appPath: app.path, link: newest.link.flatMap(URL.init(string:)), brewName: nil))
    }

    // MARK: - macOS requirements

    /// True when the running macOS is within the given bounds, such as "10.13" or "14.2.1".
    static func systemSatisfies(minimum: String?, maximum: String?) -> Bool {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let running = AppVersion(numbers: [os.majorVersion, os.minorVersion, os.patchVersion])
        if let minimum, let lower = AppVersion(minimum), running < lower { return false }
        if let maximum, let upper = AppVersion(maximum), running > upper { return false }
        return true
    }
}

/// A version string such as "2.1", "1.0b2", "3.0-rc.1" or "5.2 (1234)", ordered the way people expect:
/// 1.0a1 < 1.0b2 < 1.0b10 < 1.0rc1 < 1.0 = 1.0.0 < 1.0.1.
struct AppVersion: Comparable, Sendable {
    let numbers: [Int]
    /// 0 alpha, 1 beta, 2 release candidate. nil for a release.
    let stage: Int?
    let stageNumber: Int

    var isPrerelease: Bool { stage != nil }

    init(numbers: [Int], stage: Int? = nil, stageNumber: Int = 0) {
        self.numbers = numbers
        self.stage = stage
        self.stageNumber = stageNumber
    }

    init?(_ string: String) {
        var text = Substring(string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        if text.first == "v" { text = text.dropFirst() }

        // Leading dotted numbers.
        var numbers: [Int] = []
        while let first = text.first, first.isASCII, first.isNumber {
            let run = text.prefix { $0.isASCII && $0.isNumber }
            numbers.append(Int(run) ?? 0)
            text = text.dropFirst(run.count)
            if text.first == ".", let after = text.dropFirst().first, after.isASCII, after.isNumber {
                text = text.dropFirst()
            } else {
                break
            }
        }
        guard !numbers.isEmpty else { return nil }
        self.numbers = numbers

        // An optional pre-release tag: "b2", "-beta.3", " RC 1". Anything else, like "(1234)" or "build 5", is ignored.
        let rest = text.drop { !$0.isLetter && $0 != "(" && $0 != "+" }
        let word = String(rest.prefix { $0.isLetter })
        let tag: Int?
        switch word {
        case "a", "alpha", "dev": tag = 0
        case "b", "beta", "pre", "preview": tag = 1
        case "rc": tag = 2
        default: tag = nil
        }
        let digits = rest.dropFirst(word.count)
            .drop { $0 == "." || $0 == "-" || $0 == "_" || $0 == " " }
            .prefix { $0.isASCII && $0.isNumber }
        stage = tag
        stageNumber = tag == nil ? 0 : (Int(digits) ?? 0)
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for i in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let l = i < lhs.numbers.count ? lhs.numbers[i] : 0
            let r = i < rhs.numbers.count ? rhs.numbers[i] : 0
            if l != r { return l < r }
        }
        switch (lhs.stage, rhs.stage) {
        case (nil, _): return false
        case (_?, nil): return true
        case let (l?, r?): return l != r ? l < r : lhs.stageNumber < rhs.stageNumber
        }
    }
}

/// Minimal Sparkle appcast reader.
private final class AppcastParser: NSObject, XMLParserDelegate {
    struct Entry {
        var shortVersion: String?
        var build: String?
        var link: String?
        var channel: String?
        var minimumSystemVersion: String?
        var maximumSystemVersion: String?

        var isPrerelease: Bool {
            channel != nil || (shortVersion.flatMap(AppVersion.init)?.isPrerelease ?? false)
        }

        /// Sparkle orders items by build number; fall back to the display version when either lacks one.
        func sortKey(against other: Entry) -> String {
            if let build, other.build != nil { return build }
            return shortVersion ?? build ?? ""
        }
    }

    private(set) var entries: [Entry] = []
    private var current: Entry?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch name {
        case "item":
            current = Entry()
        case "enclosure":
            if let short = attributes["sparkle:shortVersionString"] { current?.shortVersion = short }
            if let build = attributes["sparkle:version"] { current?.build = build }
            if let url = attributes["url"] { current?.link = url }
            if let min = attributes["sparkle:minimumSystemVersion"] { current?.minimumSystemVersion = min }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "sparkle:shortVersionString": if !value.isEmpty { current?.shortVersion = value }
        case "sparkle:version": if !value.isEmpty { current?.build = value }
        case "sparkle:channel": current?.channel = value.isEmpty ? "prerelease" : value
        case "sparkle:minimumSystemVersion": if !value.isEmpty { current?.minimumSystemVersion = value }
        case "sparkle:maximumSystemVersion": if !value.isEmpty { current?.maximumSystemVersion = value }
        case "item":
            if let entry = current { entries.append(entry) }
            current = nil
        default: break
        }
        text = ""
    }
}
