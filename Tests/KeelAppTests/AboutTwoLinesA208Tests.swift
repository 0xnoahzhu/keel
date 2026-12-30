// Texts in Simplified Chinese are written as \u{...} escapes per Rule 9.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

/// The version has one line of About and the state the next one, and nothing moves while the state changes (`PLAN.md` A208).
@Suite("A208: the two lines of About", .serialized)
@MainActor
struct AboutTwoLinesA208Tests {
    @Test("Every state has the same places, at every width, in both languages and with every clock", arguments: [280, 320, 380, 440, 520] as [CGFloat])
    func nothingMoves(width: CGFloat) throws {
        let now = TradeDate(year: 2026, month: 12, day: 27).easternDate(hour: 22, minute: 1)
        let release = ReleaseInfo(
            version: try #require(AppVersion(parsing: "0.0.2")), tag: "v0.0.2", sizeBytes: 18_400_000,
            pageURL: try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2")), notes: .empty
        )
        let states: [ReleaseUpdateState] = [
            .idle(lastCheckedAt: nil), .idle(lastCheckedAt: now), .idle(lastCheckedAt: now.addingTimeInterval(-86_400)), .checking,
            .upToDate(checkedAt: now), .upToDate(checkedAt: now.addingTimeInterval(-86_400)), .offline, .available(release),
            .downloading(release, percent: 55), .ready(release), .reopening(release),
            .refused(release, .notVerified), .refused(release, .noSpace), .refused(release, .notAllowed)
        ]
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            for zone in [TimeZoneChoice.newYork, .hongKong] {
                for format in [TimeFormatChoice.hour12, .hour24] {
                    let localizer = Localizer(language: language, clock: ShownClock(zone: zone, format: format))
                    let version = try #require(AppVersion(parsing: "0.0.1"))
                    let models = states.map { AboutPagePresentation.build(currentVersion: version, state: $0, localizer: localizer, now: now) }
                    let view = SettingsAboutView(model: models[0], theme: .default, onPrimaryAction: {}, onOpenAllVersions: {})
                    var places: Set<[CGFloat]> = []
                    for (state, model) in zip(states, models) {
                        view.apply(model)
                        let m = view.computeMetrics(forWidth: width)
                        places.insert([m.topBox.height, m.titleRect.minY, m.versionRect.minY, m.statusRect.minY, m.buttonRect.midY, m.buttonRect.maxX, m.linkBox.minY])
                        #expect(m.versionRect.maxY <= m.statusRect.minY && m.statusRect.maxY <= m.topBox.maxY)
                        #expect(!m.buttonRect.intersects(m.statusRect) && !m.buttonRect.intersects(m.versionRect), "\(width) \(language) \(state)")
                        #expect(model.versionText.contains("0.0.1") && !model.versionText.contains("\u{00B7}"))
                        #expect(model.statusText?.contains("\u{00B7}") != true)
                    }
                    #expect(places.count == 1, "\(width) \(language) \(zone) \(format): \(places)")
                }
            }
        }
    }

    @Test("Pictures of About after a click on All Versions on GitHub, dark and light, wide and narrow")
    func pictures() async throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await AppUser.opensKeel { user in
            try await user.chooses("Keel", "About Keel")
            let window = try #require(await user.opensWindow("settings"))
            await user.turns(to: window)
            let now = TradeDate(year: 2026, month: 12, day: 27).easternDate(hour: 22, minute: 1)
            user.clock.setWallClock(to: now, passed: .zero)
            for (language, zone, format) in [
                (AppLanguageChoice.english, TimeZoneChoice.newYork, TimeFormatChoice.hour12),
                (.simplifiedChinese, .newYork, .hour12), (.english, .hongKong, .hour24)
            ] {
                try await user.store.changeSetting(.language(language))
                try await user.store.changeSetting(.timeZone(zone))
                try await user.store.changeSetting(.timeFormat(format))
                user.store.releaseUpdate.setStateForPreview(.upToDate(checkedAt: now))
                await user.settle()
                let about = try #require(user.controller.settingsWindowController.aboutView)
                try await user.click(.view(about.allVersionsLinkView))
                try await user.hover(over: .at(300, 12))
                for (name, theme) in [("dark", AppearanceThemeChoice.dark), ("light", .light)] {
                    try await user.store.changeSetting(.theme(theme))
                    await user.settle()
                    try user.takesPicture(to: folder.appendingPathComponent("a208-about-\(language)-\(zone)-\(name).png"))
                }
            }
        }
    }
}
