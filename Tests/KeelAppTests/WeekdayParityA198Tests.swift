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

/// Step A198 non-weekend byte-for-byte parity harness.
///
/// Uses only APIs present on base commit `a6e7894d` and does nothing unless `KEEL_A198_PARITY` names
/// an output folder. Writes deterministic texts and PNGs of all five places (timeline date button,
/// Portfolio > Filled, Trade > Activity, Alert preview header range, Trade > Facts trading hours) for:
/// - normal weekday at 10:00 AM, 5:00 PM, 9:00 PM ET
/// - Sunday 9:00 PM ET
/// - half day (Christmas Eve 11:30 AM ET)
/// in English and Simplified Chinese, narrow and wide.
@Suite("KeelApp A198: Non-weekend parity dump across the five places")
@MainActor
struct WeekdayParityA198Tests {
    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate {
        TradeDate(year: y, month: m, day: d)
    }

    private struct ClockCase {
        let tag: String
        let now: Date
        let fillTimestamp: Date
    }

    private static let cases: [ClockCase] = [
        ClockCase(
            tag: "normal10am",
            now: day(2026, 12, 17).easternDate(hour: 10, minute: 0),
            fillTimestamp: day(2026, 12, 17).easternDate(hour: 9, minute: 40)
        ),
        ClockCase(
            tag: "normal5pm",
            now: day(2026, 12, 17).easternDate(hour: 17, minute: 0),
            fillTimestamp: day(2026, 12, 17).easternDate(hour: 16, minute: 20)
        ),
        ClockCase(
            tag: "normal9pm",
            now: day(2026, 12, 17).easternDate(hour: 21, minute: 0),
            fillTimestamp: day(2026, 12, 17).easternDate(hour: 20, minute: 30)
        ),
        ClockCase(
            tag: "sun9pm",
            now: day(2026, 12, 27).easternDate(hour: 21, minute: 0),
            fillTimestamp: day(2026, 12, 27).easternDate(hour: 21, minute: 0)
        ),
        ClockCase(
            tag: "halfday",
            now: day(2026, 12, 24).easternDate(hour: 11, minute: 30),
            fillTimestamp: day(2026, 12, 24).easternDate(hour: 10, minute: 15)
        )
    ]

    private static func makeFiveMinBars(endingAt now: Date) -> [Bar] {
        var bars: [Bar] = []
        let endDay = EasternWallTime(date: now).calendarDate
        var cursor = endDay.addingCalendarDays(-7).easternDate(hour: 9, minute: 30)
        var idx = 0
        while cursor <= now {
            let sess = SessionSchedule.usEquities.session(at: cursor)
            if sess != .closed && sess != .weekend {
                let px = (120.0 + sin(Double(idx) * 0.17) * 2.0)
                let rounded = (px * 100.0).rounded() / 100.0
                bars.append(Bar(
                    timestamp: cursor,
                    open: rounded,
                    high: rounded + 0.40,
                    low: rounded - 0.35,
                    close: rounded + 0.10,
                    volume: 200 + (idx % 5) * 40,
                    interval: .minute5,
                    session: sess.rawValue
                ))
                idx += 1
            }
            cursor = cursor.addingTimeInterval(300)
        }
        return bars
    }

    private static func makeDailyBars(endingAt now: Date) -> [Bar] {
        var bars: [Bar] = []
        var d = EasternWallTime(date: now).calendarDate
        var idx = 0
        while bars.count < 8 {
            if SessionSchedule.usEquities.isTradingDay(d) {
                bars.append(Bar(
                    timestamp: d.easternDate(hour: 9, minute: 30),
                    open: 120.0,
                    high: 122.0,
                    low: 118.5,
                    close: 120.5 + Double(idx) * 0.1,
                    volume: 20_000,
                    interval: .day1,
                    session: SessionKind.regular.rawValue
                ))
                idx += 1
            }
            d = d.addingCalendarDays(-1)
        }
        return bars.reversed()
    }

    @Test("Dump deterministic non-weekend texts and pictures of the five places when KEEL_A198_PARITY is set")
    func dumpWeekdayParityWhenRequested() async throws {
        guard let rawDir = ProcessInfo.processInfo.environment["KEEL_A198_PARITY"], !rawDir.isEmpty else {
            return
        }
        OffscreenRenderer.prepareHeadlessApplication()
        let outDir = URL(fileURLWithPath: rawDir, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let languages: [(tag: String, choice: AppLanguageChoice)] = [
            ("en", .english),
            ("zh", .simplifiedChinese)
        ]

        for item in Self.cases {
            let fiveMin = Self.makeFiveMinBars(endingAt: item.now)
            let daily = Self.makeDailyBars(endingAt: item.now)
            let oneMin = [Bar(
                timestamp: item.now,
                open: 120.2,
                high: 120.6,
                low: 119.9,
                close: 120.5,
                volume: 100,
                interval: .minute1,
                session: SessionSchedule.usEquities.session(at: item.now).rawValue
            )]

            for lang in languages {
                let clock = TestClock(now: item.now)
                let broker = OtherMarketBroker(clock: clock, mode: .normal)
                let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a198-parity")
                defer { try? FileManager.default.removeItem(at: root) }
                let store = try KeelStore(
                    broker: broker,
                    clock: clock,
                    diskStore: DiskStore(rootDirectory: root),
                    effects: .silent(),
                    firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA", "QRNX"])])
                )
                try await store.start()
                if lang.choice != .english {
                    try await store.setLanguage(lang.choice)
                }
                let zzta = OtherMarketBroker.contract(for: "ZZTA")
                await store.selectSymbol("ZZTA")
                await store.market.settled()
                await broker.emit(.executionRecorded(try OrderExecution(
                    execId: "parity.\(item.tag)",
                    orderId: 801,
                    accountId: OtherMarketBroker.accountId,
                    contract: zzta,
                    side: .buy,
                    quantity: 20,
                    price: 120.50,
                    venue: "SMART",
                    timestamp: item.fillTimestamp,
                    commission: 1.0,
                    realizedPnL: 24.50
                )))
                await store.flushBrokerEvents()
                await broker.setBars(daily, for: "ZZTA", interval: .day1)
                await broker.setBars(fiveMin, for: "ZZTA", interval: .minute5)
                await broker.setBars(oneMin, for: "ZZTA", interval: .minute1)

                let win = MainWindowController(store: store, createLiveWindow: false)
                win.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
                win.syncFromStore()
                win.workspaceRootView.layoutSubtreeIfNeeded()

                // 1. Timeline
                _ = await store.dispatchCommand(.trade)
                win.syncFromStore()
                win.workspaceRootView.layoutSubtreeIfNeeded()
                let tl = win.tradePageViewController.replayTimelineBarView
                let tlText = [
                    "dateLabel=\(tl.viewModel.dateLabel)",
                    "timeLabelET=\(tl.viewModel.timeLabelET)",
                    "dateButtonA11y=\(tl.dateButton.accessibilityTitle() ?? "")",
                    "barA11y=\(tl.accessibilityLabel() ?? "")"
                ].joined(separator: "\n") + "\n"
                for (wTag, size) in [("narrow", CGSize(width: 640, height: 42)), ("wide", CGSize(width: 1_100, height: 42))] {
                    let base = "timeline_\(item.tag)_\(lang.tag)_\(wTag)"
                    try Data(tlText.utf8).write(to: outDir.appendingPathComponent("\(base).txt"))
                    let png = try OffscreenRenderer.renderPNGData(view: tl, size: size, appearance: .darkAqua, scale: 1.0)
                    try png.write(to: outDir.appendingPathComponent("\(base).png"))
                }

                // 2. Trade > Facts
                store.selectTradeDetailTab(.facts)
                win.syncFromStore()
                win.workspaceRootView.layoutSubtreeIfNeeded()
                let factsView = win.tradePageViewController.detailViewController.factsView
                let hoursSec = factsView.viewModel?.sections.first { $0.id == "hours" }
                var factsLines = ["hoursTitle=\(hoursSec?.title ?? "")"]
                for row in hoursSec?.rows ?? [] {
                    factsLines.append("row id=\(row.id) label=\(row.label) value=\(row.value) now=\(row.isCurrentSessionNow ? 1 : 0)")
                }
                let factsText = factsLines.joined(separator: "\n") + "\n"
                for (wTag, size) in [("narrow", CGSize(width: 340, height: 340)), ("wide", CGSize(width: 620, height: 340))] {
                    let base = "facts_\(item.tag)_\(lang.tag)_\(wTag)"
                    try Data(factsText.utf8).write(to: outDir.appendingPathComponent("\(base).txt"))
                    let png = try OffscreenRenderer.renderPNGData(view: factsView, size: size, appearance: .darkAqua, scale: 1.0)
                    try png.write(to: outDir.appendingPathComponent("\(base).png"))
                }

                // 3. Trade > Activity
                store.selectTradeDetailTab(.activity)
                win.syncFromStore()
                win.workspaceRootView.layoutSubtreeIfNeeded()
                let actView = win.tradePageViewController.detailViewController.activityView
                var actLines: [String] = []
                for grp in actView.viewModel?.dayGroups ?? [] {
                    actLines.append("group id=\(grp.id) title=\(grp.title)")
                    for row in grp.rows {
                        actLines.append("  row id=\(row.id) kind=\(row.kind) time=\(row.timeLabel) word=\(row.kindWord) summary=\(row.summaryText)")
                    }
                }
                let actText = actLines.joined(separator: "\n") + "\n"
                for (wTag, size) in [("narrow", CGSize(width: 360, height: 240)), ("wide", CGSize(width: 640, height: 240))] {
                    let base = "activity_\(item.tag)_\(lang.tag)_\(wTag)"
                    try Data(actText.utf8).write(to: outDir.appendingPathComponent("\(base).txt"))
                    let png = try OffscreenRenderer.renderPNGData(view: actView, size: size, appearance: .darkAqua, scale: 1.0)
                    try png.write(to: outDir.appendingPathComponent("\(base).png"))
                }

                // 4. Portfolio > Filled
                _ = await store.dispatchCommand(.portfolio)
                store.selectPortfolioTab(.filled)
                win.syncFromStore()
                win.workspaceRootView.layoutSubtreeIfNeeded()
                let pfTable = win.portfolioPageViewController.tableView
                var pfLines: [String] = []
                for sec in pfTable.portfolioViewModel.filledTab.daySections {
                    pfLines.append("section id=\(sec.id) td=\(sec.tradeDate.yyyymmdd) dayLabel=\(sec.dayLabel) count=\(sec.fillCountLabel)")
                    for row in sec.rows {
                        pfLines.append("  row id=\(row.id) time=\(row.timeLabel) sym=\(row.instrumentLabel) side=\(row.sideWord) qty=\(row.quantityText) px=\(row.priceText)")
                    }
                }
                let pfText = pfLines.joined(separator: "\n") + "\n"
                for (wTag, size) in [("narrow", CGSize(width: 720, height: 240)), ("wide", CGSize(width: 1_160, height: 240))] {
                    let base = "filled_\(item.tag)_\(lang.tag)_\(wTag)"
                    try Data(pfText.utf8).write(to: outDir.appendingPathComponent("\(base).txt"))
                    let png = try OffscreenRenderer.renderPNGData(view: pfTable, size: size, appearance: .darkAqua, scale: 1.0)
                    try png.write(to: outDir.appendingPathComponent("\(base).png"))
                }

                // 5. Alert preview
                store.openSheet("alertwin", argument: "ZZTA")
                await win.alertWindowSheetController.waitForHistory()
                win.alertWindowSheetController.viewModel?.chooseHours(.allSessions)
                win.syncFromStore()
                win.workspaceRootView.layoutSubtreeIfNeeded()
                let previewCol = win.alertWindowSheetController.bodyView.previewColumn
                let alertPreview = win.alertWindowSheetController.viewModel?.preview
                let alertText = [
                    "caption=\(alertPreview?.caption ?? "")",
                    "countText=\(alertPreview?.countText ?? "")",
                    "dateRangeText=\(alertPreview?.dateRangeText ?? "")",
                    "rangeLabel=\(previewCol.rangeLabel.text)"
                ].joined(separator: "\n") + "\n"
                for (wTag, size) in [("narrow", CGSize(width: 380, height: 420)), ("wide", CGSize(width: 500, height: 420))] {
                    let base = "alert_\(item.tag)_\(lang.tag)_\(wTag)"
                    try Data(alertText.utf8).write(to: outDir.appendingPathComponent("\(base).txt"))
                    let png = try OffscreenRenderer.renderPNGData(view: previewCol, size: size, appearance: .darkAqua, scale: 1.0)
                    try png.write(to: outDir.appendingPathComponent("\(base).png"))
                }

                store.closeSheet("alertwin")
                await store.shutdown()
            }
        }
    }
}
