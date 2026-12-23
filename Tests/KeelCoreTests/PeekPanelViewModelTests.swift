import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

@Suite("KeelCore T17 — Space Quick Look (Peek) View Models for All 11 Kinds, Geometry, Walk, and Replay Moment Card")
struct PeekPanelViewModelTests {

    private func assertRailInvariants(_ stage: PeekStageViewModel, label: String) {
        for entry in stage.rail {
            #expect(
                !entry.exceedsCharacterBudget,
                "Rail entry '\(entry.label)' (\(entry.priceText)) exceeded character budget on \(label)"
            )
            #expect(entry.top >= stage.geometry.railMinTop - 0.1)
            #expect(entry.bottom <= stage.geometry.railMaxBottom + 0.1)
        }
        if stage.rail.count >= 2 {
            for idx in 1..<stage.rail.count {
                let prev = stage.rail[idx - 1]
                let curr = stage.rail[idx]
                let pitch = curr.top - prev.top
                let requiredPitch = (prev.line3 != nil) ? 51.0 : 36.0
                #expect(
                    pitch >= requiredPitch - 0.05,
                    "Expected pitch >= \(requiredPitch) pt between '\(prev.label)' and '\(curr.label)' on \(label), got \(pitch)"
                )
            }
        }
    }

    // MARK: - 1. Kinds 1 (`stockPosition`), 2 (`optionPosition`), and 11 (`severalPositions`)

    @Test("Kinds 1, 2, and 11 project NVDA stock position, TSLA Dec 18 340 Put time-left strip & assignment, and Several % multi-series + Open as Charts")
    @MainActor
    func positionOptionPositionAndSeveralKinds() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        // Kind 1 (`QK1`): Stock position NVDA
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        let nvdaVM = await store.settledPeekPanel()
        #expect(nvdaVM.isOpen == true)
        #expect(nvdaVM.kind == .stockPosition)
        #expect(nvdaVM.panelWidth == 520.0)
        #expect(nvdaVM.panelHeight <= 600.0)
        #expect(nvdaVM.titleBar.hasPager == false)
        #expect(nvdaVM.titleBar.title == "NVDA")
        #expect(nvdaVM.titleBar.kindLabel == "Position")
        #expect(nvdaVM.head.answerValue == "+4,890.00")
        #expect(nvdaVM.head.answerWord == "unrealized")
        #expect(nvdaVM.head.pillText == "+4.63%")
        #expect(nvdaVM.head.fitsAnswerWidthBudget == true)
        #expect(nvdaVM.head.quoteColumn?.hasSymbolPrefix == false)
        #expect(nvdaVM.tabRow.tabs.map(\.id) == [.overview, .book, .news, .details])
        #expect(nvdaVM.stage.rail.count == 4) // Alert 190, Last 184.35, Avg 176.20, Sell stop 172 (3-line)
        #expect(nvdaVM.stage.rail.contains(where: { $0.line3?.contains("against cost") == true }))
        assertRailInvariants(nvdaVM.stage, label: "QK1 NVDA")
        #expect(nvdaVM.overviewFacts.count == 6)
        #expect(nvdaVM.commandBar.buttons.map(\.keyCap) == ["B", "S", "C", "O"])
        #expect(nvdaVM.commandBar.hasMoreButton == true)
        #expect(nvdaVM.commandBar.moreItems.count == 2)
        #expect(nvdaVM.footer.text.contains("Closing cancels Sell stop 172.00"))

        // Range switches (`1D -> 1M` candles -> `1D` line)
        store.selectPeekRange(.oneMonth)
        let nvda1M = await store.settledPeekPanel()
        #expect(nvda1M.stage.isCandleSeries == true)
        #expect(nvda1M.stage.isLineSeries == false)
        store.selectPeekRange(.oneDay)

        // Book & News tabs hide range selector in place without shifting tabs
        store.selectPeekTab(.book)
        for _ in 0..<30 { // The tape begins with the subscription: IB sends no earlier trades.
            _ = await store.settledPeekPanel()
            await store.simulationControl?.stepTick()
        }
        let nvdaBook = await store.settledPeekPanel()
        #expect(nvdaBook.activeTab == .book)
        #expect(nvdaBook.isBookVisible == true)
        #expect(nvdaBook.tabRow.isRightControlHiddenKeepingPlace == true)
        #expect(nvdaBook.bookTab?.asks.count == 8)
        #expect(nvdaBook.bookTab?.bids.count == 8)
        #expect(nvdaBook.bookTab?.prints.count == 15)

        store.selectPeekTab(.news)
        let nvdaNews = await store.settledPeekPanel()
        #expect(nvdaNews.isNewsVisible == true)
        #expect(!nvdaNews.newsItems.isEmpty)
        #expect(nvdaNews.newsItems.allSatisfy { !$0.headline.hasPrefix("{") })
        store.selectPeekTab(.overview)

        // Kind 2 (`QK2`): Option position TSLA Dec 18 340 Put
        store.setSelection(.position(id: "TSLA-P340"))
        let tslaOptVM = await store.settledPeekPanel()
        #expect(tslaOptVM.kind == .optionPosition)
        #expect(tslaOptVM.titleBar.title == "TSLA Dec 18 340 Put")
        #expect(tslaOptVM.head.quoteColumn?.symbol == "TSLA")
        #expect(tslaOptVM.head.quoteColumn?.hasSymbolPrefix == true)
        #expect(tslaOptVM.head.fitsAnswerWidthBudget == true)
        // Coincident Strike 340.00 & Alert below 340.00 carry `isCoincidentPair == true`
        let coincidentLevels = tslaOptVM.stage.levels.filter(\.isCoincidentPair)
        #expect(coincidentLevels.count == 2)
        assertRailInvariants(tslaOptVM.stage, label: "QK2 TSLA-P340")

        let strip = try #require(tslaOptVM.optionTimeLeftStrip)
        #expect(strip.valueText == "14 days")
        #expect(strip.days.count == 15)
        #expect(strip.days.first?.isToday == true)
        #expect(strip.days.last?.isExpiryDay == true)
        #expect(tslaOptVM.overviewFacts.count == 4) // 4 facts under Time-left strip -> zero scroll
        #expect(tslaOptVM.commandBar.buttons.first?.title == "Buy to Close\u{2026}")
        #expect(tslaOptVM.commandBar.buttons.map(\.keyCap) == ["C", "O", nil])
        let expiryGroup = try #require(tslaOptVM.detailGroups.first(where: { $0.id == "g-expiry" }))
        #expect(expiryGroup.rows.contains { row in
            if case .sentence(let text, _) = row.kind {
                return text.contains("assigned and buy 200 TSLA for 68,000.00")
            }
            return false
        })

        // Kind 11 (`QK11`): Multi-select 4 positions (`NVDA`, `AAPL`, `MSFT`, `TSLA-P340`)
        store.setSelection(.position(id: "NVDA"))
        #expect(store.toggleMultiSelectedPosition(id: "AAPL") == true)
        #expect(store.toggleMultiSelectedPosition(id: "MSFT") == true)
        #expect(store.toggleMultiSelectedPosition(id: "TSLA-P340") == true)

        let severalVM = await store.settledPeekPanel()
        #expect(severalVM.kind == .severalPositions)
        #expect(severalVM.titleBar.title == "4 positions")
        #expect(severalVM.head.rightColumnMode == .none)
        #expect(severalVM.head.fitsAnswerWidthBudget == true)
        // Up to 3 stock series drawn with distinguishable `.line1`, `.line2`, `.line3` styles + `Prev. close` 0%
        #expect(severalVM.stage.customPaths.map(\.style) == [.line1, .line2, .line3])
        #expect(severalVM.stage.rail.count == 4)
        assertRailInvariants(severalVM.stage, label: "QK11 Several")

        let table = try #require(severalVM.severalTable)
        #expect(table.rows.count == 4)
        #expect(table.isScrollableWithBottomFade == true)
        #expect(table.symbolHeaderTitle.contains("1 more"))

        // Executing `Open as Charts` creates/selects `"Selected positions"` set and navigates to `.charts`
        #expect(await store.executePeekCommand(severalVM.openReturnAction) == true)
        #expect(store.activePage == .charts)
        #expect(store.overlays.isPeekOpen == false)
        let activeList = try #require(store.watchlists.first(where: { $0.id == store.chartsGridState.activeSetId }))
        #expect(activeList.name == "Selected positions")
        #expect(Set(activeList.symbols) == Set(["NVDA", "AAPL", "MSFT", "TSLA"]))

        await store.shutdown()
    }

    // MARK: - 2. Kinds 4 (`workingOrder`), 5 (`fill`), 6 (`cancelledOrder`), and 9 (`tradingDay`)

    @Test("Kinds 4, 5, 6, and 9 honor T23 placement/cancelled rules, coverage bar, past-day fills, span marks, and Thu Dec 3 P&L curve")
    @MainActor
    func workingOrderFillCancelledAndTradingDayKinds() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()
        store.openPeek()

        // Kind 4 (`QK4`): Working order `o2` (AMD Buy 200 limit 134.00, Extended hours)
        store.selectPortfolioTab(.orders)
        store.setSelection(.order(id: "o2"))
        let orderVM = await store.settledPeekPanel()
        #expect(orderVM.kind == .workingOrder)
        #expect(orderVM.titleBar.title == "AMD")
        #expect(orderVM.head.answerValue == "Buy 200 @ 134.00")
        #expect(orderVM.head.fitsAnswerWidthBudget == true)
        assertRailInvariants(orderVM.stage, label: "QK4 AMD Working Order")
        // T23: Startup IB open order has no invented placement timestamp
        let placedFact = try #require(orderVM.overviewFacts.first(where: { $0.id == "f-placed" }))
        if case .text(let val, let tone, _, _, _) = placedFact.kind {
            #expect(val == "Not in the record")
            #expect(tone == .muted)
        } else {
            Issue.record("Expected text fact for Placed")
        }
        #expect(orderVM.stage.markers.contains(where: { $0.label.hasPrefix("Closest ") }))

        // Coverage bar in Details (`Extended hours`, omitting `"9 PM"` collision tick at 488 pt)
        let hoursGroup = try #require(orderVM.detailGroups.first(where: { $0.id == "g-hours" }))
        let cov = try #require(hoursGroup.coverageBar)
        #expect(cov.choice == .extended)
        #expect(!cov.segments.isEmpty)
        #expect(!cov.ticks.map(\.label).contains("9 PM"))

        // Recording a session placement timestamp shows `Today <time>` and adds the `Placed` marker
        store.recordPeekOrderPlacedAt(BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 605), forOrderId: "o2")
        let sessionPlacedVM = await store.settledPeekPanel()
        #expect(sessionPlacedVM.stage.markers.contains(where: { $0.label == "Placed 10:05 AM" }))

        // Kind 5 (`QK5`): Today's fill `f1` (AAPL Sold 100 @ 222.80) and past-day fill (`Thu, Dec 3`)
        store.selectPortfolioTab(.filled)
        store.setPortfolioFillRange(.sevenDays)
        store.setSelection(.fill(id: "f1"))
        let fillVM = await store.settledPeekPanel()
        #expect(fillVM.kind == .fill)
        #expect(fillVM.head.pillText == nil) // Kind 5 omits pill to fit 368 pt budget
        #expect(fillVM.head.fitsAnswerWidthBudget == true)
        #expect(fillVM.stage.isPastTradeDate == false)
        assertRailInvariants(fillVM.stage, label: "QK5 Today Fill")

        let pastExec = try #require(CanonicalMarket.executions.first(where: { ($0.tradeDayOffset ?? 0) == -1 }))
        store.setSelection(.fill(id: pastExec.id))
        let pastFillVM = await store.settledPeekPanel()
        #expect(pastFillVM.kind == .fill)
        #expect(pastFillVM.stage.isPastTradeDate == true)
        #expect(pastFillVM.stage.hasNowDot == false)
        #expect(pastFillVM.overviewFacts.contains(where: { $0.id == "f-bar5" }))
        assertRailInvariants(pastFillVM.stage, label: "QK5 Past Fill")

        // Kind 6 (`QK6`): Cancelled order `c1` (NVDA Sell 100 limit 195.00, Cancelled 11:05 AM)
        store.selectPortfolioTab(.cancelled)
        store.setSelection(.cancelledOrder(id: "c1"))
        let cancelVM = await store.settledPeekPanel()
        #expect(cancelVM.kind == .cancelledOrder)
        #expect(cancelVM.titleBar.title == "NVDA")
        #expect(cancelVM.head.pillText == "Cancelled")
        let spanMarks = try #require(cancelVM.stage.cancelledSpanMarks)
        #expect(spanMarks.showStartFade == true)
        #expect(spanMarks.showEndCap == true)
        #expect(!spanMarks.dropPath.isEmpty)
        assertRailInvariants(cancelVM.stage, label: "QK6 Cancelled NVDA")

        let recordGroup = try #require(cancelVM.detailGroups.first(where: { $0.id == "g-record" }))
        #expect(recordGroup.rows.contains { row in
            if case .sentence(let txt, _) = row.kind {
                return txt == CompletedOrder.cancelledTodayOnlySentence
            }
            return false
        })

        // `Place Again…` opens Order Window with the cancelled order's fields and never sends an order
        let ordersCountBefore = store.liveOpenOrders.count
        let placeAgainBtn = try #require(cancelVM.commandBar.buttons.first)
        #expect(placeAgainBtn.title == "Place Again\u{2026}")
        #expect(await store.executePeekCommand(placeAgainBtn.action) == true)
        #expect(store.liveOpenOrders.count == ordersCountBefore)
        #expect(store.activeOrderDraft?.contract.symbol == "NVDA")
        #expect(store.activeOrderDraft?.limitPrice == 195.00)
        store.closeOrderWindowParkingDraft()

        // Kind 9 (`Q-P-Day`): Trading day `Thu, Dec 3` (`d-1`) account P&L curve
        try await store.recordKnownDays(before: 1)
        let schedule = SessionSchedule.usEquities
        let today = schedule.tradeDate(at: clock.now)
        let thursday = schedule.previousTradingDay(before: today)
        let atClose = try await dayPnLByHand(store, on: thursday, at: thursday.easternDate(minuteOfDay: 960))
        let atEnd = try await dayPnLByHand(store, on: thursday, at: thursday.easternDate(minuteOfDay: 1_200))
        store.setSelection(.tradeDay(id: "d-1"))
        let dayVM = await store.settledPeekPanel()
        #expect(dayVM.kind == .tradingDay)
        #expect(dayVM.titleBar.kindLabel == "Trading day")
        #expect(dayVM.tabRow.rightControlKind == .none) // No range control on single trading day
        #expect(dayVM.stage.isCustomNonPricePlot == true)
        #expect(dayVM.head.answerValue == atClose)
        #expect(dayVM.stage.rail.contains(where: { $0.label == "Zero" }))
        #expect(dayVM.stage.rail.contains(where: { $0.label == "Day P&L" && $0.priceText == atClose }))
        #expect(dayVM.stage.rail.contains(where: { $0.label == "At 8:00 PM" && $0.priceText == atEnd }))
        assertRailInvariants(dayVM.stage, label: "Q-P-Day Thu Dec 3")

        await store.shutdown()
    }

    /// The day P&L out of the definition: what was held at the start moved from the close before, what was traded from its price.
    @MainActor
    private func dayPnLByHand(_ store: KeelStore, on date: TradeDate, at moment: Date) async throws -> String {
        let schedule = SessionSchedule.usEquities
        let before = schedule.previousTradingDay(before: date)
        let fills = store.liveExecutions.filter { schedule.tradeDate(at: $0.timestamp) >= date }
        var contracts: [String: Contract] = [:]
        var quantities: [String: Int] = [:]
        for position in store.livePositions {
            contracts[position.contract.id] = position.contract
            quantities[position.contract.id] = position.quantity
        }
        for fill in fills {
            contracts[fill.contract.id] = fill.contract
            quantities[fill.contract.id, default: 0] -= fill.side == .sell ? -fill.quantity : fill.quantity
        }
        var total = 0.0
        for (id, contract) in contracts {
            func price(_ day: TradeDate, _ end: Date) async throws -> Double {
                let bars = try await store.broker.bars(
                    contract: contract, interval: .minute5, query: .tradeDay(day), extendedHours: true, keepUpToDate: false
                )
                return try #require(bars.last { $0.timestamp.addingTimeInterval(300) <= end }?.close)
            }
            // IB's own close of a day: the daily bar, or the last hour of an option's Regular session.
            func close(of day: TradeDate) async throws -> Double {
                let isOption = contract.kind == .option
                let closes = try await store.broker.bars(
                    contract: contract, interval: isOption ? .hour1 : .day1, query: .tradeDay(day), extendedHours: false, keepUpToDate: false
                )
                return try #require(closes.last { TradeDate(easternCalendarDateOf: $0.timestamp) == day }?.close)
            }
            let closeBefore = try await close(of: before)
            let isAtClose = moment == date.easternDate(minuteOfDay: 960)
            let now = isAtClose ? try await close(of: date) : try await price(date, moment)
            total += Double((quantities[id] ?? 0) * contract.multiplier) * (now - closeBefore)
            for fill in fills where fill.contract.id == id && schedule.tradeDate(at: fill.timestamp) == date && fill.timestamp <= moment {
                total += Double((fill.side == .sell ? -fill.quantity : fill.quantity) * contract.multiplier) * (now - fill.price)
            }
        }
        return KeelFormat.signed(total, decimals: 2)
    }

    // MARK: - 3. Kinds 3 (`symbol`), 7 (`optionContract`), 8 (`notification` + R4), and 10 (`index`)

    @Test("Kinds 3, 7, 8, and 10 cover AMZN side quote & replay Book, Option Contract Payoff|Price, Notification gap bracket & R4 unread invariant, and SPX/VIX indices")
    @MainActor
    func symbolOptionContractNotificationAndIndexKinds() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()
        store.openPeek()

        // Kind 3 (`QK3`): Stock symbol AMZN (`.side` head column, `1Y` 52-week high marker)
        store.setSelection(.symbol("AMZN"))
        let amznVM = await store.settledPeekPanel()
        #expect(amznVM.kind == .symbol)
        #expect(amznVM.head.rightColumnMode == .side)
        #expect(amznVM.head.quoteColumn?.lastText == "")
        #expect(amznVM.head.quoteColumn?.sideRows.map(\.label) == ["Bid \u{00D7} ask", "Volume"])
        #expect(amznVM.head.fitsAnswerWidthBudget == true)
        assertRailInvariants(amznVM.stage, label: "QK3 AMZN")

        store.selectPeekRange(.oneYear)
        let amzn1Y = await store.settledPeekPanel()
        #expect(amzn1Y.stage.markers.contains(where: { $0.label.contains("52-week high") }))
        store.selectPeekRange(.oneDay)

        // Kind 7 (`Q-P-Contract`): Single option contract `NVDA Dec 18 185 Call` (`Payoff | Price`)
        let nvdaCall = try CanonicalMarket.optionContract(
            underlying: "NVDA",
            expiry: "20261218",
            strike: 185.0,
            right: .call
        )
        store.previewOptionContract(nvdaCall)
        let contractPayoffVM = await store.settledPeekPanel()
        #expect(contractPayoffVM.kind == .optionContract)
        #expect(contractPayoffVM.titleBar.title == "NVDA Dec 18 185 Call")
        #expect(contractPayoffVM.tabRow.rightControlKind == .contractPicture(selected: .payoff))
        #expect(contractPayoffVM.stage.isCustomNonPricePlot == true)
        #expect(contractPayoffVM.stage.verticalLines.count == 3) // Strike, Breakeven, Today
        #expect(contractPayoffVM.stage.customPaths.contains(where: { $0.style == .payoffGain }))
        #expect(contractPayoffVM.stage.customPaths.contains(where: { $0.style == .payoffLoss }))
        assertRailInvariants(contractPayoffVM.stage, label: "Kind 7 Payoff")

        store.selectPeekContractPictureMode(.price)
        let contractPriceVM = await store.settledPeekPanel()
        #expect(contractPriceVM.tabRow.rightControlKind == .contractPicture(selected: .price))
        #expect(contractPriceVM.stage.isLineSeries == true)
        #expect(contractPriceVM.stage.rail.map(\.label).contains("Strike"))
        assertRailInvariants(contractPriceVM.stage, label: "Kind 7 Price")
        store.previewOptionContract(nil)

        // Kind 8 (`QK8`): Notification `n1` (Rejected AAPL stop 220.00) & R4 Unread Preservation!
        await store.navigate(to: .notifications)
        store.setSelection(.notification(id: "n1"))
        let unreadBefore = store.notificationEntries.filter { $0.item.isUnread }.map(\.id)
        #expect(unreadBefore.contains("n1"))

        let notifVM = await store.settledPeekPanel()
        #expect(notifVM.kind == .notification)
        #expect(notifVM.head.pillText == "Unread")
        #expect(notifVM.stage.customPaths.contains(where: { $0.style == .rejectedStopGapBracket }))
        assertRailInvariants(notifVM.stage, label: "QK8 Rejected Stop n1")
        // R4: Previewing leaves `n1` unread
        #expect(store.notificationEntries.first(where: { $0.id == "n1" })?.item.isUnread == true)

        // R4: Walking `↓` across Notifications previews the next entries without marking ANY notification read!
        store.notificationsCategory = .all
        let n1Index = try #require(store.notificationEntries.firstIndex(where: { $0.id == "n1" }))
        let expectedSecondNotifId = store.notificationEntries[n1Index + 1].id
        #expect(store.walkPeekSelection(key: .down) == true)
        #expect(store.selection == .notification(id: expectedSecondNotifId))
        _ = await store.settledPeekPanel()
        #expect(store.walkPeekSelection(key: .down) == true)
        let unreadAfterWalk = store.notificationEntries.filter { $0.item.isUnread }.map(\.id)
        #expect(unreadAfterWalk == unreadBefore)

        // Explicit `Mark as Read` toggles read state; `Fix and Send Again…` opens STP draft at 220.00 without sending
        store.setSelection(.notification(id: "n1"))
        let ordersBeforeNotifGo = store.liveOpenOrders.count
        #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "n1")) == true)
        #expect(store.notificationEntries.first(where: { $0.id == "n1" })?.item.isUnread == false)
        #expect(store.activeOrderDraft?.contract.symbol == "AAPL")
        #expect(store.activeOrderDraft?.orderType == "STP")
        #expect(store.activeOrderDraft?.stopPrice == 220.00)
        #expect(store.liveOpenOrders.count == ordersBeforeNotifGo)
        store.closeOrderWindowParkingDraft()

        // Kind 10 (`QK10`): Read-only US indices `SPX` and inverse `VIX`
        store.openPeek()
        store.setSelection(.index("SPX"))
        let spxVM = await store.settledPeekPanel()
        #expect(spxVM.kind == .index)
        #expect(spxVM.head.rightColumnMode == .side)
        #expect(spxVM.head.quoteColumn?.sideRows.map(\.label) == ["Regular range"])
        #expect(spxVM.head.fitsAnswerWidthBudget == true)
        #expect(spxVM.stage.rail.contains(where: { $0.label == "Prev. close" }))
        assertRailInvariants(spxVM.stage, label: "QK10 SPX")
        #expect(spxVM.commandBar.buttons.first?.title == "Open SPY")

        // Walk Market Strip indices via `←` / `→` (`SPX -> NDX -> RUT -> VIX`)
        #expect(store.walkPeekSelection(key: .right) == true)
        #expect(store.selection == .index("NDX"))
        #expect(store.walkPeekSelection(key: .right) == true)
        #expect(store.selection == .index("RUT"))
        #expect(store.walkPeekSelection(key: .right) == true)
        #expect(store.selection == .index("VIX"))

        let vixVM = await store.settledPeekPanel()
        #expect(vixVM.kind == .index)
        #expect(vixVM.commandBar.buttons.first?.title == "Open VIX")
        // Canonical VIX change is positive (+3.10%), which is unfavorable (`.down` / `.red`) under inverse VIX coloring (`index.js` `QK10tone`)
        #expect(vixVM.head.answerWord.contains("+"))
        #expect(vixVM.head.answerWordTone == .down)
        #expect(vixVM.head.answerWordColorRole == .red)
        #expect(spxVM.head.answerWordTone == .up)
        #expect(spxVM.head.answerWordColorRole == .green)

        await store.shutdown()
    }

    // MARK: - 4. R1–R12 Geometry, Tab Fallback, Trade R4 Walk, Key Caps, and Replay `"This Moment"` Card

    @Test("Docked R1 zero-overlap & fitted columns, floating R2 clamp/home/reopen, tab fallback, Trade R4 symbol preservation, R10 key caps, and Replay This Moment card")
    @MainActor
    func geometryTabFallbackTradeWalkKeyCapsAndReplayMomentCard() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        // R1: Docked home at 1440 pt reserves 534 pt (`520 + 14`), zero content overlap, fitted `Positions` columns
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        let dockedVM = await store.settledPeekPanel(windowWidth: 1_440.0, windowHeight: 876.0)
        #expect(dockedVM.isDocked == true)
        #expect(dockedVM.isFloating == false)
        #expect(dockedVM.layout.dockedReservationWidth == 534.0)
        #expect(dockedVM.layout.overlapsContentWhileDocked == false)
        #expect(dockedVM.layout.contentRect.x + dockedVM.layout.contentRect.width <= dockedVM.layout.panelRect.x)
        let fitted = try #require(dockedVM.layout.fittedPositionsTable)
        #expect(fitted.fittedColumns.contains(.symbol))
        #expect(fitted.fittedColumns.contains(.quantity))
        #expect(fitted.fittedColumns.contains(.last))
        #expect(fitted.fittedColumns.contains(.unrealized))
        #expect(fitted.hasResizeGrips == false)

        // R2: Dragging < 3 pt stays docked; >= 3 pt detaches to float and clamps to window bounds
        store.beginPeekTitleBarDrag()
        store.updatePeekTitleBarDrag(deltaX: -1.5, deltaY: 1.0)
        #expect(await store.settledPeekPanel().isDocked == true)
        store.updatePeekTitleBarDrag(deltaX: -400.0, deltaY: -500.0) // clamps y to 58
        store.endPeekTitleBarDrag()
        let floatedVM = await store.settledPeekPanel()
        #expect(floatedVM.isFloating == true)
        #expect(floatedVM.isDocked == false)
        #expect(floatedVM.layout.panelRect.y == 58.0)
        #expect(floatedVM.layout.dockedReservationWidth == 0.0)

        // Double-click title bar returns panel to docked home
        store.dockPeekHome()
        #expect(await store.settledPeekPanel().isDocked == true)

        // Floating, closing (`Esc`), and reopening (`Space`) always starts docked at home (`R2`)
        store.floatPeek(to: PeekPanelPoint(x: 2_000.0, y: 900.0))
        let clampedFloat = await store.settledPeekPanel()
        #expect(clampedFloat.layout.panelRect.x == 912.0)
        #expect(clampedFloat.layout.panelRect.y == 286.0)
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .escape)) == true)
        #expect(store.overlays.isPeekOpen == false)
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .space)) == true)
        #expect(await store.settledPeekPanel().isDocked == true)

        // Tab fallback (`PANEL.md` v2.3 #11): `Book` on `NVDA` -> walk to `TSLA-P340` (`Overview · Details` only)
        // falls back `activeTab` to `.overview` WITH range control visible, and restores `Book` on `AAPL`!
        store.selectPeekTab(.book)
        #expect(await store.settledPeekPanel().activeTab == .book)
        store.setSelection(.position(id: "TSLA-P340"))
        let fallbackOptVM = await store.settledPeekPanel()
        #expect(fallbackOptVM.activeTab == .overview)
        #expect(fallbackOptVM.isOverviewVisible == true)
        #expect(fallbackOptVM.tabRow.isRightControlHiddenKeepingPlace == false)
        store.setSelection(.position(id: "AAPL"))
        #expect(await store.settledPeekPanel().activeTab == .book)
        store.selectPeekTab(.overview)

        // R10: Pressing `C` on `AAPL` opens Close Position Review without sending; pressing `O` opens Option Chain
        let openOrdersBeforeKey = store.liveOpenOrders.count
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .character("c"))) == true)
        #expect(store.isOrderReviewOpen == true)
        #expect(store.openedReview() != nil, "the review the preview opens must be the one the review sheet can show")
        #expect(store.liveOpenOrders.count == openOrdersBeforeKey)
        _ = await store.handleEscape() // Cancel review

        store.setSelection(.position(id: "NVDA"))
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .character("o"))) == true)
        #expect(store.activePage == .trade)
        #expect(store.navigation.tradeSubView == .optionChain)

        // R4 on Trade (`List`): Walking Watchlist symbols in Peek preserves `navigation.activeSymbol` (`NVDA`);
        // `Esc` closes `More` menu first, then closes Peek restoring `selection == .symbol("NVDA")`!
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.openPeek()
        store.previewWatchlistSymbolInPeek("AMZN")
        #expect(store.activeSymbol == "NVDA")
        #expect(await store.settledPeekPanel().titleBar.title == "AMZN")
        #expect(store.walkPeekSelection(key: .down) == true)
        #expect(store.activeSymbol == "NVDA")
        #expect(await store.settledPeekPanel().titleBar.title == "META")

        // Open `More` menu on a kind that has one (`NVDA` on Portfolio) and verify two-step `Esc`
        store.closePeek()
        #expect(store.activeSymbol == "NVDA")
        #expect(store.selection == .symbol("NVDA"))

        // Pressing `Return` while previewing `AMZN` on Trade commits `navigation.activeSymbol` to `"AMZN"`
        store.openPeek()
        store.previewWatchlistSymbolInPeek("AMZN")
        #expect(store.activeSymbol == "NVDA")
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .return)) == true)
        #expect(store.overlays.isPeekOpen == false)
        #expect(store.activeSymbol == "AMZN")

        // Two-step `Esc` with `More` menu open (`PANEL.md` v2.3 #8)
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.positions)
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        store.togglePeekMoreMenu()
        #expect(await store.settledPeekPanel().commandBar.isMoreMenuOpen == true)
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .escape)) == true)
        #expect(store.overlays.isPeekOpen == true)
        #expect(store.overlays.isPeekMoreMenuOpen == false)
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .escape)) == true)
        #expect(store.overlays.isPeekOpen == false)

        // Gallery Finder incomplete-last-row 2D walk (`Portfolio › Positions` Gallery: 7 underlying groups)
        store.setDisplayMode(.gallery, for: .portfolio)
        store.openPeek()
        store.setSelection(.position(id: "NVDA")) // index 0
        let cols = await store.settledPeekPanel().layout.galleryColumnCount
        if cols >= 2 && cols < 7 {
            // Move to last column of row 0, then press Down above an empty slot if last row is incomplete
            for _ in 0..<(cols - 1) {
                _ = store.walkPeekSelection(key: .right)
            }
            _ = store.walkPeekSelection(key: .down)
            if case .position(let landedId) = store.selection {
                #expect(!landedId.isEmpty)
            } else {
                Issue.record("Expected Gallery walk to land on a position tile")
            }
        }
        store.setDisplayMode(.list, for: .portfolio)

        // Replay `"This Moment"` Inspector Card (`FEATURE-SPEC.md` §3, `PLAN.md` T17)
        #expect(store.peekReplayMomentCardViewModel().isVisible == false)

        #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 670) == true) // Fri, Dec 4, 11:10 AM ET
        let activeMomentCard = store.peekReplayMomentCardViewModel()
        #expect(activeMomentCard.isVisible == true)
        #expect(activeMomentCard.titleText == "This Moment \u{00B7} Fri, Dec 4, 11:10 AM ET")
        #expect(activeMomentCard.isEmpty == false)
        #expect(activeMomentCard.rows.count <= 6)

        // During Replay, Kind 3 / Kind 1 `Book` tab truthfully reports the `"Live only"` replay placeholder (`QP.book`)
        store.setSelection(.symbol("AMZN"))
        store.selectPeekTab(.book)
        let replayBookVM = await store.settledPeekPanel()
        #expect(replayBookVM.bookTab?.isLiveOnlyReplayPlaceholder == true)
        #expect(replayBookVM.bookTab?.sourceCaption == "Live only")
        #expect(replayBookVM.head.quoteColumn?.sideRows.first?.label == "Replayed")

        // Quiet replay hour (`10:00 PM ET` evening before, `relativeMinuteET = -120`) renders empty-hour message
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: -120) == true)
        let quietMomentCard = store.peekReplayMomentCardViewModel()
        #expect(quietMomentCard.isVisible == true)
        #expect(quietMomentCard.isEmpty == true)
        #expect(quietMomentCard.emptyText == "Nothing happened in the hour before this moment.")

        _ = store.returnToLive()
        await store.shutdown()
    }
}
