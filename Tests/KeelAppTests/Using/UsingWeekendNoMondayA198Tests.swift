import AppKit
import CoreText
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A198 App tests: all five surfaces in AppKit views (narrow & wide, English & Chinese, VoiceOver),
/// plus Saturday noon `a198-*` screenshots in `.build/pictures-of-mine/`.
@Suite("KeelApp A198: Five weekend surfaces, narrow windows, VoiceOver, and pictures")
@MainActor
struct UsingWeekendNoMondayA198Tests {
    private static let enDash = "\u{2013}"
    private static let zhWeekendComma = "\u{5468}\u{672B}\u{FF0C}"
    private static let zhMonth = "\u{6708}"
    private static let zhDay = "\u{65E5}"
    private static let zhSat = "\u{5468}\u{516D}"
    private static let zhMon = "\u{5468}\u{4E00}"
    private static let zhHoursPrefix = "\u{4EA4}\u{6613}\u{65F6}\u{6BB5}\u{FF0C}"

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate {
        TradeDate(year: y, month: m, day: d)
    }

    @Test("All five surfaces show weekend dates without Monday on Saturday noon in English & Chinese, narrow & wide, VoiceOver, and render a198-* pictures", arguments: [
        (AppLanguageChoice.english, "en", NSAppearance.Name.darkAqua, "dark"),
        (AppLanguageChoice.simplifiedChinese, "zh", NSAppearance.Name.aqua, "light")
    ])
    func fiveSurfacesSaturdayNoonAndPictures(
        language: AppLanguageChoice,
        langTag: String,
        appearance: NSAppearance.Name,
        themeTag: String
    ) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let satFillAt = Self.day(2026, 12, 26).easternDate(hour: 11, minute: 15)
        let clock = TestClock(now: satNoon)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a198-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: DiskStore(rootDirectory: root),
            effects: .silent(),
            firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA", "QRNX"])])
        )
        try await store.start()
        if language != .english {
            try await store.setLanguage(language)
        }
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        await store.selectSymbol("ZZTA")
        await store.market.settled()
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "a198.sat.1",
            orderId: 701,
            accountId: OtherMarketBroker.accountId,
            contract: zzta,
            side: .buy,
            quantity: 25,
            price: 120.50,
            venue: "IBEOS",
            timestamp: satFillAt,
            commission: 1.0,
            realizedPnL: 35.0
        )))
        await store.flushBrokerEvents()

        // Seed 5m/1m/1D history through Sat Dec 26 noon around ZZTA's price (~7.34) so Alert preview has realistic weekend candles.
        var fiveMin: [Bar] = []
        var cursor = Self.day(2026, 12, 21).easternDate(hour: 9, minute: 30)
        var stepIdx = 0
        while cursor <= satNoon {
            let sess = SessionSchedule.usEquities.session(at: cursor)
            if sess != .closed {
                let mid = (7.28 + sin(Double(stepIdx) * 0.09) * 0.16)
                let rounded = (mid * 100.0).rounded() / 100.0
                fiveMin.append(Bar(
                    timestamp: cursor,
                    open: rounded - 0.02,
                    high: rounded + 0.05,
                    low: rounded - 0.04,
                    close: rounded + 0.02,
                    volume: 200 + (stepIdx % 5) * 35,
                    interval: .minute5,
                    session: sess.rawValue
                ))
                stepIdx += 1
            }
            cursor = cursor.addingTimeInterval(300)
        }
        let oneMin = [Bar(timestamp: satNoon, open: 7.32, high: 7.36, low: 7.31, close: 7.34, volume: 120, interval: .minute1, session: SessionKind.weekend.rawValue)]
        let daily = [21, 22, 23, 24].map { d in
            Bar(timestamp: Self.day(2026, 12, d).easternDate(hour: 9, minute: 30), open: 7.20, high: 7.45, low: 7.10, close: 7.34, volume: 25_000, interval: .day1, session: SessionKind.regular.rawValue)
        }
        await broker.setBars(daily, for: "ZZTA", interval: .day1)
        await broker.setBars(fiveMin, for: "ZZTA", interval: .minute5)
        await broker.setBars(oneMin, for: "ZZTA", interval: .minute1)

        let win = MainWindowController(store: store, createLiveWindow: false)
        win.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()

        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let expectedSatDate = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.zhDay) \(Self.zhSat)" : "Sat, Dec 26"
        let expectedWkHead = language == .simplifiedChinese ? "\(Self.zhWeekendComma)12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)" : "Weekend, Dec 26\(Self.enDash)27"
        let expectedSatTime = language == .simplifiedChinese ? "\(Self.zhSat) 11:15 AM" : "Sat 11:15 AM"
        let expectedSatAlertTime = language == .simplifiedChinese ? "\(Self.zhSat) 11:05 AM" : "Sat 11:05 AM"
        let expectedMonHead = language == .simplifiedChinese
            ? "12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon) \u{00B7} \u{4ECA}\u{5929}"
            : "Mon, Dec 28 \u{00B7} today"
        let expectedRangeEnd = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)" : "Dec 26\(Self.enDash)27"
        let expectedFactsTitle = language == .simplifiedChinese
            ? "\(Self.zhHoursPrefix)12\(Self.zhMonth)28\(Self.zhDay) \(Self.zhMon)\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"
            : "Trading hours, Mon, Dec 28 (from IBKR)"

        // 1. Timeline bar (Trade page) + VoiceOver + narrow check
        _ = await store.dispatchCommand(.trade)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let timeline = win.tradePageViewController.replayTimelineBarView
        #expect(timeline.viewModel.dateLabel == expectedSatDate)
        #expect(timeline.dateButton.accessibilityLabel()?.contains(expectedSatDate) == true)
        #expect(timeline.accessibilityLabel()?.contains(expectedSatDate) == true)
        let tlPng = try OffscreenRenderer.renderPNGData(view: timeline, size: CGSize(width: 960, height: 42), appearance: appearance)
        try tlPng.write(to: outDir.appendingPathComponent("a198-timeline-\(langTag)-\(themeTag).png"))
        // Narrow check
        _ = try OffscreenRenderer.renderPNGData(view: timeline, size: CGSize(width: 640, height: 42), appearance: appearance)

        // 2. Trade > Facts + VoiceOver + narrow check
        store.selectTradeDetailTab(.facts)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let factsView = win.tradePageViewController.detailViewController.factsView
        let hoursSec = try #require(factsView.viewModel?.sections.first { $0.id == "hours" })
        let expectedWkSpan = language == .simplifiedChinese
            ? "\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM \u{81F3} \u{5468}\u{65E5} 9:00 PM"
            : "Fri 8:00 PM to Sun 9:00 PM ET"
        let wkHoursRow = try #require(hoursSec.rows.first { $0.id.contains(":weekend") })
        #expect(hoursSec.title == expectedFactsTitle)
        #expect(wkHoursRow.value == expectedWkSpan, "Weekend hours span [\(langTag)]: got '\(wkHoursRow.value)'")
        #expect(wkHoursRow.isCurrentSessionNow)
        #expect(factsView.list.items.contains { $0.id == "head:hours" && $0.label.contains(expectedFactsTitle) })
        #expect(factsView.list.items.contains { $0.id == wkHoursRow.id && $0.label.contains(expectedWkSpan) })
        let factsPng = try OffscreenRenderer.renderPNGData(view: factsView, size: CGSize(width: 480, height: 820), appearance: appearance)
        try factsPng.write(to: outDir.appendingPathComponent("a198-facts-\(langTag)-\(themeTag).png"))
        // Narrow column check (with "Now" tag beside the weekend row): must wrap without cutting text
        let factsNarrowPng = try OffscreenRenderer.renderPNGData(view: factsView, size: CGSize(width: 300, height: 840), appearance: appearance)
        try factsNarrowPng.write(to: outDir.appendingPathComponent("a198-facts-narrow-\(langTag)-\(themeTag).png"))
        let narrowWkItem = try #require(factsView.list.items.first { $0.id == wkHoursRow.id })
        #expect(narrowWkItem.height > KeelMetrics.compactRowHeight, "Narrow column weekend row with Now must wrap cleanly [\(langTag)]")

        // 3. Trade > Activity (QRNX with Saturday fill, notice, and alert) + VoiceOver + narrow check
        let qrnx = OtherMarketBroker.contract(for: "QRNX")
        let satAlertAt = Self.day(2026, 12, 26).easternDate(hour: 11, minute: 5)
        try await store.addOrReplaceAlertRule(try AlertRule(
            id: "a198.sat.alert",
            subject: try AlertSubject.forContract(qrnx),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(3_100.0)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true,
            isArmed: true,
            createdAt: satAlertAt
        ))
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "a198.sat.qrnx",
            orderId: 702,
            accountId: OtherMarketBroker.accountId,
            contract: qrnx,
            side: .buy,
            quantity: 25,
            price: 3_042.50,
            venue: "IBEOS",
            timestamp: satFillAt,
            commission: 1.0,
            realizedPnL: 40.0
        )))
        await store.flushBrokerEvents()
        await store.selectSymbol("QRNX")
        await store.market.settled()
        store.selectTradeDetailTab(.activity)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let actView = win.tradePageViewController.detailViewController.activityView
        let actGroup = try #require(actView.viewModel?.dayGroups.first { $0.title == expectedWkHead })
        let actFillRow = try #require(actGroup.rows.first { $0.kind == .fill && $0.referenceId == "a198.sat.qrnx" })
        let actNoticeRow = try #require(actGroup.rows.first { $0.kind == .notification })
        let actAlertRow = try #require(actGroup.rows.first { $0.kind == .alert && $0.referenceId == "a198.sat.alert" })
        #expect(actFillRow.timeLabel == expectedSatTime)
        #expect(actNoticeRow.timeLabel == expectedSatTime)
        #expect(actAlertRow.timeLabel == expectedSatAlertTime)
        let satFillIdx = try #require(actGroup.rows.firstIndex { $0.id == actFillRow.id })
        let satNoticeIdx = try #require(actGroup.rows.firstIndex { $0.id == actNoticeRow.id })
        let satAlertIdx = try #require(actGroup.rows.firstIndex { $0.id == actAlertRow.id })
        #expect(satFillIdx < satAlertIdx && satNoticeIdx < satAlertIdx, "Newest (Sat 11:15 AM) must stand above Sat 11:05 AM alert")
        #expect(actView.list.items.contains { $0.label.contains(expectedWkHead) })
        #expect(actView.list.items.contains { $0.label.contains(expectedSatTime) })
        #expect(actView.list.items.contains { $0.label.contains(expectedSatAlertTime) })
        let actPng = try OffscreenRenderer.renderPNGData(view: actView, size: CGSize(width: 560, height: 260), appearance: appearance)
        try actPng.write(to: outDir.appendingPathComponent("a198-activity-\(langTag)-\(themeTag).png"))
        _ = try OffscreenRenderer.renderPNGData(view: actView, size: CGSize(width: 360, height: 260), appearance: appearance)

        // Restore ZZTA for Portfolio > Filled & Alert preview
        await store.selectSymbol("ZZTA")
        await store.market.settled()

        // 4. Portfolio > Filled + VoiceOver + narrow check
        _ = await store.dispatchCommand(.portfolio)
        store.selectPortfolioTab(.filled)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let pfTable = win.portfolioPageViewController.tableView
        let filledSec = try #require(pfTable.portfolioViewModel.filledTab.daySections.first { $0.tradeDate == Self.day(2026, 12, 28) })
        #expect(filledSec.dayLabel == expectedWkHead)
        #expect(filledSec.rows.first { $0.executionId == "a198.sat.1" }?.timeLabel == expectedSatTime)
        let filledPng = try OffscreenRenderer.renderPNGData(view: pfTable, size: CGSize(width: 960, height: 300), appearance: appearance)
        try filledPng.write(to: outDir.appendingPathComponent("a198-filled-\(langTag)-\(themeTag).png"))
        _ = try OffscreenRenderer.renderPNGData(view: pfTable, size: CGSize(width: 720, height: 260), appearance: appearance)

        // 5. Alert preview + narrow check
        store.openSheet("alertwin", argument: "ZZTA")
        await win.alertWindowSheetController.waitForHistory()
        win.alertWindowSheetController.viewModel?.chooseHours(.allSessions)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let alertBody = win.alertWindowSheetController.bodyView
        let previewCol = alertBody.previewColumn
        #expect(previewCol.rangeLabel.text.hasSuffix(expectedRangeEnd), "Alert rangeLabel [\(langTag)]: got '\(previewCol.rangeLabel.text)'")
        let alertSheet = win.alertWindowSheetController.view
        let alertPng = try OffscreenRenderer.renderPNGData(view: alertSheet, size: KeelMetrics.alertWindowSize, appearance: appearance)
        try alertPng.write(to: outDir.appendingPathComponent("a198-alert-\(langTag)-\(themeTag).png"))
        _ = try OffscreenRenderer.renderPNGData(view: alertBody, size: CGSize(width: 720, height: 480), appearance: appearance)

        store.closeSheet("alertwin")

        // 6. Second round: Monday 10:00 AM Activity picture (same Saturday notice & alert + Monday 9:45 AM fill/notice)
        let mon1000 = Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0)
        let mon0945 = Self.day(2026, 12, 28).easternDate(hour: 9, minute: 45)
        clock.setNow(mon1000)
        await broker.emit(.executionRecorded(try OrderExecution(
            execId: "a198.mon.qrnx",
            orderId: 703,
            accountId: OtherMarketBroker.accountId,
            contract: qrnx,
            side: .buy,
            quantity: 10,
            price: 3_048.00,
            venue: "SMART",
            timestamp: mon0945,
            commission: 1.0,
            realizedPnL: 15.0
        )))
        await store.flushBrokerEvents()
        _ = await store.dispatchCommand(.trade)
        await store.selectSymbol("QRNX")
        await store.market.settled()
        store.selectTradeDetailTab(.activity)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let monGroup = try #require(actView.viewModel?.dayGroups.first { $0.title == expectedMonHead })
        #expect(monGroup.rows.first { $0.kind == .fill && $0.referenceId == "a198.mon.qrnx" }?.timeLabel == "9:45 AM")
        #expect(monGroup.rows.first { $0.kind == .alert && $0.referenceId == "a198.sat.alert" }?.timeLabel == expectedSatAlertTime)
        #expect(monGroup.rows.contains { $0.kind == .notification && $0.timeLabel == expectedSatTime })
        let monSatNoticeIdx = try #require(monGroup.rows.firstIndex { $0.kind == .notification && $0.timeLabel == expectedSatTime })
        let monSatAlertIdx = try #require(monGroup.rows.firstIndex { $0.kind == .alert && $0.referenceId == "a198.sat.alert" })
        #expect(monSatNoticeIdx < monSatAlertIdx, "On Monday, Sat 11:15 AM notice must stand above Sat 11:05 AM alert")
        let actMonPng = try OffscreenRenderer.renderPNGData(view: actView, size: CGSize(width: 560, height: 260), appearance: appearance)
        try actMonPng.write(to: outDir.appendingPathComponent("a198-activity-mon-\(langTag)-\(themeTag).png"))
        _ = try OffscreenRenderer.renderPNGData(view: actView, size: CGSize(width: 360, height: 260), appearance: appearance)

        // 7. Third round: Monday 10:00 AM Trade > Facts Trading hours picture (Today's trading hours + Fri 8 PM to Sun 9 PM weekend row)
        await store.selectSymbol("ZZTA")
        await store.market.settled()
        store.selectTradeDetailTab(.facts)
        win.syncFromStore()
        win.workspaceRootView.layoutSubtreeIfNeeded()
        let monHoursSec = try #require(factsView.viewModel?.sections.first { $0.id == "hours" })
        let expectedMonFactsTitle = language == .simplifiedChinese
            ? "\u{4ECA}\u{65E5}\u{4EA4}\u{6613}\u{65F6}\u{6BB5}\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}"
            : "Today\u{2019}s trading hours (from IBKR)"
        #expect(monHoursSec.title == expectedMonFactsTitle)
        #expect(monHoursSec.rows.first { $0.id.contains(":weekend") }?.value == expectedWkSpan)
        let factsMonPng = try OffscreenRenderer.renderPNGData(view: factsView, size: CGSize(width: 480, height: 820), appearance: appearance)
        try factsMonPng.write(to: outDir.appendingPathComponent("a198-facts-mon-\(langTag)-\(themeTag).png"))

        await store.shutdown()
    }

    @Test("SymbolActivityView computes time column width once for 300 fills across one update and one scroll, and uses cached width in press")
    func activityTimeWidthComputedOnceFor300Fills() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let actView = SymbolActivityView(localizer: .english)
        actView.frame = CGRect(x: 0, y: 0, width: 560, height: 260)

        let rows: [TradeActivityRowViewModel] = (0..<300).map { i in
            let isWeekend = (i == 0 || i == 150)
            let timeLabel = isWeekend ? "Sat 11:15 AM" : KeelFormat.timeOfDay(minute: 570 + (i % 360))
            return TradeActivityRowViewModel(
                id: "act:fill:f\(i)",
                referenceId: "f\(i)",
                kind: .fill,
                timeLabel: timeLabel,
                kindWord: "Fill",
                summaryText: "Bought 10 @ 120.50 \u{00B7} IBEOS",
                sourceLabel: "IBKR",
                tooltip: "Fill",
                dayOffset: 0,
                minuteET: 570 + (i % 360),
                canReplayMoment: true,
                selectionTarget: .fill(id: "f\(i)"),
                isSelected: false
            )
        }
        let vm = TradeActivityViewModel(
            dayGroups: [TradeActivityDayGroupViewModel(id: "td:0", tradeDayOffset: 0, title: "Weekend, Dec 26\(Self.enDash)27", rows: rows)],
            emptyMessage: nil,
            emptyActionTitle: nil,
            emptyActionSymbol: nil,
            isEmptyActionEnabled: true,
            emptyActionDisabledReason: nil
        )

        #expect(actView.timeWidthComputations == 0)
        // One update + layout + render + scroll + render again -> still 1 computation.
        actView.viewModel = vm
        actView.layoutSubtreeIfNeeded()
        _ = try OffscreenRenderer.renderPNGData(view: actView, size: CGSize(width: 560, height: 260), appearance: .darkAqua)
        actView.list.scrollView.contentView.scroll(to: CGPoint(x: 0, y: 2_400))
        actView.list.scrollView.reflectScrolledClipView(actView.list.scrollView.contentView)
        _ = try OffscreenRenderer.renderPNGData(view: actView, size: CGSize(width: 560, height: 260), appearance: .darkAqua)
        #expect(actView.timeWidthComputations == 1, "Expected 1 time-width computation for 300 fills across update+scroll, got \(actView.timeWidthComputations)")

        // Pressing inside the widened weekend time column (beyond base 74 pt) triggers replay without recomputing width.
        var replayedId: String?
        actView.onReplayRow = { row in replayedId = row.id }
        actView.list.onPress?("act:fill:f0", SymbolActivityView.rowLeading + 80)
        #expect(replayedId == "act:fill:f0", "press must use cached widened time width")
        #expect(actView.timeWidthComputations == 1)

        // Updating rows with different time labels recomputes once more.
        let updatedRows = rows.dropFirst().map { $0 }
        actView.viewModel = TradeActivityViewModel(
            dayGroups: [TradeActivityDayGroupViewModel(id: "td:0", tradeDayOffset: 0, title: "Mon, Dec 28 \u{00B7} today", rows: Array(updatedRows))],
            emptyMessage: nil,
            emptyActionTitle: nil,
            emptyActionSymbol: nil,
            isEmptyActionEnabled: true,
            emptyActionDisabledReason: nil
        )
        #expect(actView.timeWidthComputations == 2)
    }

    // MARK: - Fourth round 1: A time never breaks in two (280, 300, 320, 340 pt, EN & ZH, with & without Now)

    private static func coreTextLines(of text: String, width: CGFloat, emphasized: Bool) -> [String] {
        let attrs = KeelTypography.attributes(
            style: .body,
            color: .white,
            emphasized: emphasized,
            alignment: .right,
            lineBreakMode: .byWordWrapping
        )
        let attr = NSAttributedString(string: text, attributes: attrs)
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 400), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let ctLines = CTFrameGetLines(frame) as! [CTLine]
        let ns = text as NSString
        return ctLines.map { line in
            let range = CTLineGetStringRange(line)
            return ns.substring(with: NSRange(location: range.location, length: range.length))
                .trimmingCharacters(in: CharacterSet(charactersIn: " "))
        }
    }

    private static func horizontalInkSpan(in rep: NSBitmapImageRep, rect: CGRect, bgRGB: (Int, Int, Int)) -> CGFloat {
        let scaleX = CGFloat(rep.pixelsWide) / max(1, rep.size.width)
        let scaleY = CGFloat(rep.pixelsHigh) / max(1, rep.size.height)
        let minX = max(0, Int(floor(rect.minX * scaleX)))
        let maxX = min(rep.pixelsWide - 1, Int(ceil(rect.maxX * scaleX)))
        let minY = max(0, Int(floor(rect.minY * scaleY)))
        let maxY = min(rep.pixelsHigh - 1, Int(ceil(rect.maxY * scaleY)))
        guard minX <= maxX, minY <= maxY else { return 0 }
        var firstX: Int?
        var lastX: Int?
        for y in minY...maxY {
            for x in minX...maxX {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let dr = abs(Int((color.redComponent * 255).rounded()) - bgRGB.0)
                let dg = abs(Int((color.greenComponent * 255).rounded()) - bgRGB.1)
                let db = abs(Int((color.blueComponent * 255).rounded()) - bgRGB.2)
                if dr + dg + db > 28 {
                    if firstX == nil || x < firstX! { firstX = x }
                    if lastX == nil || x > lastX! { lastX = x }
                }
            }
        }
        guard let f = firstX, let l = lastX else { return 0 }
        return CGFloat(l - f + 1) / scaleX
    }

    @Test("Fourth round 1: Trading hours span never breaks a time across 280, 300, 320, and 340 pt in EN & ZH with and without Now")
    func narrowFactsSpanNeverBreaksATimeAcrossWidthsAndLanguages() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let widths: [CGFloat] = [280, 300, 320, 340]
        let cases: [(lang: SupportedLanguage, tag: String, appearance: NSAppearance.Name, themeTag: String, wkLabel: String, wkVal: String, beginPrefix: String, endPrefix: String)] = [
            (
                .english, "en", .darkAqua, "dark",
                "Weekend", "Fri 8:00 PM to Sun 9:00 PM ET",
                "Fri 8:00 PM", "to Sun 9:00 PM ET"
            ),
            (
                .simplifiedChinese, "zh", .aqua, "light",
                "\u{5468}\u{672B}\u{76D8}",
                "\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM \u{81F3} \u{5468}\u{65E5} 9:00 PM",
                "\u{7F8E}\u{4E1C} \u{5468}\u{4E94} 8:00 PM",
                "\u{81F3} \u{5468}\u{65E5} 9:00 PM"
            ),
        ]

        for c in cases {
            let localizer = Localizer(language: c.lang)
            let nowText = localizer.string("tradeDetail.now")
            let nowReserved = KeelTagView.measuredSize(for: KeelTagModel(text: nowText, tone: .info)).width + 8

            func factRow(id: String, label: String, value: String, now: Bool) -> TradeFactRowViewModel {
                TradeFactRowViewModel(
                    id: id,
                    label: label,
                    value: value,
                    tooltip: "",
                    isWarning: false,
                    isCurrentSessionNow: now,
                    badgeTag: nil,
                    is52WeekRangeBar: false,
                    rangeLowLabel: nil,
                    rangeHighLabel: nil,
                    rangeMarkPercent: nil,
                    linkedSymbol: nil
                )
            }

            for hasNow in [true, false] {
                let rows: [TradeFactRowViewModel] = [
                    factRow(id: "hrs:0:weekend", label: c.wkLabel, value: c.wkVal, now: hasNow),
                    factRow(
                        id: "hrs:1:overnight",
                        label: c.lang == .english ? "Overnight" : "\u{591C}\u{76D8}",
                        value: c.lang == .english ? "9:00 PM to 4:00 AM ET" : "\u{7F8E}\u{4E1C} 9:00 PM \u{81F3} 4:00 AM",
                        now: false
                    ),
                    factRow(
                        id: "hrs:2:pre",
                        label: c.lang == .english ? "Pre-market" : "\u{76D8}\u{524D}",
                        value: c.lang == .english ? "4:00 AM to 9:30 AM ET" : "\u{7F8E}\u{4E1C} 4:00 AM \u{81F3} 9:30 AM",
                        now: false
                    ),
                    factRow(
                        id: "hrs:3:regular",
                        label: c.lang == .english ? "Regular" : "\u{5E38}\u{89C4}\u{65F6}\u{6BB5}",
                        value: c.lang == .english ? "9:30 AM to 4:00 PM ET" : "\u{7F8E}\u{4E1C} 9:30 AM \u{81F3} 4:00 PM",
                        now: false
                    ),
                    factRow(
                        id: "hrs:4:after",
                        label: c.lang == .english ? "After-hours" : "\u{76D8}\u{540E}",
                        value: c.lang == .english ? "4:00 PM to 8:00 PM ET" : "\u{7F8E}\u{4E1C} 4:00 PM \u{81F3} 8:00 PM",
                        now: false
                    ),
                ]
                let emptyBar = CoverageBar(
                    choice: .always,
                    tradeDate: Self.day(2026, 12, 28),
                    label: "hours",
                    segments: [],
                    ticks: [],
                    totalHours: 0,
                    nowPosition: nil
                )
                let vm = TradeFactsViewModel(
                    sections: [TradeFactSectionViewModel(id: "hours", title: c.lang == .english ? "Trading hours, Mon, Dec 28 (from IBKR)" : "\u{4EA4}\u{6613}\u{65F6}\u{6BB5}\u{FF0C}12\u{6708}28\u{65E5} \u{5468}\u{4E00}\u{FF08}\u{6765}\u{81EA} IBKR\u{FF09}", rows: rows)],
                    tradingHoursCoverageBar: emptyBar,
                    bannerNotes: []
                )
                let view = SymbolFactsAndHoursView(localizer: localizer, theme: .default)
                view.viewModel = vm

                for width in widths {
                    let size = CGSize(width: width, height: 260)
                    view.frame = CGRect(origin: .zero, size: size)
                    view.layoutSubtreeIfNeeded()
                    let png = try OffscreenRenderer.renderPNGData(view: view, size: size, appearance: c.appearance)

                    let labelFont = KeelTypography.systemFont(ofSize: 12, weight: hasNow ? .semibold : .regular)
                    let labelWidth = ceil(KeelTypography.measureSingleLine(c.wkLabel, font: labelFont).width) + 1
                    let valueX = 10 + labelWidth + 8
                    let valueWidth = max(60, view.list.rowWidth - valueX - 10 - (hasNow ? nowReserved : 0))

                    // 1) CoreText line breakdown on Localizer.nonBreakingClock(wkVal) must never split a time and must break before "to" / "\u{81F3}".
                    let protected = Localizer.nonBreakingClock(c.wkVal)
                    let lines = Self.coreTextLines(of: protected, width: valueWidth, emphasized: hasNow)
                    let plainLines = lines.map {
                        $0.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{2060}", with: "")
                    }
                    #expect(plainLines.count == 1 || plainLines.count == 2, "\(c.tag) w=\(Int(width)) now=\(hasNow): expected 1 or 2 lines, got \(plainLines)")
                    if plainLines.count == 2 {
                        #expect(plainLines[0] == c.beginPrefix, "\(c.tag) w=\(Int(width)) now=\(hasNow): line 1 got '\(plainLines[0])'")
                        #expect(plainLines[1] == c.endPrefix, "\(c.tag) w=\(Int(width)) now=\(hasNow): line 2 got '\(plainLines[1])'")
                    }

                    // 2) Verify the real rendered SymbolFactsAndHoursView bitmap when the row wraps:
                    // line 2 ink width must match "to Sun 9:00 PM ET" (~105 pt) / "\u{81F3} \u{5468}\u{65E5} 9:00 PM" (~90 pt), NOT orphan "PM" (~20 pt) or "PM ET" (~40 pt)!
                    let wkItem = try #require(view.list.items.first { $0.id == "hrs:0:weekend" })
                    if wkItem.height > KeelMetrics.compactRowHeight {
                        let rep = try #require(NSBitmapImageRep(data: png))
                        let headH = view.list.items.first?.height ?? 26
                        let rowMinY = headH
                        let rowH = wkItem.height
                        var bgRGB = (0, 0, 0)
                        NSAppearance(named: c.appearance)?.performAsCurrentDrawingAppearance {
                            let bg = KeelTheme.default.background.usingColorSpace(.sRGB)!
                            bgRGB = (Int((bg.redComponent * 255).rounded()), Int((bg.greenComponent * 255).rounded()), Int((bg.blueComponent * 255).rounded()))
                        }
                        let valRightX = width - 10 - (hasNow ? nowReserved : 0)
                        let line1Box = CGRect(x: valueX, y: rowMinY + 3, width: max(0, valRightX - valueX), height: (rowH - 6) * 0.5)
                        let line2Box = CGRect(x: valueX, y: rowMinY + 3 + (rowH - 6) * 0.5, width: max(0, valRightX - valueX), height: (rowH - 6) * 0.5)
                        let line1Ink = Self.horizontalInkSpan(in: rep, rect: line1Box, bgRGB: bgRGB)
                        let line2Ink = Self.horizontalInkSpan(in: rep, rect: line2Box, bgRGB: bgRGB)
                        #expect(line2Ink >= 75, "\(c.tag) w=\(Int(width)) now=\(hasNow): line 2 ink too narrow (\(line2Ink) pt, line1=\(line1Ink) pt) — time broke mid-token!")
                        if c.lang == .english {
                            #expect(line2Ink > line1Ink, "\(c.tag) w=\(Int(width)) now=\(hasNow): EN line 2 ('to Sun 9:00 PM ET', \(line2Ink) pt) must be wider than line 1 ('Fri 8:00 PM', \(line1Ink) pt)")
                        }
                    }

                    if width == 280 || width == 300 {
                        let tagSuffix = hasNow ? "now" : "plain"
                        try png.write(to: outDir.appendingPathComponent("a198-facts-narrow-\(Int(width))-\(tagSuffix)-\(c.tag)-\(c.themeTag).png"))
                    }
                }
            }
        }
    }

    // MARK: - Fourth round 2: Portfolio Trading hours column (1440, 960, 960 docked, Sat noon & Mon 10 AM, EN & ZH, custom width)

    private func setPortfolioLayout(
        _ user: AppUser,
        width: CGFloat,
        height: CGFloat,
        sidebar: Bool,
        docked: Bool
    ) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        if !docked && user.store.overlays.isPeekOpen {
            user.store.closePeek()
            _ = await user.waits { !user.store.overlays.isPeekOpen }
        }
        if user.store.isSidebarVisible != sidebar {
            await user.store.setSidebarVisible(sidebar)
        }
        if docked {
            if !user.store.overlays.isPeekOpen {
                user.store.openPeek()
                _ = await user.waits { user.store.overlays.isPeekOpen }
            }
            if user.store.overlays.isPeekFloating {
                user.store.dockPeekHome()
            }
        }
        user.controller.syncFromStore()
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func recordDrawn(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop()
    }

    private func assertHoursColumnClean(
        in tv: PortfolioTableView,
        expectedWeekendText: String,
        context: String
    ) throws {
        let canvas = tv.positionsTableView
        let thrColIdx = try #require(tv.visiblePositionColumns.firstIndex(of: .tradingHours), "\(context): missing Trading hours column")
        let thrColRect = canvas.rect(ofColumn: thrColIdx)
        if let sv = canvas.enclosingScrollView {
            let maxScrollX = max(0, canvas.bounds.width - sv.contentSize.width)
            sv.contentView.scroll(to: CGPoint(x: maxScrollX, y: 0))
            sv.reflectScrolledClipView(sv.contentView)
            tv.layoutSubtreeIfNeeded()
        }

        let sx = canvas.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let symW = canvas.numberOfColumns > 0 ? canvas.rect(ofColumn: 0).width : 0
        let pinnedRight = sx + symW
        let visibleXRange = canvas.visibleRect

        // Trading hours column itself must fit completely to the right of pinned Symbol when scrolled to the end.
        #expect(
            thrColRect.minX >= pinnedRight - 1.0 || (thrColRect.width > visibleXRange.width - symW && thrColRect.minX >= pinnedRight - 1.0),
            "\(context): Trading hours left edge (\(thrColRect.minX)) clipped behind pinned Symbol (\(pinnedRight))"
        )

        // Header must not cut off (nor be clipped behind pinned Symbol).
        if let header = tv.subviews.first(where: { $0 is PortfolioStickyHeaderView }) {
            let headerTitle = tv.localizer.string("portfolio.column.thr")
            var sawHeader = false
            for h in recordDrawn(in: header) {
                #expect(!h.isCutOff, "\(context) header cut off '\(h.text)' needs=\(h.neededSize) avail=\(h.availableSize)")
                if h.text == headerTitle {
                    sawHeader = true
                    let headerPinnedRight = symW
                    #expect(h.frame.minX >= headerPinnedRight - 0.5, "\(context) header '\(h.text)' clipped behind pinned Symbol (\(h.frame.minX) < \(headerPinnedRight))")
                }
            }
            #expect(sawHeader, "\(context): missing drawn header '\(headerTitle)'")
        }

        // Inspect every visible row with overlays hidden so cells and their neighbors are checked cleanly.
        let wasChips = canvas.orderChipsOverlay.isHidden
        let wasBtns = canvas.rowActionsOverlay.isHidden
        canvas.orderChipsOverlay.isHidden = true
        canvas.rowActionsOverlay.isHidden = true
        defer {
            canvas.orderChipsOverlay.isHidden = wasChips
            canvas.rowActionsOverlay.isHidden = wasBtns
        }

        var sawWeekendSpan = false
        for rIdx in 0..<canvas.numberOfRows {
            let rowRect = canvas.rect(ofRow: rIdx).intersection(visibleXRange)
            guard !rowRect.isNull, rowRect.width > 0, rowRect.height > 0 else { continue }
            DrawnTextRecorder.start()
            if let rep = canvas.bitmapImageRepForCachingDisplay(in: rowRect) {
                canvas.cacheDisplay(in: rowRect, to: rep)
            }
            let drawn = DrawnTextRecorder.stop().filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
            let inked: [(DrawnText, CGRect)] = drawn.compactMap { t in
                let w = min(t.frame.width, t.neededSize.width)
                let h = min(t.frame.height, max(12, t.neededSize.height))
                let y = t.frame.midY - h * 0.5
                // Only inspect cells standing clearly to the right of the opaque pinned Symbol column (non-pinned columns).
                guard t.frame.minX >= pinnedRight - 1.0 else { return nil }
                let isLeftAligned = abs(t.frame.minX - (thrColRect.minX + 4)) < 3
                let x = isLeftAligned ? t.frame.minX : (t.frame.maxX - w)
                return (t, CGRect(x: x, y: y, width: w, height: h))
            }
            for (t, r) in inked {
                if t.text == expectedWeekendText {
                    sawWeekendSpan = true
                    #expect(r.minX >= pinnedRight - 0.5, "\(context) row \(rIdx) '\(t.text)' clipped behind Symbol (\(r.minX) < \(pinnedRight))")
                    #expect(r.maxX <= visibleXRange.maxX + 0.5, "\(context) row \(rIdx) '\(t.text)' clipped at right edge (\(r.maxX) > \(visibleXRange.maxX))")
                }
                #expect(!t.isCutOff, "\(context) row \(rIdx) cut off '\(t.text)' needs=\(t.neededSize) avail=\(t.availableSize)")
            }
            for i in 0..<inked.count {
                for j in (i + 1)..<inked.count {
                    let inter = inked[i].1.intersection(inked[j].1)
                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(context) row \(rIdx) overlap '\(inked[i].0.text)' (\(inked[i].1)) vs '\(inked[j].0.text)' (\(inked[j].1))")
                }
            }
        }
        #expect(sawWeekendSpan, "\(context): expected at least one row showing '\(expectedWeekendText)'")
    }

    @Test("Fourth round 2: Portfolio Trading hours column at 1440, 960, and 960 docked on Saturday noon & Monday 10 AM in EN & ZH and with custom widths is never cut or touching, and renders a198-hours-column-* pictures")
    func portfolioTradingHoursColumnAcrossWidthsMomentsLanguagesAndCustomWidth() async throws {
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // Canonical simulated market starts Fri Dec 4, 2026: first weekend is Fri Dec 4 8 PM -> Sun Dec 6 9 PM (trade date Mon Dec 7).
        let fri10AM = Self.day(2026, 12, 4).easternDate(hour: 10, minute: 0)
        let satNoon = Self.day(2026, 12, 5).easternDate(hour: 12, minute: 0)
        let mon10AM = Self.day(2026, 12, 7).easternDate(hour: 10, minute: 0)

        let langCases: [(lang: AppLanguageChoice, tag: String, theme: AppearanceThemeChoice, appearance: NSAppearance.Name, expectedWk: String)] = [
            (.english, "en", .dark, .darkAqua, "Fri 8:00 PM \u{2013} Mon 8:00 PM"),
            (.simplifiedChinese, "zh", .light, .aqua, "\u{5468}\u{4E94} 8:00 PM \u{2013} \u{5468}\u{4E00} 8:00 PM"),
        ]

        let layouts: [(tag: String, w: CGFloat, h: CGFloat, sidebar: Bool, docked: Bool)] = [
            ("1440", 1440, 900, true, false),
            ("960", 960, 868, true, false),
            ("960dock", 960, 868, false, true),
        ]

        for lc in langCases {
            try await AppUser.opensKeel(
                width: 1440,
                height: 900,
                settings: KeelSettings(theme: lc.theme, language: lc.lang, autoLockTimeout: .never),
                held: ["PLD": 50]
            ) { user in
                user.marketMoves = false
                let tv = user.controller.portfolioPageViewController.tableView

                // Show Trading hours column on Friday morning ("8:00 PM – 8:00 PM") and wait for contract facts to arrive.
                user.clock.setNow(fri10AM)
                await user.store.setPortfolioColumnVisible(.tradingHours, isVisible: true)
                await user.store.market.settled()
                user.controller.syncFromStore()
                await user.settle()
                let friThrIdx = try #require(tv.visiblePositionColumns.firstIndex(of: .tradingHours))
                let friWidth = tv.positionsTableView.tableColumns[friThrIdx].width

                // Transition from Friday ("8:00 PM – 8:00 PM") to Saturday noon ("Fri 8:00 PM – Mon 8:00 PM"):
                // under A195, text growth triggers one layout so nothing is cut.
                user.clock.setNow(satNoon)
                await user.store.market.settled()
                user.controller.syncFromStore()
                await user.settle()
                let satThrIdx = try #require(tv.visiblePositionColumns.firstIndex(of: .tradingHours))
                let satWidth = tv.positionsTableView.tableColumns[satThrIdx].width
                #expect(satWidth > friWidth, "\(lc.tag): Trading hours column must widen for weekend span (fri=\(friWidth), sat=\(satWidth))")

                for (momentTag, momentDate) in [("sat", satNoon), ("mon", mon10AM)] {
                    user.clock.setNow(momentDate)
                    user.controller.syncFromStore()
                    await user.settle()

                    for l in layouts {
                        await setPortfolioLayout(user, width: l.w, height: l.h, sidebar: l.sidebar, docked: l.docked)
                        try assertHoursColumnClean(
                            in: tv,
                            expectedWeekendText: lc.expectedWk,
                            context: "\(lc.tag) \(momentTag) \(l.tag)"
                        )
                        if momentTag == "sat" || l.tag == "1440" {
                            let png = try OffscreenRenderer.renderPNGData(
                                view: user.controller.workspaceRootView,
                                size: CGSize(width: l.w, height: l.h),
                                appearance: lc.appearance
                            )
                            try png.write(to: outDir.appendingPathComponent("a198-hours-column-\(l.tag)-\(momentTag)-\(lc.tag)-\(lc.theme.rawValue).png"))
                        }
                    }
                }

                // Custom user widths on Trading hours:
                // (a) Narrower custom width (150 pt < weekend span width): A195 widens it so nothing is cut.
                // (b) Wider custom width (240 pt > weekend span width): user's wider choice is kept.
                user.clock.setNow(satNoon)
                await setPortfolioLayout(user, width: 1440, height: 900, sidebar: true, docked: false)
                user.store.beginPortfolioColumnResize(column: .tradingHours, startX: 100)
                user.store.updatePortfolioColumnResize(currentX: 110) // 140 + 10 = 150 pt
                await user.store.endPortfolioColumnResize(cancelled: false)
                user.controller.syncFromStore()
                await user.settle()
                try assertHoursColumnClean(in: tv, expectedWeekendText: lc.expectedWk, context: "\(lc.tag) custom-150")

                user.store.beginPortfolioColumnResize(column: .tradingHours, startX: 100)
                user.store.updatePortfolioColumnResize(currentX: 190) // 150 + 90 = 240 pt
                await user.store.endPortfolioColumnResize(cancelled: false)
                user.controller.syncFromStore()
                await user.settle()
                #expect(abs((user.store.portfolioState.columnLayout.customWidths[.tradingHours] ?? 0) - 240) <= 0.5,
                        "\(lc.tag) custom-240 stored width should be kept")
                // At 1440 with 11 columns, A245 P5 shrinks the last column's air first so nothing is cut at the right;
                // widening the window to 1640 restores the full 240 pt width in both EN and ZH.
                try assertHoursColumnClean(in: tv, expectedWeekendText: lc.expectedWk, context: "\(lc.tag) custom-240-1440")
                await setPortfolioLayout(user, width: 1640, height: 900, sidebar: true, docked: false)
                let thrIdx = try #require(tv.visiblePositionColumns.firstIndex(of: .tradingHours))
                #expect(tv.positionsTableView.tableColumns[thrIdx].width >= 239.5, "\(lc.tag) custom-240 width should be respected in wider window")
                try assertHoursColumnClean(in: tv, expectedWeekendText: lc.expectedWk, context: "\(lc.tag) custom-240")
                await setPortfolioLayout(user, width: 1440, height: 900, sidebar: true, docked: false)
                let customPng = try OffscreenRenderer.renderPNGData(
                    view: user.controller.workspaceRootView,
                    size: CGSize(width: 1440, height: 900),
                    appearance: lc.appearance
                )
                try customPng.write(to: outDir.appendingPathComponent("a198-hours-column-custom-\(lc.tag)-\(lc.theme.rawValue).png"))

                await user.store.resetAllPortfolioColumns()
                await user.settle()
            }
        }
    }
}
