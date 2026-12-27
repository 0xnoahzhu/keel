import Foundation

/// Three-component release version (`major.minor.patch`, compared number by number; `A192`).
///
/// GitHub release tags may carry a single leading `v` (`v0.0.2`). Anything that is not three
/// non-negative base-10 integers (`1.0`, `0.0.2-beta`, `garbage`) fails to parse.
public struct AppVersion: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(major: Int, minor: Int, patch: Int) {
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses `"0.0.2"` or `"v0.0.2"` strictly as three non-negative integer components.
    public init?(parsing raw: String) {
        guard !raw.isEmpty else { return nil }
        let body: Substring
        if raw.first == "v" || raw.first == "V" {
            body = raw.dropFirst()
        } else {
            body = raw[...]
        }
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var values: [Int] = []
        values.reserveCapacity(3)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(part),
                  number >= 0 else {
                return nil
            }
            values.append(number)
        }
        self.major = values[0]
        self.minor = values[1]
        self.patch = values[2]
    }

    public var displayString: String {
        "\(major).\(minor).\(patch)"
    }

    public var description: String {
        displayString
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    private init(uncheckedMajor: Int, minor: Int, patch: Int) {
        self.major = uncheckedMajor
        self.minor = minor
        self.patch = patch
    }

    /// Fallback app version matching `CFBundleShortVersionString` when running outside a packaged app bundle.
    public static let initial = AppVersion(uncheckedMajor: 0, minor: 0, patch: 1)
}

/// Plain-text bilingual release highlights extracted from one GitHub release `body` (`A192`).
public struct ReleaseNotes: Sendable, Hashable, Codable {
    public let english: [String]
    public let chinese: [String]

    public static let empty = ReleaseNotes(english: [], chinese: [])

    public init(english: [String], chinese: [String]) {
        self.english = english
        self.chinese = chinese
    }

    public var isEmpty: Bool {
        english.isEmpty && chinese.isEmpty
    }

    /// Returns the preferred language's list, falling back to the other language when missing or empty.
    public func items(preferringChinese: Bool) -> [String] {
        if preferringChinese {
            return !chinese.isEmpty ? chinese : english
        }
        return !english.isEmpty ? english : chinese
    }
}

/// Parses `## English` and `## \u{4E2D}\u{6587}` bullet lists from a GitHub release body into plain text (`A192`).
///
/// - Headings are matched without regard to case, surrounding spaces, or CRLF line endings.
/// - Only top-level list lines beginning with `"- "` or `"* "` count (nested indented items are skipped).
/// - At most 5 items per language, each at most 80 characters.
/// - Markdown emphasis, backticks, links, images, and HTML tags are reduced to plain text.
public enum ReleaseNotesParser: Sendable {
    public static let maxItems = 5
    public static let maxLineLength = 80
    public static let englishHeading = "english"
    public static let chineseHeading = "\u{4E2D}\u{6587}"

    private enum Section {
        case english
        case chinese
    }

    public static func parse(_ body: String) -> ReleaseNotes {
        guard !body.isEmpty else { return .empty }
        let normalized = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

        var section: Section?
        var english: [String] = []
        var chinese: [String] = []

        for rawLine in lines {
            let line = String(rawLine)
            if let heading = parseHeading(line) {
                section = heading.section
                continue
            }
            guard let active = section else { continue }
            // Top-level bullets only: nested indented lists (`  - ...`, `\t- ...`) do not begin with `- ` or `* `.
            guard line.hasPrefix("- ") || line.hasPrefix("* ") else { continue }
            let rawItem = String(line.dropFirst(2))
            let cleaned = plainText(from: rawItem)
            guard !cleaned.isEmpty else { continue }
            let clamped = truncate(cleaned, maxLength: maxLineLength)
            switch active {
            case .english:
                if english.count < maxItems { english.append(clamped) }
            case .chinese:
                if chinese.count < maxItems { chinese.append(clamped) }
            }
        }

        return ReleaseNotes(english: english, chinese: chinese)
    }

    private struct HeadingMatch {
        let section: Section?
    }

    private static func parseHeading(_ line: String) -> HeadingMatch? {
        let trimmed = trimASCIIWhitespace(line)
        guard trimmed.hasPrefix("#") else { return nil }
        var hashCount = 0
        for ch in trimmed {
            if ch == "#" { hashCount += 1 } else { break }
        }
        // Any non-level-2 ATX heading (`#`, `###`, ...) closes the current language section.
        guard hashCount == 2 else { return HeadingMatch(section: nil) }
        var title = String(trimmed.dropFirst(2))
        // Strip optional ATX closing hashes (`## English ##`).
        title = trimASCIIWhitespace(title)
        while title.hasSuffix("#") {
            let withoutHash = title.dropLast()
            if withoutHash.isEmpty || withoutHash.last == " " || withoutHash.last == "\t" || withoutHash.last == "#" {
                title = String(withoutHash)
            } else {
                break
            }
        }
        let key = collapseWhitespace(title).lowercased()
        if key == englishHeading {
            return HeadingMatch(section: .english)
        }
        if key == chineseHeading {
            return HeadingMatch(section: .chinese)
        }
        return HeadingMatch(section: nil)
    }

    /// Reduces Markdown and HTML to plain text: never preserves markup or clickable URLs.
    public static func plainText(from raw: String) -> String {
        var text = raw
        // 1. Drop <script> and <style> blocks completely.
        text = stripTagBlock(named: "script", in: text)
        text = stripTagBlock(named: "style", in: text)
        // 2. Drop HTML comments.
        text = stripHTMLComments(in: text)
        // 3. Reduce Markdown images `![alt](url)` and links `[label](url)` / `[label][ref]` to their words.
        text = reduceMarkdownLinks(in: text)
        // 4. Strip HTML tags `<tag ...>` / `</tag>`, keeping benign inner text.
        text = stripHTMLTags(in: text)
        // 5. Decode common HTML character references.
        text = decodeHTMLEntities(in: text)
        // 6. Strip backticks (inline code spans) while keeping their words.
        text = text.replacingOccurrences(of: "`", with: "")
        // 7. Reduce Markdown emphasis (`**`, `__`, `~~`, and paired `*...*`).
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "~~", with: "")
        text = reduceSingleAsteriskEmphasis(in: text)
        // 8. Normalize runs of whitespace.
        return collapseWhitespace(text)
    }

    private static func truncate(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        guard maxLength > 1 else { return String(text.prefix(maxLength)) }
        let prefix = String(text.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces)
        return prefix + "\u{2026}"
    }

    private static func trimASCIIWhitespace(_ text: String) -> String {
        var start = text.startIndex
        var end = text.endIndex
        while start < end, text[start] == " " || text[start] == "\t" {
            start = text.index(after: start)
        }
        while end > start {
            let prev = text.index(before: end)
            if text[prev] == " " || text[prev] == "\t" {
                end = prev
            } else {
                break
            }
        }
        return String(text[start..<end])
    }

    private static func collapseWhitespace(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var inSpace = true
        for ch in text {
            if ch.isWhitespace {
                if !inSpace {
                    out.append(" ")
                    inSpace = true
                }
            } else {
                out.append(ch)
                inSpace = false
            }
        }
        if out.hasSuffix(" ") {
            out.removeLast()
        }
        return out
    }

    private static func stripTagBlock(named tag: String, in input: String) -> String {
        var text = input
        while true {
            let lower = text.lowercased()
            guard let openStart = lower.range(of: "<\(tag)")?.lowerBound else { break }
            let afterName = lower.index(openStart, offsetBy: tag.count + 1)
            if afterName < lower.endIndex {
                let boundary = lower[afterName]
                if boundary.isLetter || boundary.isNumber {
                    break
                }
            }
            if let closeRange = lower.range(of: "</\(tag)", range: afterName..<lower.endIndex),
               let closeEnd = lower[closeRange.upperBound...].firstIndex(of: ">") {
                let removeEnd = lower.index(after: closeEnd)
                text.removeSubrange(openStart..<removeEnd)
            } else if let openEnd = lower[afterName...].firstIndex(of: ">") {
                // Unclosed `<script ...>` drops the remainder of the line safely.
                text.removeSubrange(openStart..<text.endIndex)
                _ = openEnd
                break
            } else {
                break
            }
        }
        return text
    }

    private static func stripHTMLComments(in input: String) -> String {
        var text = input
        while let start = text.range(of: "<!--")?.lowerBound {
            if let end = text.range(of: "-->", range: start..<text.endIndex)?.upperBound {
                text.removeSubrange(start..<end)
            } else {
                text.removeSubrange(start..<text.endIndex)
                break
            }
        }
        return text
    }

    private static func stripHTMLTags(in input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        var i = input.startIndex
        while i < input.endIndex {
            if input[i] == "<" {
                let next = input.index(after: i)
                if next < input.endIndex {
                    let first = input[next]
                    let isTagStart: Bool
                    if first == "/" {
                        let afterSlash = input.index(after: next)
                        isTagStart = afterSlash < input.endIndex && input[afterSlash].isASCII && input[afterSlash].isLetter
                    } else {
                        isTagStart = (first.isASCII && first.isLetter) || first == "!"
                    }
                    if isTagStart, let close = input[next...].firstIndex(of: ">") {
                        i = input.index(after: close)
                        continue
                    }
                }
            }
            out.append(input[i])
            i = input.index(after: i)
        }
        return out
    }

    private static func decodeHTMLEntities(in input: String) -> String {
        input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Replaces `![alt](url)`, `[label](url)`, and `[label][ref]` with `alt` / `label`.
    private static func reduceMarkdownLinks(in input: String) -> String {
        var current = input
        // Repeat up to 4 passes to handle nested patterns such as `[![alt](img)](link)`.
        for _ in 0..<4 {
            let reduced = reduceMarkdownLinksOnePass(in: current)
            if reduced == current { break }
            current = reduced
        }
        return current
    }

    private static func reduceMarkdownLinksOnePass(in input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        var i = input.startIndex
        while i < input.endIndex {
            let isImage = input[i] == "!" && input.index(after: i) < input.endIndex && input[input.index(after: i)] == "["
            let openBracket = isImage ? input.index(after: i) : i
            if input[openBracket] == "[" {
                if let closeBracket = findMatchingBracket(in: input, from: openBracket) {
                    let afterBracket = input.index(after: closeBracket)
                    if afterBracket < input.endIndex && input[afterBracket] == "(" {
                        if let closeParen = findMatchingParen(in: input, from: afterBracket) {
                            let labelStart = input.index(after: openBracket)
                            out.append(contentsOf: input[labelStart..<closeBracket])
                            i = input.index(after: closeParen)
                            continue
                        }
                    } else if afterBracket < input.endIndex && input[afterBracket] == "[" {
                        if let closeRef = findMatchingBracket(in: input, from: afterBracket) {
                            let labelStart = input.index(after: openBracket)
                            out.append(contentsOf: input[labelStart..<closeBracket])
                            i = input.index(after: closeRef)
                            continue
                        }
                    }
                }
            }
            out.append(input[i])
            i = input.index(after: i)
        }
        return out
    }

    private static func findMatchingBracket(in text: String, from open: String.Index) -> String.Index? {
        var depth = 0
        var i = open
        while i < text.endIndex {
            let ch = text[i]
            if ch == "[" { depth += 1 }
            else if ch == "]" {
                depth -= 1
                if depth == 0 { return i }
            }
            i = text.index(after: i)
        }
        return nil
    }

    private static func findMatchingParen(in text: String, from open: String.Index) -> String.Index? {
        var depth = 0
        var i = open
        while i < text.endIndex {
            let ch = text[i]
            if ch == "(" { depth += 1 }
            else if ch == ")" {
                depth -= 1
                if depth == 0 { return i }
            }
            i = text.index(after: i)
        }
        return nil
    }

    private static func reduceSingleAsteriskEmphasis(in input: String) -> String {
        guard input.contains("*") else { return input }
        var out = ""
        out.reserveCapacity(input.count)
        var i = input.startIndex
        while i < input.endIndex {
            if input[i] == "*" {
                let next = input.index(after: i)
                if next < input.endIndex, !input[next].isWhitespace,
                   let close = input[next...].firstIndex(of: "*") {
                    let beforeClose = input.index(before: close)
                    if beforeClose >= next, !input[beforeClose].isWhitespace {
                        out.append(contentsOf: input[next..<close])
                        i = input.index(after: close)
                        continue
                    }
                }
            }
            out.append(input[i])
            i = input.index(after: i)
        }
        return out
    }
}

/// Allowed URLs and hosts for GitHub software update checks and release pages (`RULES.md` rule 13, `A192`).
public enum ReleaseHostPolicy: Sendable {
    public static let latestReleaseURLString = "https://api.github.com/repos/0xnoahzhu/keel/releases/latest"
    public static let allReleasesURLString = "https://github.com/0xnoahzhu/keel/releases"

    public static var allReleasesPageURL: URL? {
        URL(string: allReleasesURLString)
    }

    /// Allows `https` only on `api.github.com`, `github.com`, and subdomains ending in `.githubusercontent.com`.
    public static func isAllowedTransportURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "api.github.com" || host == "github.com" {
            return true
        }
        let suffix = ".githubusercontent.com"
        guard host.hasSuffix(suffix), host.count > suffix.count else { return false }
        let prefix = host.dropLast(suffix.count)
        return !prefix.isEmpty && !prefix.hasPrefix(".") && !prefix.hasSuffix(".")
    }

    /// Allows `https` only on `github.com` for release pages opened in the browser.
    public static func isAllowedBrowserURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        return host == "github.com"
    }
}

/// Metadata for a GitHub release that Keel can display on `Settings › About` (`A192`).
public struct ReleaseInfo: Sendable, Hashable, Codable {
    public let version: AppVersion
    public let tag: String
    public let sizeBytes: Int64?
    public let pageURL: URL
    public let notes: ReleaseNotes
    /// `nil` when the release has no archive that Keel can install (`A193`).
    public let package: ReleasePackage?

    public init(
        version: AppVersion,
        tag: String,
        sizeBytes: Int64?,
        pageURL: URL,
        notes: ReleaseNotes,
        package: ReleasePackage? = nil
    ) {
        self.version = version
        self.tag = tag
        self.sizeBytes = sizeBytes
        self.pageURL = pageURL
        self.notes = notes
        self.package = package
    }

    /// Deterministic human-readable decimal size (`"18.4 MB"`), or `nil` when no asset size was reported.
    public var formattedSize: String? {
        guard let bytes = sizeBytes, bytes > 0 else { return nil }
        return Self.formatByteSize(bytes)
    }

    public static func formatByteSize(_ bytes: Int64) -> String {
        let value = Double(max(0, bytes))
        if value >= 1_000_000_000 {
            return "\(KeelFormat.decimal(value / 1_000_000_000, decimals: 1)) GB"
        }
        if value >= 1_000_000 {
            return "\(KeelFormat.decimal(value / 1_000_000, decimals: 1)) MB"
        }
        if value >= 1_000 {
            return "\(KeelFormat.decimal(value / 1_000, decimals: 0)) KB"
        }
        return "\(bytes) B"
    }
}

/// Minimal HTTP response carried across the `ReleaseTransportProtocol` boundary without leaking networking types into `KeelCore`.
public struct ReleaseHTTPResponse: Sendable, Hashable {
    public let statusCode: Int
    /// HTTP headers normalized to lowercased field names.
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        var normalized: [String: String] = [:]
        normalized.reserveCapacity(headers.count)
        for (key, value) in headers {
            normalized[key.lowercased()] = value
        }
        self.headers = normalized
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// Typed transport failures raised by `ReleaseTransportProtocol`.
public enum ReleaseTransportError: Error, Sendable, Hashable {
    /// Service was started without an endpoint (tests, snapshots, hidden hand, rehearsal).
    case noAddress
    /// Requested URL failed the scheme or host policy before any bytes left the Mac.
    case disallowedURL
    /// Server redirected to an `http` URL or a disallowed host, or exceeded the hop limit.
    case redirectRefused
    /// Response exceeded the 1 MB body cap and was cut off.
    case responseTooLarge
    /// Connection failed or broke before the response completed.
    case networkError(String)
    /// The server answered the download with something else than 200 (`A193`).
    case badStatus(Int)
    /// The download has another length than GitHub announced (`A193`).
    case wrongLength(announced: Int64, got: Int64)
    /// What came could not be written; the number is `errno` (`A193`).
    case cannotWrite(Int32)
}

/// Abstract transport used by `KeelCore` to ask GitHub for the latest release (`RULES.md` rule 13, `A192`).
public protocol ReleaseTransportProtocol: Sendable {
    /// `false` in tests, snapshot mode, the hidden hand, and rehearsals unless explicitly configured by a test.
    var hasAddress: Bool { get }
    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse
    /// Writes the archive to `file`, which must not exist yet, and returns the SHA-256 of what was written, in hexadecimal digits (`A193`).
    /// Exactly `package.size` bytes are taken; one more ends it.
    func download(_ package: ReleasePackage, to file: URL, progress: @escaping @Sendable (_ percent: Int) -> Void) async throws -> String
}

extension ReleaseTransportProtocol {
    public func download(_ package: ReleasePackage, to file: URL, progress: @escaping @Sendable (_ percent: Int) -> Void) async throws -> String {
        throw ReleaseTransportError.noAddress
    }
}

/// Result of parsing a GitHub `/releases/latest` 200 OK JSON payload.
public enum GitHubReleaseParseResult: Sendable, Hashable {
    case release(ReleaseInfo)
    /// Draft, prerelease, or tag that is not three integers — ignored and logged.
    case ignored(reason: String)
    /// Malformed JSON or unexpected payload shape.
    case invalidJSON(String)
}

/// Pure decoder for GitHub `/releases/latest` JSON and rate-limit headers (`A192`).
public enum GitHubReleaseParser: Sendable {
    /// Maximum rate-limit wait honored from server headers (24 hours).
    public static let maxRateLimitWaitSeconds: TimeInterval = 24 * 3_600

    private struct AssetPayload: Decodable {
        let name: String?
        let size: Int64?
        let digest: String?
        let browser_download_url: String?
    }

    private struct ReleasePayload: Decodable {
        let tag_name: String?
        let draft: Bool?
        let prerelease: Bool?
        let html_url: String?
        let body: String?
        let assets: [AssetPayload]?
    }

    public static func parse(_ data: Data) -> GitHubReleaseParseResult {
        guard !data.isEmpty else {
            return .invalidJSON("empty body")
        }
        let payload: ReleasePayload
        do {
            payload = try JSONDecoder().decode(ReleasePayload.self, from: data)
        } catch {
            return .invalidJSON(error.localizedDescription)
        }
        if payload.draft == true {
            return .ignored(reason: "draft")
        }
        if payload.prerelease == true {
            return .ignored(reason: "prerelease")
        }
        guard let rawTag = payload.tag_name else {
            return .invalidJSON("missing tag_name")
        }
        guard let version = AppVersion(parsing: rawTag) else {
            return .ignored(reason: "invalid-tag:\(rawTag)")
        }
        let fallbackURL = ReleaseHostPolicy.allReleasesPageURL
        let pageURL: URL
        if let rawURL = payload.html_url,
           let parsed = URL(string: rawURL),
           ReleaseHostPolicy.isAllowedBrowserURL(parsed) {
            pageURL = parsed
        } else if let fallbackURL {
            pageURL = fallbackURL
        } else {
            return .invalidJSON("invalid page URL")
        }
        let package = installablePackage(in: payload.assets ?? [], version: version)
        let sizeBytes = package?.size ?? preferredAssetSize(in: payload.assets ?? [])
        let notes = ReleaseNotesParser.parse(payload.body ?? "")
        return .release(ReleaseInfo(
            version: version,
            tag: rawTag,
            sizeBytes: sizeBytes,
            pageURL: pageURL,
            notes: notes,
            package: package
        ))
    }

    /// The one `.zip` of the release. Of several only the one that is called after the version counts.
    private static func installablePackage(in assets: [AssetPayload], version: AppVersion) -> ReleasePackage? {
        let archives = assets.compactMap { asset -> ReleasePackage? in
            guard let name = asset.name, name.lowercased().hasSuffix(".zip"), let size = asset.size, size > 0,
                  let url = asset.browser_download_url.flatMap({ URL(string: $0) }), ReleasePackage.isAllowed(url) else { return nil }
            return ReleasePackage(name: name, url: url, size: size, sha256: ReleasePackage.sha256(fromDigest: asset.digest))
        }
        if archives.count == 1 { return archives[0] }
        let named = archives.filter { $0.name == "Keel-\(version.displayString).zip" }
        return named.count == 1 ? named[0] : nil
    }

    private static func preferredAssetSize(in assets: [AssetPayload]) -> Int64? {
        let positive = assets.filter { ($0.size ?? 0) > 0 }
        if let dmg = positive.first(where: { $0.name?.lowercased().hasSuffix(".dmg") == true }) {
            return dmg.size
        }
        if let zip = positive.first(where: { $0.name?.lowercased().hasSuffix(".zip") == true }) {
            return zip.size
        }
        if let pkg = positive.first(where: { $0.name?.lowercased().hasSuffix(".pkg") == true }) {
            return pkg.size
        }
        return positive.first?.size
    }

    /// Computes when the client may ask GitHub again after a `403` or `429` response (`Retry-After` or `X-RateLimit-Reset`).
    public static func retryDate(from headers: [String: String], now: Date) -> Date? {
        var lower: [String: String] = [:]
        for (k, v) in headers {
            lower[k.lowercased()] = v
        }
        if let retryAfter = lower["retry-after"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !retryAfter.isEmpty {
            if let seconds = Double(retryAfter), seconds.isFinite, seconds >= 0 {
                let clamped = min(maxRateLimitWaitSeconds, max(1, seconds))
                return now.addingTimeInterval(clamped)
            }
            if let date = parseHTTPDate(retryAfter), date > now {
                let delta = min(maxRateLimitWaitSeconds, date.timeIntervalSince(now))
                return now.addingTimeInterval(delta)
            }
        }
        if let resetRaw = lower["x-ratelimit-reset"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let epoch = Double(resetRaw), epoch.isFinite {
            let date = Date(timeIntervalSince1970: epoch)
            if date > now {
                let delta = min(maxRateLimitWaitSeconds, date.timeIntervalSince(now))
                return now.addingTimeInterval(delta)
            }
        }
        return nil
    }

    private static func parseHTTPDate(_ value: String) -> Date? {
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                return date
            }
        }
        return nil
    }
}
