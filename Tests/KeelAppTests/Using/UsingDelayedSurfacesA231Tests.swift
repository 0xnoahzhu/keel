// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

@Suite("Using the app (A231): delayed marks on every surface and tight order header", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingDelayedSurfacesA231Tests {
    private func drawnTexts(in view: NSView, rect: CGRect? = nil, dark: Bool = false) -> [DrawnText] {
        var recorded: Set<DrawnText> = []
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            view.layoutSubtreeIfNeeded()
            let target = rect ?? view.bounds
            DrawnTextRecorder.start()
            if let rep = view.bitmapImageRepForCachingDisplay(in: target) {
                view.cacheDisplay(in: target, to: rep)
            }
            recorded = DrawnTextRecorder.stop()
        }
        return recorded.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    private func say(_ events: [BrokerEvent], in user: AppUser) async {
        await user.broker.setHoldPrices(true)
        await user.store.market.settled()
        await user.store.flushBrokerEvents()
        await user.settle()
        await user.broker.say(events)
        await user.store.flushBrokerEvents()
        await user.waits(.milliseconds(250))
        await user.settle()
    }

    private func chartHead(of left: OrderLeftChartAndBookView) throws -> NSView {
        func find(in view: NSView) -> NSView? {
            String(describing: type(of: view)).contains("OrderChartHeaderReadoutView") ? view : view.subviews.lazy.compactMap(find).first
        }
        return try #require(find(in: left))
    }

    private func headLine(of left: OrderLeftChartAndBookView) throws -> [String] {
        try drawnTexts(in: chartHead(of: left))
            .filter { $0.frame.minY < 26 }
            .sorted { $0.frame.minX < $1.frame.minX }
            .map(\.text)
    }

    @Test("Order sheet header keeps Delayed and Frozen marks even when room is tight beside LIVE badge")
    func orderSheetHeaderKeepsDelayedAndFrozenWhenTight() async throws {
        try await AppUser.opensKeel(width: 960, height: 680, likeGateway: true) { user in
            user.marketMoves = false
            await user.broker.signIn(to: [CanonicalMarket.liveAccountId])
            await user.store.flushBrokerEvents()
            await user.store.settleAccount()
            await user.settle()

            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let delayedOption = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
            #expect(await user.store.openOrderTicket(for: delayedOption, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            await say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(
                    symbol: "NVDA", last: 184.50, bid: 184.48, ask: 184.52, previousClose: 181.20, feedKind: .delayed
                )),
                .quoteUpdated(contractId: delayedOption.id, quote: Quote(
                    symbol: "NVDA", last: 4.45, bid: 4.40, ask: 4.50, previousClose: 4.10,
                    greeks: OptionGreeks(impliedVolatility: 0.42, delta: 0.55),
                    feedKind: .delayedFrozen
                ))
            ], in: user)

            let sheet = user.controller.orderWindowSheetController.view
            // Force a tight width so subtitle/bid-ask/change would otherwise crowd out Delayed and Frozen marks.
            user.window.setContentSize(NSSize(width: 760, height: 680))
            await user.settle()

            let headerRect = CGRect(x: 0, y: 0, width: sheet.bounds.width, height: 56)
            let headTexts = drawnTexts(in: sheet, rect: headerRect)
            let labels = headTexts.map(\.text)
            #expect(labels.contains("Delayed"), "Header must keep Delayed mark when tight: \(labels)")
            #expect(labels.contains("Frozen"), "Header must keep Frozen mark when tight: \(labels)")
            #expect(labels.contains("LIVE"), "Header must keep LIVE account badge: \(labels)")
            // Delayed/Frozen marks must never clip or overlap the LIVE badge.
            let liveFrame = try #require(headTexts.first { $0.text == "LIVE" }?.frame)
            let delayedFrame = try #require(headTexts.first { $0.text == "Delayed" }?.frame)
            let frozenFrame = try #require(headTexts.first { $0.text == "Frozen" }?.frame)
            #expect(delayedFrame.maxX < liveFrame.minX, "Delayed mark (\(delayedFrame)) must stay clear of LIVE badge (\(liveFrame))")
            #expect(frozenFrame.maxX < liveFrame.minX, "Frozen mark (\(frozenFrame)) must stay clear of LIVE badge (\(liveFrame))")
        }
    }

    @Test("Order window chart header shows Delayed for delayed stock and for option on delayed stock")
    func orderWindowChartHeaderShowsDelayedForStockAndOption() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
            let delayedStock = Quote(symbol: "NVDA", last: 184.50, bid: 184.48, ask: 184.52, previousClose: 181.20, feedKind: .delayed)
            let delayedOpt = Quote(symbol: "NVDA", last: 4.45, bid: 4.40, ask: 4.50, previousClose: 4.10, feedKind: .delayed)

            // 1. Stock ticket chart header
            #expect(await user.store.openOrderTicket(for: nvda, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let stockLeft = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            #expect(await user.waits { !stockLeft.chartCanvasView.model.bars.isEmpty })
            await say([.quoteUpdated(contractId: nvda.id, quote: delayedStock)], in: user)
            let stockHead = try headLine(of: stockLeft)
            #expect(stockHead.contains("Delayed"), "Stock order chart header must show Delayed: \(stockHead)")
            await user.store.closeOrderWindow()
            await user.settle()

            // 2. Option ticket chart header and option quote section (order book is hidden here!)
            #expect(await user.store.openOrderTicket(for: nvdaCall, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let optLeft = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            #expect(await user.waits { !optLeft.chartCanvasView.model.bars.isEmpty })
            await say([
                .quoteUpdated(contractId: nvda.id, quote: delayedStock),
                .quoteUpdated(contractId: nvdaCall.id, quote: delayedOpt)
            ], in: user)
            let optHead = try headLine(of: optLeft)
            #expect(optHead.contains("Delayed"), "Option order chart header must show Delayed: \(optHead)")
            let allOptLeftTexts = drawnTexts(in: optLeft).map(\.text)
            #expect(allOptLeftTexts.filter { $0 == "Delayed" }.count >= 2, "Both chart header and option quote section show Delayed: \(allOptLeftTexts)")
        }
    }

    @Test("Trade gallery tiles draw Delayed on delayed symbols")
    func tradeGalleryShowsDelayed() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // Add delayed symbol F to the active watchlist and switch to Trade Gallery.
            let ford = try await user.broker.contractMetadata(for: .stock("F")).contract
            user.store.rememberContract(ford)
            _ = await user.store.commitWatchlistAddSymbol("F")
            await user.store.market.settled()
            await user.store.flushBrokerEvents()
            await user.store.navigate(to: .trade)
            user.store.setDisplayMode(.gallery, for: .trade)
            await user.settle()

            let gallery = try #require(user.sight.views(of: TradeGalleryView.self).first as? TradeGalleryView)
            #expect(await user.waits { gallery.viewModel.tiles.contains { $0.symbol == "F" && $0.isDelayed } })
            await user.settle()
            let labels = drawnTexts(in: gallery).map(\.text)
            #expect(labels.contains("Delayed"), "Trade gallery must draw Delayed mark for delayed symbol F: \(labels)")
        }
    }

    @Test("Portfolio gallery, Orders tab rows, and Edit-mode lone working orders draw Delayed")
    func portfolioSurfacesShowDelayed() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let ford = try await user.broker.contractMetadata(for: .stock("F")).contract
            let pfe = try await user.broker.contractMetadata(for: .stock("PFE")).contract
            user.store.rememberContract(ford)
            user.store.rememberContract(pfe)
            _ = await user.store.commitWatchlistAddSymbol("F")
            _ = await user.store.commitWatchlistAddSymbol("PFE")
            await user.store.market.settled()
            await user.store.flushBrokerEvents()
            // Place a working limit order on F (lone working order: no F position held) and buy PFE so a delayed position exists too.
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: ford, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 9.50))
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: pfe, side: .buy, orderType: "MKT", quantity: 50))
            for _ in 0..<3 { await user.marketMovesOnce() }
            await user.store.flushBrokerEvents()
            await user.settle()

            // 1. Orders tab row draws Delayed
            await user.store.navigate(to: .portfolio)
            user.store.setDisplayMode(.list, for: .portfolio)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let table = try #require(user.sight.views(of: PortfolioTableView.self).first as? PortfolioTableView)
            #expect(await user.waits { table.portfolioViewModel.ordersTab.workingRows.contains { $0.underlyingSymbol == "F" } })
            await user.settle()
            let ordersLabels = drawnTexts(in: table).map(\.text)
            #expect(ordersLabels.contains("Delayed"), "Orders tab row for F must draw Delayed: \(ordersLabels)")

            // 2. Portfolio Gallery (Orders tab) draws Delayed
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            let gallery = try #require(user.sight.views(of: PortfolioGalleryView.self).first as? PortfolioGalleryView)
            #expect(await user.waits { gallery.portfolioViewModel.gallery.tiles.contains { $0.underlyingSymbol == "F" } })
            await user.settle()
            let orderGalleryLabels = drawnTexts(in: gallery).map(\.text)
            #expect(orderGalleryLabels.contains("Delayed"), "Portfolio Orders gallery tile for F must draw Delayed: \(orderGalleryLabels)")

            // 3. Portfolio Gallery (Positions tab) draws Delayed for held PFE
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            #expect(await user.waits { gallery.portfolioViewModel.gallery.tiles.contains { $0.underlyingSymbol == "PFE" } })
            await user.settle()
            let posGalleryLabels = drawnTexts(in: gallery).map(\.text)
            #expect(posGalleryLabels.contains("Delayed"), "Portfolio Positions gallery tile for PFE must draw Delayed: \(posGalleryLabels)")

            // 4. Edit-mode lone working order row on Positions list draws Delayed
            user.store.setDisplayMode(.list, for: .portfolio)
            user.store.setPortfolioInlineEditMode(true)
            await user.settle()
            #expect(await user.waits { table.portfolioViewModel.positionsTab.rows.contains { $0.kind == .loneWorkingOrder && $0.underlyingSymbol == "F" } })
            await user.settle()
            let loneRowIdx = try #require(table.portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .loneWorkingOrder && $0.underlyingSymbol == "F" })
            let loneRect = table.positionsTableView.rect(ofRow: loneRowIdx)
            table.positionsTableView.scrollToVisible(loneRect)
            await user.settle()
            var loneLabels: [String] = []
            for item in drawnTexts(in: table.positionsTableView) where item.frame.midY >= loneRect.minY && item.frame.midY <= loneRect.maxY {
                loneLabels.append(item.text)
            }
            #expect(loneLabels.contains("Delayed"), "Edit-mode lone working order row for F must draw Delayed: \(loneLabels)")
        }
    }

    @Test("Market strip view outside regular hours draws Delayed when ETF proxy is delayed")
    func marketStripOutsideRTHDrawsDelayed() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            user.marketMoves = false
            await user.broker.setHoldPrices(true)
            let night = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 22, minute: 30)
            user.clock.setNow(night)
            let spy = try #require(user.store.equityOrIndexContract(forSymbol: "SPY"))
            await user.broker.say([
                .quoteUpdated(contractId: spy.id, quote: Quote(
                    symbol: "SPY", last: 605.0, previousClose: 602.0, feedKind: .delayed
                ))
            ])
            await user.store.flushBrokerEvents()
            await user.settle()

            let strip = try #require(user.sight.views(of: MarketStripView.self).first as? MarketStripView)
            let texts = drawnTexts(in: strip).map(\.text)
            #expect(texts.contains("SPY") && texts.contains("Delayed"), "Night MarketStrip with delayed SPY proxy must draw Delayed: \(texts)")
        }
    }
}
