import Foundation
import Testing
@testable import KeelDomain

@Suite("A192: release versions, notes parser, host policy, and GitHub JSON decoding")
struct ReleaseUpdateA192Tests {
    // MARK: - Versions (Point 5)

    @Test("Version parsing accepts three numbers with optional leading v, compares numerically, and rejects everything else")
    func versionParsingAndComparison() throws {
        let v001 = try #require(AppVersion(parsing: "0.0.1"))
        let v002 = try #require(AppVersion(parsing: "v0.0.2"))
        let v009 = try #require(AppVersion(parsing: "0.0.9"))
        let v0010 = try #require(AppVersion(parsing: "v0.0.10"))
        let v010 = try #require(AppVersion(parsing: "0.1.0"))
        let v100 = try #require(AppVersion(parsing: "V1.0.0"))

        #expect(v001.displayString == "0.0.1")
        #expect(v002.displayString == "0.0.2")
        #expect(v0010.displayString == "0.0.10")
        #expect(v001 < v002)
        #expect(v009 < v0010)
        #expect(v0010 < v010)
        #expect(v010 < v100)
        #expect(!(v0010 < v009))

        for invalid in ["1.0", "v1.0", "garbage", "", "v", "0.0.1.0", "v0.0.2-beta.1", "vv0.0.2", "0.-1.0", " 0.0.2", "0.0.2 "] {
            #expect(AppVersion(parsing: invalid) == nil, "Expected '\(invalid)' to be rejected")
        }
    }

    // MARK: - Host Policy (Point 4)

    @Test("Host policy allows https on api.github.com, github.com, and *.githubusercontent.com only")
    func hostPolicy() throws {
        let allowed = [
            "https://api.github.com/repos/0xnoahzhu/keel/releases/latest",
            "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2",
            "https://objects.githubusercontent.com/releases/Keel-0.0.2.dmg",
            "https://release-assets.githubusercontent.com/some/path"
        ]
        for raw in allowed {
            let url = try #require(URL(string: raw))
            #expect(ReleaseHostPolicy.isAllowedTransportURL(url), "Expected allowed: \(raw)")
        }

        let refused = [
            "http://api.github.com/repos/0xnoahzhu/keel/releases/latest",
            "http://github.com/0xnoahzhu/keel/releases",
            "http://objects.githubusercontent.com/a",
            "https://githubusercontent.com/a",
            "https://evilgithubusercontent.com/a",
            "https://api.github.com.evil.example/a",
            "https://example.com/releases/latest",
            "ftp://github.com/a",
            "file:///tmp/release.json"
        ]
        for raw in refused {
            let url = try #require(URL(string: raw))
            #expect(!ReleaseHostPolicy.isAllowedTransportURL(url), "Expected refused: \(raw)")
        }

        #expect(ReleaseHostPolicy.isAllowedBrowserURL(try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2"))))
        #expect(!ReleaseHostPolicy.isAllowedBrowserURL(try #require(URL(string: "http://github.com/0xnoahzhu/keel/releases"))))
        #expect(!ReleaseHostPolicy.isAllowedBrowserURL(try #require(URL(string: "https://evil.example/keel"))))
    }

    // MARK: - Release Notes Parser (Point 6)

    @Test("Both languages, reversed order, CRLF, case/space-insensitive headings, and bullet styles")
    func notesBothReversedCRLFAndHeadings() {
        let zhHeading = "\u{4E2D}\u{6587}" // Chinese
        let zhLine1 = "\u{641C}\u{7D22}\u{652F}\u{6301}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}" // Search finds pages and settings
        let zhLine2 = "\u{65B0}\u{589E}\u{65F6}\u{533A}\u{4E0E} 24 \u{5C0F}\u{65F6}\u{5236}" // Added timezone and 24-hour clock

        let body = "##   english  \r\n- Search finds pages and settings too\r\n* Choose the time zone\r\n\r\n##  \(zhHeading)  \r\n* \(zhLine1)\r\n- \(zhLine2)\r\n"
        let notes = ReleaseNotesParser.parse(body)
        #expect(notes.english == ["Search finds pages and settings too", "Choose the time zone"])
        #expect(notes.chinese == [zhLine1, zhLine2])
        #expect(notes.items(preferringChinese: false) == notes.english)
        #expect(notes.items(preferringChinese: true) == notes.chinese)

        // Order turned round (Chinese before English) with mixed case
        let reversed = "## \(zhHeading)\n- \(zhLine1)\n\n## ENGLISH\n- Search finds pages\n"
        let reversedNotes = ReleaseNotesParser.parse(reversed)
        #expect(reversedNotes.english == ["Search finds pages"])
        #expect(reversedNotes.chinese == [zhLine1])
    }

    @Test("Missing or empty language falls back to the other; neither yields empty list")
    func notesSingleLanguageFallbackAndEmpty() {
        let zhHeading = "\u{4E2D}\u{6587}" // Chinese
        let zhOnlyLine = "\u{4EC5}\u{4E2D}\u{6587}\u{8BF4}\u{660E}" // Chinese-only note

        let englishOnly = ReleaseNotesParser.parse("## English\n- Feature one\n\n## \(zhHeading)\n")
        #expect(englishOnly.english == ["Feature one"])
        #expect(englishOnly.chinese.isEmpty)
        #expect(englishOnly.items(preferringChinese: true) == ["Feature one"])

        let chineseOnly = ReleaseNotesParser.parse("## \(zhHeading)\n- \(zhOnlyLine)\n")
        #expect(chineseOnly.english.isEmpty)
        #expect(chineseOnly.chinese == [zhOnlyLine])
        #expect(chineseOnly.items(preferringChinese: false) == [zhOnlyLine])

        let neither = ReleaseNotesParser.parse("Just a plain paragraph with no headings.")
        #expect(neither.isEmpty)
        #expect(neither.items(preferringChinese: false).isEmpty)
        #expect(neither.items(preferringChinese: true).isEmpty)
    }

    @Test("More than 5 lines capped at 5; very long lines capped at 80 characters")
    func notesLimitsCountAndLength() {
        let longLine = String(repeating: "a", count: 120)
        let body = """
        ## English
        - First item
        - Second item
        - Third item
        - Fourth item
        - Fifth item: \(longLine)
        - Sixth item should be dropped
        - Seventh item should be dropped
        """
        let notes = ReleaseNotesParser.parse(body)
        #expect(notes.english.count == 5)
        #expect(notes.english[0] == "First item")
        #expect(notes.english[4].count <= 80)
        #expect(notes.english[4].hasSuffix("\u{2026}"))
    }

    @Test("Nested lists are ignored; Markdown formatting and HTML are reduced to plain text")
    func notesNestedListsMarkdownAndHTML() {
        let body = """
        ## English
        - **Bold** `code` and [a link](https://evil.example/path) plus ![alt text](https://evil.example/pic.png)
          - nested dash item ignored
            * deeply nested star item ignored
        \t- tab nested item ignored
        - <b>HTML bold</b> <a href="https://evil.example">safe label</a> &amp; *italic*
        - <script>alert("xss")</script>Real feature after script
        - <img src="x" onerror="alert(1)">
        - Compare x < 5 and y > 3
        ## Other Section
        - Must not bleed into English
        """
        let notes = ReleaseNotesParser.parse(body)
        #expect(notes.english == [
            "Bold code and a link plus alt text",
            "HTML bold safe label & italic",
            "Real feature after script",
            "Compare x < 5 and y > 3"
        ])
        for line in notes.english {
            #expect(!line.contains("https://"))
            #expect(!line.contains("**"))
            #expect(!line.contains("`"))
            #expect(!line.contains("<script"))
            #expect(!line.contains("<a "))
            #expect(!line.contains("alert("))
        }
    }

    // MARK: - GitHub JSON & Rate-Limit Headers (Points 3, 4, 5)

    @Test("GitHub release JSON handles valid release, draft, prerelease, invalid tags, broken JSON, and asset size")
    func githubReleaseJSONParsing() throws {
        let validJSON = Data(#"""
        {
          "tag_name": "v0.0.2",
          "draft": false,
          "prerelease": false,
          "html_url": "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2",
          "body": "## English\n- Search finds pages\n## \u4e2d\u6587\n- \u641c\u7d22\u652f\u6301\u9875\u9762",
          "assets": [
            { "name": "checksums.txt", "size": 256 },
            { "name": "Keel-0.0.2.dmg", "size": 18400000 }
          ]
        }
        """#.utf8)
        guard case .release(let info) = GitHubReleaseParser.parse(validJSON) else {
            Issue.record("Expected valid release")
            return
        }
        #expect(info.version == AppVersion(parsing: "0.0.2"))
        #expect(info.formattedSize == "18.4 MB")
        #expect(info.pageURL.absoluteString == "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2")
        #expect(info.notes.english == ["Search finds pages"])
        #expect(info.notes.chinese == ["\u{641C}\u{7D22}\u{652F}\u{6301}\u{9875}\u{9762}"])

        // Draft and prerelease never count.
        let draftJSON = Data(#"{"tag_name":"v0.0.3","draft":true,"prerelease":false}"#.utf8)
        #expect(GitHubReleaseParser.parse(draftJSON) == .ignored(reason: "draft"))
        let preJSON = Data(#"{"tag_name":"v0.0.3","draft":false,"prerelease":true}"#.utf8)
        #expect(GitHubReleaseParser.parse(preJSON) == .ignored(reason: "prerelease"))

        // Invalid tags are ignored (not 3 numbers).
        let twoPartJSON = Data(#"{"tag_name":"1.0","draft":false,"prerelease":false}"#.utf8)
        #expect(GitHubReleaseParser.parse(twoPartJSON) == .ignored(reason: "invalid-tag:1.0"))
        let garbageTagJSON = Data(#"{"tag_name":"garbage","draft":false,"prerelease":false}"#.utf8)
        #expect(GitHubReleaseParser.parse(garbageTagJSON) == .ignored(reason: "invalid-tag:garbage"))

        // Broken JSON.
        if case .invalidJSON = GitHubReleaseParser.parse(Data("{not valid".utf8)) {
            // expected
        } else {
            Issue.record("Expected invalidJSON")
        }

        // Disallowed html_url falls back to the canonical GitHub releases page.
        let evilURLJSON = Data(#"{"tag_name":"v0.0.2","draft":false,"prerelease":false,"html_url":"https://evil.example/phish"}"#.utf8)
        guard case .release(let safeInfo) = GitHubReleaseParser.parse(evilURLJSON) else {
            Issue.record("Expected release with fallback URL")
            return
        }
        #expect(safeInfo.pageURL.absoluteString == ReleaseHostPolicy.allReleasesURLString)
    }

    @Test("Rate-limit headers parse Retry-After seconds, Retry-After HTTP-date, and X-RateLimit-Reset")
    func rateLimitHeaderParsing() throws {
        let now = TestClock.canonicalNow
        let bySeconds = try #require(GitHubReleaseParser.retryDate(from: ["Retry-After": "120"], now: now))
        #expect(abs(bySeconds.timeIntervalSince(now) - 120) < 0.1)

        let resetEpoch = Int(now.timeIntervalSince1970) + 600
        let byReset = try #require(GitHubReleaseParser.retryDate(from: ["X-RateLimit-Reset": "\(resetEpoch)"], now: now))
        #expect(abs(byReset.timeIntervalSince(now) - 600) < 1.0)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let future = now.addingTimeInterval(300)
        let byDate = try #require(GitHubReleaseParser.retryDate(from: ["Retry-After": formatter.string(from: future)], now: now))
        #expect(abs(byDate.timeIntervalSince(now) - 300) < 2.0)
    }
}
