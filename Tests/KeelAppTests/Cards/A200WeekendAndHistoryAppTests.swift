import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

private typealias Row = StatementWriter.Row

/// Step A200 Parts 3 & 4 window tests, regular-hours History page byte-for-byte comparison, and pictures
/// (`a200-weekend-*`, `a200-history-*`).
@Suite("KeelApp A200: weekend card and History parity through the window", .serialized)
@MainActor
struct A200WeekendAndHistoryAppTests {
    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate {
        TradeDate(year: y, month: m, day: d)
    }

    private static var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private static func statementData(_ rows: [Row], period: String, generated: String, account: String = OtherMarketBroker.accountId.text) -> Data {
        StatementWriter(
            account: account,
            period: period,
            generated: generated,
            rows: rows,
            stocks: [("AAPL", "265598"), ("NVDA", "4815747"), ("MSFT", "272093")]
        ).data
    }

    private static func makeWindow(
        now: Date,
        language: AppLanguageChoice,
        size: CGSize = CGSize(width: 1_280, height: 820),
        clearExecutions: Bool = true
    ) async throws -> (KeelStore, OtherMarketBroker, MainWindowController, URL) {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        if clearExecutions {
            await broker.setExecutions([])
        }
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a200-app")
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: DiskStore(rootDirectory: root),
            effects: .silent(),
            firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA"])])
        )
        try await store.start()
        if language != .english {
            try await store.setLanguage(language)
        }
        await store.selectSymbol("ZZTA")
        await store.market.settled()
        let controller = MainWindowController(store: store)
        controller.window?.setContentSize(size)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return (store, broker, controller, root)
    }

    // MARK: - Regular-hours History page byte-for-byte check (EN & ZH)

    @Test("A200 part 4: History page with regular-hours-only trades is byte-identical before and after in English and Chinese", .timeLimit(.minutes(3)))
    func part4RegularHoursHistoryByteIdentical() async throws {
        let dir = Self.picturesDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let regularRows: [Row] = [
            Row(symbol: "AAPL", time: "2026-09-10, 10:00:00", quantity: "100", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-09-21, 14:30:00", quantity: "-100", price: "212", commission: "-1", profit: "1198", code: "C"),
            Row(symbol: "NVDA", time: "2026-10-05, 11:15:00", quantity: "50", price: "120", commission: "-1"),
            Row(symbol: "NVDA", time: "2026-10-19, 15:00:00", quantity: "-50", price: "135", commission: "-1", profit: "748", code: "C"),
            Row(symbol: "MSFT", time: "2026-11-12, 10:30:00", quantity: "30", price: "410", commission: "-1"),
            Row(symbol: "MSFT", time: "2026-12-01, 13:45:00", quantity: "-30", price: "400", commission: "-1", profit: "-302", code: "C")
        ]
        let regNow = Self.day(2026, 12, 4).easternDate(hour: 11, minute: 30)

        for (language, code) in [(AppLanguageChoice.english, "en"), (.simplifiedChinese, "zh")] {
            let (store, _, controller, root) = try await Self.makeWindow(now: regNow, language: language, clearExecutions: true)
            defer {
                controller.window?.orderOut(nil)
                try? FileManager.default.removeItem(at: root)
            }
            #expect(await store.tradeHistory.importStatement(Self.statementData(
                regularRows, period: "September 1, 2026 - December 3, 2026", generated: "2026-12-04, 06:00:00 EST"
            )))
            store.tradeHistory.closeNote()
            await store.navigate(to: .history)
            await store.market.settled()
            let historyView = controller.historyPageViewController.historyView
            historyView.frame = CGRect(origin: .zero, size: CGSize(width: 1_200, height: 760))
            historyView.show(store)
            historyView.layoutSubtreeIfNeeded()
            let png = try OffscreenRenderer.renderPNGData(
                view: historyView, size: CGSize(width: 1_200, height: 760), appearance: .darkAqua, scale: 2
            )
            let beforeURL = dir.appendingPathComponent("a200-history-regular-before-\(code).png")
            let afterURL = dir.appendingPathComponent("a200-history-regular-after-\(code).png")
            // Only on request: a picture of an earlier version is not to be left lying about and compared with every later one.
            if ProcessInfo.processInfo.environment["KEEL_A200_COMPARE"] == nil || !FileManager.default.fileExists(atPath: beforeURL.path) {
                try png.write(to: beforeURL)
            } else {
                try png.write(to: afterURL)
                let beforeData = try Data(contentsOf: beforeURL)
                #expect(png == beforeData, "Regular-hours History page [\(code)] differed byte-for-byte (before=\(beforeData.count)B, after=\(png.count)B)")
            }
            await store.shutdown()
        }
    }

    // MARK: - Part 3 window test: History open on Saturday Dec 26 afternoon -> Make Card… -> All time

    @Test("A200 part 3 window test: History open on Saturday Dec 26 afternoon, Make Card, All time says Dec 26 in foot, span, VoiceOver, and file name", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func part3WindowHistorySaturdayAllTimeCard(language: AppLanguageChoice) async throws {
        let isZh = language == .simplifiedChinese
        let satAfternoon = Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0)
        let (store, broker, controller, root) = try await Self.makeWindow(now: satAfternoon, language: language)
        defer {
            controller.window?.orderOut(nil)
            try? FileManager.default.removeItem(at: root)
        }
        let rows: [Row] = [
            Row(symbol: "AAPL", time: "2026-12-01, 10:00:00", quantity: "10", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-12-10, 14:00:00", quantity: "-10", price: "215", commission: "-1", profit: "148", code: "C")
        ]
        #expect(await store.tradeHistory.importStatement(Self.statementData(
            rows, period: "December 1, 2026 - December 24, 2026", generated: "2026-12-26, 06:00:00 EST"
        )))
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "sat.fill", orderId: 801, accountId: OtherMarketBroker.accountId,
            contract: try Contract.stock("NVDA"), side: .buy, quantity: 10, price: 120,
            venue: "IBEOS", timestamp: Self.day(2026, 12, 26).easternDate(hour: 13, minute: 0), commission: 1, realizedPnL: nil
        )))
        await store.flushBrokerEvents()
        await store.navigate(to: .history)
        await store.market.settled()

        // Open Make Card… via the History page button/command.
        _ = await store.dispatchCommand(.makeCard)
        let sheet = MakeCardSheet(store: store, theme: .default)
        sheet.frame = CGRect(origin: .zero, size: MakeCardView.size)
        sheet.layoutSubtreeIfNeeded()
        try await sheet.standsForItsPicture()
        defer { sheet.end() }

        let model = try #require(sheet.body.model)
        #expect(model.subject == .allTime)
        let wantDate = isZh ? "2026/12/26" : "Dec 26, 2026"
        let wantFilePart = isZh ? "2026-12-26" : "Dec 26, 2026"
        let forbid = isZh ? "2026/12/28" : "Dec 28"
        #expect(model.page.card.date == wantDate, "foot [\(language)]: '\(model.page.card.date)'")
        #expect(model.page.card.span.hasSuffix(wantDate) && !model.page.card.span.contains(forbid), "span [\(language)]: '\(model.page.card.span)'")
        #expect(model.page.card.sub.hasSuffix(wantDate) && !model.page.card.sub.contains(forbid), "sub [\(language)]: '\(model.page.card.sub)'")
        #expect(model.page.options.alt.contains(wantDate) && !model.page.options.alt.contains(forbid), "VoiceOver [\(language)]: '\(model.page.options.alt)'")
        let fileName = MakeCardSheet.fileName(model.page)
        #expect(fileName.contains(wantFilePart) && !fileName.contains("28"), "fileName [\(language)]: '\(fileName)'")
        await store.shutdown()
    }

    // MARK: - Part 4 Test 5 window test: History, This month, on Sat Jan 30, 2027 -> Make Card… matches page

    @Test("A200 part 4 test 5 window test: History This month on Sat Jan 30, 2027, Make Card gives the exact same amount and trade count as the page", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func part4Test5WindowHistoryJan30ThisMonthCard(language: AppLanguageChoice) async throws {
        let isZh = language == .simplifiedChinese
        let satJan30 = Self.day(2027, 1, 30).easternDate(hour: 14, minute: 0)
        let (store, broker, controller, root) = try await Self.makeWindow(now: satJan30, language: language)
        defer {
            controller.window?.orderOut(nil)
            try? FileManager.default.removeItem(at: root)
        }
        let rows: [Row] = [
            Row(symbol: "AAPL", time: "2026-12-10, 10:00:00", quantity: "10", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-12-15, 11:00:00", quantity: "-10", price: "210", commission: "-1", profit: "98", code: "C"),
            Row(symbol: "NVDA", time: "2027-01-12, 10:00:00", quantity: "10", price: "100", commission: "-1.5"),
            Row(symbol: "NVDA", time: "2027-01-20, 14:00:00", quantity: "-10", price: "120", commission: "-1.5", profit: "197", code: "C"),
            Row(symbol: "MSFT", time: "2027-01-28, 10:00:00", quantity: "20", price: "400", commission: "-2")
        ]
        #expect(await store.tradeHistory.importStatement(Self.statementData(
            rows, period: "December 1, 2026 - January 29, 2027", generated: "2027-01-30, 06:00:00 EST"
        )))
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "sat.jan30.win", orderId: 802, accountId: OtherMarketBroker.accountId,
            contract: try Contract.stock("MSFT"), side: .sell, quantity: 10, price: 410,
            venue: "IBEOS", timestamp: Self.day(2027, 1, 30).easternDate(hour: 13, minute: 0), commission: 1, realizedPnL: 98
        )))
        await store.flushBrokerEvents()
        await store.navigate(to: .history)
        store.tradeHistory.choose(.thisMonth)
        await store.market.settled()

        let historyView = controller.historyPageViewController.historyView
        historyView.show(store)
        let histModel = try #require(historyView.model)
        #expect(histModel.tiles[0].value == "+197.00", "History realized [\(language)]: '\(histModel.tiles[0].value)'")
        #expect(histModel.tiles[3].value == "3", "History trades [\(language)]: '\(histModel.tiles[3].value)'")
        #expect(histModel.days.upperBound == Self.day(2027, 1, 30))

        _ = await store.dispatchCommand(.makeCard)
        let sheet = MakeCardSheet(store: store, theme: .default)
        sheet.frame = CGRect(origin: .zero, size: MakeCardView.size)
        sheet.layoutSubtreeIfNeeded()
        try await sheet.standsForItsPicture()
        defer { sheet.end() }

        let cardModel = try #require(sheet.body.model)
        #expect(cardModel.subject == .month)
        #expect(cardModel.page.card.title == (isZh ? "1 \u{6708}" : "January"))
        #expect(cardModel.page.card.num.joined() == "+197.00", "Card realized [\(language)]: '\(cardModel.page.card.num.joined())'")
        #expect(cardModel.page.card.v1 == histModel.tiles[3].value, "Card trades '\(cardModel.page.card.v1)' != History '\(histModel.tiles[3].value)'")
        #expect(cardModel.page.card.date == (isZh ? "2027/01/30" : "Jan 30, 2027"))
        await store.shutdown()
    }

    // MARK: - Pictures: a200-weekend-{en,zh}.png and a200-history-{en,zh}.png

    @Test("A200 parts 3 & 4 pictures: a200-weekend-* (Sat Dec 26 2 PM) and a200-history-* (4 moments of test 1, This month, page + card side by side)", .timeLimit(.minutes(4)))
    func a200WeekendAndHistoryPictures() async throws {
        let dir = Self.picturesDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))

        // 1. a200-weekend-{en,zh}.png: All time, This year, stock (NVDA), trade (NVDA) on Sat Dec 26, 2026 2:00 PM.
        let satDec26 = Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0)
        let weekendRows: [Row] = [
            Row(symbol: "AAPL", time: "2026-12-01, 10:00:00", quantity: "10", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-12-10, 11:00:00", quantity: "-10", price: "215", commission: "-1", profit: "148", code: "C"),
            Row(symbol: "NVDA", time: "2026-12-18, 15:00:00", quantity: "10", price: "100", commission: "-1"),
            Row(symbol: "NVDA", time: "2026-12-19, 14:00:00", quantity: "-10", price: "120", commission: "-1", profit: "198", code: "C")
        ]
        for (language, code) in [(AppLanguageChoice.english, "en"), (.simplifiedChinese, "zh")] {
            let (store, broker, controller, root) = try await Self.makeWindow(now: satDec26, language: language)
            defer {
                controller.window?.orderOut(nil)
                try? FileManager.default.removeItem(at: root)
            }
            #expect(await store.tradeHistory.importStatement(Self.statementData(
                weekendRows, period: "December 1, 2026 - December 24, 2026", generated: "2026-12-26, 06:00:00 EST"
            )))
            await broker.emit(.executionRecorded(try OrderExecution(
                execId: "pic.sat26", orderId: 803, accountId: OtherMarketBroker.accountId,
                contract: try Contract.stock("MSFT"), side: .buy, quantity: 10, price: 400,
                venue: "IBEOS", timestamp: Self.day(2026, 12, 26).easternDate(hour: 13, minute: 0), commission: 1, realizedPnL: nil
            )))
            await store.flushBrokerEvents()
            let nvdaSale = try #require(store.tradeHistory.content.trades.first { $0.contract.symbol == "NVDA" && $0.realizedProfit != nil })
            let style = try #require(CardStyle(16))
            await store.cards.choose(style)

            let cardView = CardPageView(log: store.log)
            let win = NSWindow(
                contentRect: CGRect(x: -10_000, y: -10_000, width: 520, height: 740),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            win.contentView = cardView
            win.orderBack(nil)
            defer { cardView.end(); win.orderOut(nil) }

            let subjects: [CardSubject] = [.allTime, .year(2026), .stock("NVDA"), .trade(nvdaSale.id)]
            let tileW = 480, tileH = 680, pad = 20
            let sheetW = pad + subjects.count * (tileW + pad), sheetH = pad * 2 + tileH
            let ctx = try #require(CGContext(
                data: nil, width: sheetW, height: sheetH, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
            ctx.interpolationQuality = .high
            for (idx, subject) in subjects.enumerated() {
                store.cards.open(about: subject)
                let cardPage = try #require(store.cards.model()?.page)
                store.cards.close()
                cardView.show(cardPage)
                let shot = try await cardView.picture()
                let rep = try #require(NSBitmapImageRep(data: shot))
                let cg = try #require(rep.cgImage)
                ctx.draw(cg, in: CGRect(x: pad + idx * (tileW + pad), y: pad, width: tileW, height: tileH))
            }
            let img = try #require(ctx.makeImage())
            let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("a200-weekend-\(code).png"))
            await store.shutdown()
        }

        // 2. a200-history-{en,zh}.png: History page and its card side by side at the 4 moments of test 1, This month.
        let janRows: [Row] = [
            Row(symbol: "AAPL", time: "2026-12-10, 10:00:00", quantity: "10", price: "200", commission: "-1"),
            Row(symbol: "AAPL", time: "2026-12-15, 11:00:00", quantity: "-10", price: "210", commission: "-1", profit: "98", code: "C"),
            Row(symbol: "NVDA", time: "2027-01-12, 10:00:00", quantity: "10", price: "100", commission: "-1.5"),
            Row(symbol: "NVDA", time: "2027-01-20, 14:00:00", quantity: "-10", price: "120", commission: "-1.5", profit: "197", code: "C"),
            Row(symbol: "MSFT", time: "2027-01-28, 10:00:00", quantity: "20", price: "400", commission: "-2")
        ]
        let moments: [(Date, Bool)] = [
            (Self.day(2027, 1, 30).easternDate(hour: 14, minute: 0), false),
            (Self.day(2027, 1, 31).easternDate(hour: 20, minute: 50), false),
            (Self.day(2027, 1, 31).easternDate(hour: 21, minute: 10), false),
            (Self.day(2027, 2, 1).easternDate(hour: 11, minute: 0), true)
        ]

        for (language, code) in [(AppLanguageChoice.english, "en"), (.simplifiedChinese, "zh")] {
            let pageW = 1_120, pageH = 680, cardW = 480, cardH = 680, pad = 20
            let rowW = pad + pageW + pad + cardW + pad
            let sheetH = pad + moments.count * (pageH + pad)
            let ctx = try #require(CGContext(
                data: nil, width: rowW, height: sheetH, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: rowW, height: sheetH))
            ctx.interpolationQuality = .high

            for (rowIdx, (now, hasMon)) in moments.enumerated() {
                let (store, broker, controller, root) = try await Self.makeWindow(now: now, language: language, size: CGSize(width: pageW, height: pageH))
                defer {
                    controller.window?.orderOut(nil)
                    try? FileManager.default.removeItem(at: root)
                }
                #expect(await store.tradeHistory.importStatement(Self.statementData(
                    janRows, period: "December 1, 2026 - January 29, 2027", generated: "2027-01-30, 06:00:00 EST"
                )))
                store.tradeHistory.closeNote()
                await broker.emit(.executionRecorded(try OrderExecution(
                    execId: "pic.sat30", orderId: 804, accountId: OtherMarketBroker.accountId,
                    contract: try Contract.stock("MSFT"), side: .sell, quantity: 10, price: 410,
                    venue: "IBEOS", timestamp: Self.day(2027, 1, 30).easternDate(hour: 13, minute: 0), commission: 1, realizedPnL: 98
                )))
                if hasMon {
                    await broker.emit(.executionRecorded(try OrderExecution(
                        execId: "pic.mon1", orderId: 805, accountId: OtherMarketBroker.accountId,
                        contract: try Contract.stock("MSFT"), side: .sell, quantity: 10, price: 420,
                        venue: "SMART", timestamp: Self.day(2027, 2, 1).easternDate(hour: 10, minute: 0), commission: 1, realizedPnL: 198
                    )))
                }
                await store.flushBrokerEvents()
                await store.navigate(to: .history)
                store.tradeHistory.choose(.thisMonth)
                await store.market.settled()

                let historyView = controller.historyPageViewController.historyView
                historyView.frame = CGRect(origin: .zero, size: CGSize(width: pageW, height: pageH))
                historyView.show(store)
                historyView.layoutSubtreeIfNeeded()
                let pagePNG = try OffscreenRenderer.renderPNGData(
                    view: historyView, size: CGSize(width: pageW, height: pageH), appearance: .darkAqua, scale: 2
                )
                let pageCG = try #require(NSBitmapImageRep(data: pagePNG)?.cgImage)

                await store.cards.choose(try #require(CardStyle(16)))
                store.setSelection(nil)
                store.cards.open()
                let cardPage = try #require(store.cards.model()?.page)
                store.cards.close()

                let cardView = CardPageView(log: store.log)
                let win = NSWindow(
                    contentRect: CGRect(x: -10_000, y: -10_000, width: 520, height: 740),
                    styleMask: [.borderless], backing: .buffered, defer: false
                )
                win.contentView = cardView
                win.orderBack(nil)
                cardView.show(cardPage)
                let cardPNG = try await cardView.picture()
                cardView.end()
                win.orderOut(nil)
                let cardCG = try #require(NSBitmapImageRep(data: cardPNG)?.cgImage)

                let dy = sheetH - pad - (rowIdx + 1) * pageH - rowIdx * pad
                ctx.draw(pageCG, in: CGRect(x: pad, y: dy, width: pageW, height: pageH))
                ctx.draw(cardCG, in: CGRect(x: pad + pageW + pad, y: dy, width: cardW, height: cardH))
                await store.shutdown()
            }

            let img = try #require(ctx.makeImage())
            let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("a200-history-\(code).png"))
        }
    }
}
