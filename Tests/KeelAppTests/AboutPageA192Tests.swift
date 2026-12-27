// Texts in Simplified Chinese are written as \u{...} escapes per Rule 9.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

@Suite("A192: Settings > About page interaction, live language switch, and state pictures", .serialized)
@MainActor
struct AboutPageA192Tests {
    private static func prototypeRelease() throws -> ReleaseInfo {
        ReleaseInfo(
            version: try #require(AppVersion(parsing: "0.0.2")),
            tag: "v0.0.2",
            sizeBytes: 18_400_000,
            pageURL: try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2")),
            notes: ReleaseNotes(
                english: [
                    "Search finds pages and settings too",
                    "Choose the time zone and the 12 or 24-hour clock",
                    "30 styles of result cards"
                ],
                chinese: [
                    "\u{641C}\u{7D22}\u{652F}\u{6301}\u{67E5}\u{627E}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}",
                    "\u{53EF}\u{9009}\u{62E9}\u{65F6}\u{533A}\u{4EE5}\u{53CA} 12 \u{6216} 24 \u{5C0F}\u{65F6}\u{5236}",
                    "30 \u{79CD}\u{6210}\u{7EE9}\u{5361}\u{6837}\u{5F0F}"
                ]
            )
        )
    }

    @Test("Menus open About, live language switch updates About and notes immediately, and links open through URLOpener")
    func menuLanguageSwitchAndLinks() async throws {
        try await AppUser.opensKeel { user in
            let opener = try #require(user.store.effects.urlOpener as? SilentURLOpener)
            // 1. Keel › About Keel opens Settings › About (no separate About window)
            try await user.chooses("Keel", "About Keel")
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            await user.settle()
            #expect(user.controller.settingsWindowController.viewModel.pane == .about)
            let aboutView = try #require(user.controller.settingsWindowController.aboutView)
            #expect(aboutView.actionButton.title == "Check for Updates")

            // 2. Show available release and verify live language switch with page open
            let release = try Self.prototypeRelease()
            user.store.releaseUpdate.setStateForPreview(.available(release))
            await user.settle()
            #expect(aboutView.actionButton.title == "Update")
            #expect(aboutView.actionButton.role == .primary)
            let enTexts = user.drawnTexts(in: aboutView).map(\.text)
            #expect(enTexts.contains { $0.contains("0.0.2 is available, 18.4 MB") })
            #expect(enTexts.contains("Search finds pages and settings too"))
            #expect(enTexts.contains("All Versions on GitHub"))

            // Switch to Simplified Chinese while About stays open
            try await user.store.changeSetting(.language(.simplifiedChinese))
            await user.settle()
            #expect(aboutView.actionButton.title == "\u{66F4}\u{65B0}") // Update
            let zhTexts = user.drawnTexts(in: aboutView).map(\.text)
            #expect(zhTexts.contains { $0.contains("0.0.2 \u{53EF}\u{7528}\u{FF0C}18.4 MB") })
            #expect(zhTexts.contains("\u{641C}\u{7D22}\u{652F}\u{6301}\u{67E5}\u{627E}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}"))
            #expect(zhTexts.contains("GitHub \u{4E0A}\u{7684}\u{6240}\u{6709}\u{7248}\u{672C}"))

            // Switch back to English and click Update + All Versions through real UI mouse events
            try await user.store.changeSetting(.language(.english))
            await user.settle()
            try await user.click("Update")
            try await user.click("All Versions on GitHub")
            #expect(opener.openedURLs.map(\.absoluteString) == [
                "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2",
                "https://github.com/0xnoahzhu/keel/releases"
            ])

            // 3. Keel › Check for Updates… opens About and runs a check (no address -> offline, 0 bytes)
            settingsWin.close()
            await user.settle()
            try await user.chooses("Keel", "Check for Updates\u{2026}")
            let reopened = try #require(await user.opensWindow("settings"))
            await user.turns(to: reopened)
            await user.settle()
            #expect(user.controller.settingsWindowController.viewModel.pane == .about)
            #expect(await user.waits { user.store.releaseUpdate.state == .offline })
            await user.settle()
            #expect(user.controller.settingsWindowController.aboutView?.actionButton.title == "Try Again")
        }
    }

    @Test("Render a192-* pictures of every state in light and dark, English and Simplified Chinese, with zero clipped text")
    func renderEveryStatePictures() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let release = try Self.prototypeRelease()
        let noNotesRelease = ReleaseInfo(
            version: release.version,
            tag: release.tag,
            sizeBytes: release.sizeBytes,
            pageURL: release.pageURL,
            notes: .empty
        )
        let checkedAt = TestClock.canonicalNow.addingTimeInterval(-32 * 60)
        let nowAt = TestClock.canonicalNow

        let states: [(name: String, state: ReleaseUpdateState)] = [
            ("idle-never", .idle(lastCheckedAt: nil)),
            ("idle-checked", .idle(lastCheckedAt: checkedAt)),
            ("checking", .checking),
            ("up-to-date", .upToDate(checkedAt: nowAt)),
            ("available", .available(release)),
            ("available-no-notes", .available(noNotesRelease)),
            ("offline", .offline),
            ("downloading", .downloading(release, percent: 55)),
            ("reopening", .reopening(release))
        ]

        for (langCode, langChoice) in [("en", AppLanguageChoice.english), ("zh", AppLanguageChoice.simplifiedChinese)] {
            let clock = TestClock()
            let broker = SimulatedBroker(clock: clock)
            let (store, dir) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                initialSettings: KeelSettings(language: langChoice),
                firstStart: DemoContent.sampleDay
            )
            defer { try? FileManager.default.removeItem(at: dir) }
            try await store.start()
            let winCtrl = MainWindowController(store: store, createLiveWindow: false)
            winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            store.openSettings(pane: .about)

            for entry in states {
                store.releaseUpdate.setStateForPreview(entry.state)
                winCtrl.syncFromStore()
                winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

                DrawnTextRecorder.start()
                let rendered = try OffscreenRenderer.renderLightAndDark(
                    view: winCtrl.settingsWindowController.embeddedCardView,
                    size: SettingsWindowController.preferredWindowSize,
                    scale: 2.0,
                    to: outDir,
                    name: "a192-\(entry.name)-\(langCode)"
                )
                let drawn = DrawnTextRecorder.stop()
                let clipped = drawn.filter(\.isCutOff)
                #expect(clipped.isEmpty, "a192-\(entry.name)-\(langCode) clipped: \(clipped.map(\.text))")
                #expect(rendered.lightMetrics.meanBrightness - rendered.darkMetrics.meanBrightness >= 20)
            }

            await winCtrl.shutdown()
            await store.shutdown()
        }
    }

    @Test("Round 2 #5: Checked at of another day fits at default and narrowest widths without clipping or overlap")
    func anotherDayFitsAtNarrowestAndDefault() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let dec4 = TestClock.canonicalNow
        let dec3_120pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 13, minute: 20)
        let narrowSize = CGSize(width: 520, height: 440) // 200 sidebar + 320 doc -> 280 About card width

        for (langCode, langChoice, expectedDay) in [
            ("en", AppLanguageChoice.english, "Dec 3"),
            ("zh", AppLanguageChoice.simplifiedChinese, "12\u{6708}3\u{65E5}")
        ] {
            for (sizeTag, cardSize) in [
                ("default", SettingsWindowController.preferredWindowSize),
                ("narrow", narrowSize)
            ] {
                let clock = TestClock(now: dec4)
                let broker = SimulatedBroker(clock: clock)
                let (store, dir) = try await KeelStore.makeIsolated(
                    broker: broker,
                    simulationControl: broker,
                    clock: clock,
                    initialSettings: KeelSettings(language: langChoice),
                    firstStart: DemoContent.sampleDay
                )
                defer { try? FileManager.default.removeItem(at: dir) }
                try await store.start()
                let winCtrl = MainWindowController(store: store, createLiveWindow: false)
                winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                store.openSettings(pane: .about)
                store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: dec3_120pm))
                winCtrl.syncFromStore()
                winCtrl.settingsWindowController.embeddedCardView.frame = CGRect(origin: .zero, size: cardSize)
                winCtrl.settingsWindowController.embeddedCardView.layoutSubtreeIfNeeded()

                let aboutView = try #require(winCtrl.settingsWindowController.aboutView)
                #expect(aboutView.model.versionLineText.contains(expectedDay), "\(langCode)-\(sizeTag): expected \(expectedDay) in \(aboutView.model.versionLineText)")

                // Verify button does not overlap icon/text column on the same row
                let btn = aboutView.actionButton.frame
                if btn.minY < 70 {
                    #expect(btn.minX >= 12 + 56 + 14 + 80 + 14, "\(langCode)-\(sizeTag): button \(btn) overlaps text column")
                }

                DrawnTextRecorder.start()
                let rendered = try OffscreenRenderer.renderLightAndDark(
                    view: winCtrl.settingsWindowController.embeddedCardView,
                    size: cardSize,
                    scale: 2.0,
                    to: outDir,
                    name: "a192-other-day-\(sizeTag)-\(langCode)"
                )
                let drawn = DrawnTextRecorder.stop()
                let clipped = drawn.filter(\.isCutOff)
                #expect(clipped.isEmpty, "a192-other-day-\(sizeTag)-\(langCode) clipped: \(clipped.map(\.text))")
                #expect(rendered.lightMetrics.meanBrightness - rendered.darkMetrics.meanBrightness >= 20)

                await winCtrl.shutdown()
                await store.shutdown()
            }
        }
    }

    @Test("Round 3 #1 & #2: About updates live when clock changes in General or chosen-zone midnight passes, and VoiceOver matches")
    func aboutFollowsGeneralClockChangesAndChosenZoneMidnight() async throws {
        // Dec 4, 2026 10:30 AM ET = Dec 4, 2026 23:30 HKT (30 min before Hong Kong midnight)
        let dec4_1030amET = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 10, minute: 30)
        try await AppUser.opensKeel { user in
            try await user.store.changeSetting(.autoLock(.never))
            user.clock.setWallClock(to: dec4_1030amET, passed: .zero)
            user.store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: dec4_1030amET))

            // 1. Open Settings › About in NY 12h
            user.store.openSettings(pane: .about)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            await user.settle()

            let aboutView = try #require(user.controller.settingsWindowController.aboutView)
            #expect(aboutView.model.versionLineText == "Version 0.0.1 \u{00B7} Checked at 10:30 AM")
            #expect(aboutView.accessibilityLabel() == "Keel Version 0.0.1 \u{00B7} Checked at 10:30 AM")

            // 2. Change Time zone to Hong Kong and format to 24-hour while About stays open -> updates live!
            try await user.store.changeSetting(.timeZone(.hongKong))
            try await user.store.changeSetting(.timeFormat(.hour24))
            await user.settle()
            #expect(aboutView.model.versionLineText == "Version 0.0.1 \u{00B7} Checked at 23:30")
            #expect(aboutView.accessibilityLabel() == "Keel Version 0.0.1 \u{00B7} Checked at 23:30")
            let drawnSameDay = user.drawnTexts(in: aboutView).map(\.text)
            #expect(drawnSameDay.contains("Version 0.0.1 \u{00B7} Checked at 23:30"))

            // 3. Advance clock by 1 hour across Hong Kong midnight (10:30 AM -> 11:30 AM NY, STILL Dec 4 in NY, NOW Dec 5 in HK!)
            user.clock.advance(seconds: 3_600)
            #expect(await user.waits {
                user.controller.settingsWindowController.aboutView?.model.versionLineText == "Version 0.0.1 \u{00B7} Checked Dec 4, 23:30"
            }, "got \(aboutView.model.versionLineText)")
            #expect(aboutView.accessibilityLabel() == "Keel Version 0.0.1 \u{00B7} Checked Dec 4, 23:30")

            // 4. Switch to Simplified Chinese while still past HK midnight
            try await user.store.changeSetting(.language(.simplifiedChinese))
            await user.settle()
            #expect(aboutView.model.versionLineText == "\u{7248}\u{672C} 0.0.1 \u{00B7} \u{5DF2}\u{4E8E} 12\u{6708}4\u{65E5} 23:30 \u{68C0}\u{67E5}")
            #expect(aboutView.accessibilityLabel() == "Keel \u{7248}\u{672C} 0.0.1 \u{00B7} \u{5DF2}\u{4E8E} 12\u{6708}4\u{65E5} 23:30 \u{68C0}\u{67E5}")

            // 5. Switch back to General -> New York 12h English -> back to About -> same day in NY!
            try await user.store.changeSetting(.language(.english))
            user.controller.settingsWindowController.viewModel.choosePane(.general)
            await user.settle()
            try await user.store.changeSetting(.timeZone(.newYork))
            try await user.store.changeSetting(.timeFormat(.hour12))
            user.controller.settingsWindowController.viewModel.choosePane(.about)
            await user.settle()
            let aboutAgain = try #require(user.controller.settingsWindowController.aboutView)
            #expect(aboutAgain.model.versionLineText == "Version 0.0.1 \u{00B7} Checked at 10:30 AM")

            // 6. Also verify Up to date across HK midnight in English
            user.clock.setWallClock(to: dec4_1030amET, passed: .zero)
            try await user.store.changeSetting(.timeZone(.hongKong))
            try await user.store.changeSetting(.timeFormat(.hour24))
            user.store.releaseUpdate.setStateForPreview(.upToDate(checkedAt: dec4_1030amET))
            await user.settle()
            #expect(aboutAgain.model.versionLineText == "Version 0.0.1 \u{00B7} Up to date at 23:30")
            user.clock.advance(seconds: 3_600)
            #expect(await user.waits {
                user.controller.settingsWindowController.aboutView?.model.versionLineText == "Version 0.0.1 \u{00B7} Up to date Dec 4, 23:30"
            }, "got \(aboutAgain.model.versionLineText)")
        }
    }

    @Test("Round 3: Render a192-zone-* pictures of About in Hong Kong 24h, today and another day, EN and ZH, zero clipped text")
    func renderZonePicturesHongKong24h() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Dec 4, 2026 1:20 PM ET = Dec 5, 2026 02:20 HKT; Dec 4, 2026 10:30 AM ET = Dec 4, 2026 23:30 HKT
        let hkNow = TestClock.canonicalNow // Dec 5, 02:52 HKT
        let hkSameDay = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 20) // Dec 5, 02:20 HKT
        let hkOtherDay = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 10, minute: 30) // Dec 4, 23:30 HKT

        let cases: [(tag: String, checkedAt: Date, expectedEN: String, expectedZH: String)] = [
            ("today", hkSameDay, "Checked at 02:20", "\u{5DF2}\u{4E8E} 02:20 \u{68C0}\u{67E5}"),
            ("other-day", hkOtherDay, "Checked Dec 4, 23:30", "\u{5DF2}\u{4E8E} 12\u{6708}4\u{65E5} 23:30 \u{68C0}\u{67E5}")
        ]

        for (langCode, langChoice) in [("en", AppLanguageChoice.english), ("zh", AppLanguageChoice.simplifiedChinese)] {
            let clock = TestClock(now: hkNow)
            let broker = SimulatedBroker(clock: clock)
            var settings = KeelSettings(language: langChoice)
            settings.timeZone = .hongKong
            settings.timeFormat = .hour24
            let (store, dir) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                initialSettings: settings,
                firstStart: DemoContent.sampleDay
            )
            defer { try? FileManager.default.removeItem(at: dir) }
            try await store.start()
            let winCtrl = MainWindowController(store: store, createLiveWindow: false)
            winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            store.openSettings(pane: .about)

            for entry in cases {
                store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: entry.checkedAt))
                winCtrl.syncFromStore()
                winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

                let aboutView = try #require(winCtrl.settingsWindowController.aboutView)
                let expected = langChoice == .english ? entry.expectedEN : entry.expectedZH
                #expect(aboutView.model.statusText == expected, "a192-zone-\(entry.tag)-\(langCode): got \(aboutView.model.statusText ?? "nil")")

                DrawnTextRecorder.start()
                let rendered = try OffscreenRenderer.renderLightAndDark(
                    view: winCtrl.settingsWindowController.embeddedCardView,
                    size: SettingsWindowController.preferredWindowSize,
                    scale: 2.0,
                    to: outDir,
                    name: "a192-zone-\(entry.tag)-\(langCode)"
                )
                let drawn = DrawnTextRecorder.stop()
                let clipped = drawn.filter(\.isCutOff)
                #expect(clipped.isEmpty, "a192-zone-\(entry.tag)-\(langCode) clipped: \(clipped.map(\.text))")
                #expect(rendered.lightMetrics.meanBrightness - rendered.darkMetrics.meanBrightness >= 20)
            }

            await winCtrl.shutdown()
            await store.shutdown()
        }
    }

    @Test("A206: a day does not break in two at the end of a line")
    func daysStayWhole() {
        #expect(SettingsAboutView.withWholeDays("Version 0.0.1 \u{00B7} Checked Dec 3, 1:20 PM") == "Version 0.0.1 \u{00B7} Checked Dec\u{00A0}3, 1:20 PM")
        #expect(SettingsAboutView.withWholeDays("0.0.2 is available, 12 MB") == "0.0.2 is available, 12 MB")
    }
}
