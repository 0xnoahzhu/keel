import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// UI, VoiceOver, both languages, light/dark and narrow preview tests for the options & dividends line (`A238`).
@Suite("Using the app A238: diluted cost with options and dividends")
@MainActor
struct UsingDilutedCostExtrasA238Tests {
    private final class GroundHost: NSView {
        let theme: KeelTheme
        init(frame: CGRect, theme: KeelTheme = .default) {
            self.theme = theme
            super.init(frame: frame)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            theme.background.setFill()
            bounds.fill()
        }
    }

    @Test("Preview Details shows With options and dividends in English and Chinese with VoiceOver, while head and column stay 145.46")
    func previewBothLanguagesAndVoiceOver() async throws {
        // English
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees("Diluted cost 145.46"))
            try await user.click("Diluted cost 145.46")
            #expect(await user.nowSees("How the diluted cost came about"))
            #expect(user.sees("With options and dividends 145.49: Options \u{2212}143.90, dividends +127.50."))
            // "Options and dividends are not counted." is gone.
            #expect(!user.sees("Options and dividends are not counted."))
            #expect(user.sees("Dec 1 \u{2013} Dec 3 are not imported yet."))
        }

        // Simplified Chinese
        try await AppUser.opensKeel { user in
            try await user.store.setLanguage(.simplifiedChinese)
            await user.settle()
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            // "Diluted cost 145.46" in Simplified Chinese
            let head = "\u{644a}\u{8584}\u{6210}\u{672c} 145.46"
            #expect(await user.nowSees(Spot(stringLiteral: head)))
            try await user.click(Spot(stringLiteral: head))
            // "With options and dividends 145.49: Options -143.90, dividends +127.50." in Simplified Chinese
            let spoken = "\u{542b}\u{671f}\u{6743}\u{548c}\u{80a1}\u{606f} 145.49\u{ff1a}\u{671f}\u{6743} \u{2212}143.90\u{ff0c}\u{80a1}\u{606f} +127.50\u{3002}"
            #expect(await user.nowSees(Spot(stringLiteral: spoken)))
        }
    }

    @Test("Narrow preview, light and dark rendering draw the wrapped line with zero clipped text in both languages",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func narrowLightAndDarkNoClipping(language: AppLanguageChoice) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, initialSettings: KeelSettings(language: language)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)

        let nvda = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" })
        let cost = try #require(store.dilutedCostViewModel(of: nvda))
        let group = PeekDetailGroupViewModel(cost)
        let outDir = root.appendingPathComponent("shots", isDirectory: true)

        let moreLine = try #require(cost.lines.last)
        let moreTexts = Set([moreLine.days, moreLine.text, moreLine.value, cost.note].filter { !$0.isEmpty })
        for width in [CGFloat(PeekPanelMetrics.panelWidth), CGFloat(360)] {
            let size = CGSize(width: width, height: 320)
            let host = GroundHost(frame: CGRect(origin: .zero, size: size))
            let view = PeekDetailsScrollView(groups: [group], localizer: store.localizer, theme: .default)
            view.frame = host.bounds
            host.addSubview(view)
            host.layoutSubtreeIfNeeded()

            DrawnTextRecorder.start()
            let rendered = try OffscreenRenderer.renderLightAndDark(
                view: host, size: size, scale: 2, to: outDir, name: "a238-\(language.rawValue)-\(Int(width))"
            )
            let drawn = DrawnTextRecorder.stop()

            #expect(rendered.lightMetrics.meanBrightness - rendered.darkMetrics.meanBrightness >= 20)
            #expect(drawn.contains { $0.text == moreLine.days })
            #expect(drawn.contains { $0.text == moreLine.text })
            #expect(drawn.contains { $0.text == "145.49" })
            if width >= CGFloat(PeekPanelMetrics.panelWidth) {
                let clipped = drawn.filter { $0.isCutOff }
                #expect(clipped.isEmpty, "Clipped text at width \(width): \(clipped)")
            } else {
                let moreClipped = drawn.filter { $0.isCutOff && moreTexts.contains($0.text) }
                #expect(moreClipped.isEmpty, "Clipped options/dividends line at width \(width): \(moreClipped)")
            }
        }

        await store.shutdown()
    }

    @Test("Option mismatch line and Open options note appear in Details and render cleanly when narrow")
    func optionMismatchAndOpenOptionsInDetails() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        try await AppUser.opensKeel { user in
            let stock = try Position(accountId: "DU0000000", contract: .stock("NFLX"), quantity: 100, averagePrice: 100)
            let openCall = try Position(
                accountId: "DU0000000",
                contract: try Contract.option(underlying: "NFLX", expiry: "20261218", strike: 110, right: .call),
                quantity: 2, averagePrice: 5
            )
            let csv = StatementWriter(
                period: "January 2, 2026 - December 3, 2026",
                generated: "2026-12-04, 06:00:00 EST",
                rows: [
                    .init(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0"),
                    .option("NFLX 20NOV26 110 C", "2026-04-10, 10:00:00", "-1", "8.00", commission: "-1", code: "C")
                ],
                stocks: [("NFLX", "15124833")]
            ).data
            #expect(await user.store.tradeHistory.importStatement(csv))
            user.broker.publishForTests([.positionsUpdated(accountId: "DU0000000", positions: [stock, openCall])])
            await user.store.flushBrokerEvents()
            await user.settle()

            try await user.click(.row("NFLX", in: PortfolioTableView.self))
            await user.press(.space)
            try await user.click("Diluted cost 100.00")
            #expect(await user.nowSees("With options: Option trades do not add up. Import earlier statements."))
            #expect(user.sees("Open options are not counted."))

            // Full and narrow render of mismatch line + note have zero clipping on the line and note.
            let cost = try #require(user.store.dilutedCostViewModel(of: stock))
            let moreLine = try #require(cost.lines.last)
            let moreTexts = Set([moreLine.days, moreLine.text, moreLine.value, cost.note].filter { !$0.isEmpty })
            let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a238-narrow-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: outDir) }
            for width in [CGFloat(PeekPanelMetrics.panelWidth), CGFloat(360)] {
                let size = CGSize(width: width, height: 320)
                let host = GroundHost(frame: CGRect(origin: .zero, size: size))
                let view = PeekDetailsScrollView(groups: [PeekDetailGroupViewModel(cost)], localizer: user.store.localizer, theme: .default)
                view.frame = host.bounds
                host.addSubview(view)
                host.layoutSubtreeIfNeeded()
                DrawnTextRecorder.start()
                _ = try OffscreenRenderer.renderLightAndDark(view: host, size: size, scale: 2, to: outDir, name: "a238-mismatch-\(Int(width))")
                let drawn = DrawnTextRecorder.stop()
                if width >= CGFloat(PeekPanelMetrics.panelWidth) {
                    let clipped = drawn.filter { $0.isCutOff }
                    #expect(clipped.isEmpty, "Clipped text at width \(width): \(clipped)")
                } else {
                    let moreClipped = drawn.filter { $0.isCutOff && moreTexts.contains($0.text) }
                    #expect(moreClipped.isEmpty, "Clipped mismatch line/note at width \(width): \(moreClipped)")
                }
            }
        }
    }
}
