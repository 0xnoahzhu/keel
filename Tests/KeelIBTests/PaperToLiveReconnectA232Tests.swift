import Foundation
import KeelDomain
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// A232: switching between a paper login and a live login (and back) on the same port with auto-reconnect.
@Suite("A232: paper to live reconnect", .timeLimit(.minutes(2)))
struct PaperToLiveReconnectA232Tests {
    private static let paper = AccountNumber(written: "DU1234567")
    private static let live = AccountNumber(written: "U1234567")
    private static let secondPaper = AccountNumber(written: "DU0000009")

    private static let apple = BrokerRig.apple
    private static let msft = try! Contract.stock("MSFT")
    private static let coke = try! Contract.stock("KO")
    private static let spy = try! Contract.etf("SPY")
    private static let spx = Contract.builtInIndices.first { $0.symbol == "SPX" }!

    private static func scenario(
        account: AccountNumber,
        netLiquidation: Double,
        delayedSymbols: Set<String> = [],
        unsubscribedSymbols: Set<String> = [],
        refusesFundValueTicks: Bool = false,
        newsProviders: [(code: String, name: String)] = [("BRFG", "Briefing.com General Market Columns")],
        positionSymbol: String? = nil
    ) -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.accountId = account.text
        scenario.account.money["NetLiquidation"] = netLiquidation
        scenario.account.money["BuyingPower"] = netLiquidation * 2
        scenario.account.money["ExcessLiquidity"] = netLiquidation * 0.5
        scenario.refusesFundValueTicks = refusesFundValueTicks
        scenario.newsProviders = newsProviders
        for (conId, var inst) in scenario.instruments {
            if unsubscribedSymbols.contains(inst.symbol) {
                inst.access = .none
            } else if delayedSymbols.contains(inst.symbol) {
                inst.access = .delayed
            } else if inst.kind == .stock || inst.kind == .index {
                inst.access = .live
            }
            scenario.instruments[conId] = inst
        }
        if let positionSymbol, let conId = scenario.instrument(positionSymbol)?.id {
            scenario.positions = [WirePosition(conId: conId, quantity: 40, averageCost: 200)]
            scenario.workingOrders = []
            scenario.finishedOrders = []
            scenario.fills = []
        }
        return scenario
    }

    private static func isConnected(to number: AccountNumber) -> @Sendable (BrokerEvent) -> Bool? {
        { if case .connectionChanged(let state) = $0, state.accountId == number { true } else { nil } }
    }

    // MARK: - 1. Paper -> disconnect -> Live

    @Test("Paper -> disconnect -> Live: nothing replayed before managedAccounts, no leaked delayed wish, summary and quotes arrive at once, login state cleared")
    func paperToLiveReconnect() async throws {
        let paperDay = Self.scenario(
            account: Self.paper,
            netLiquidation: 250_000,
            delayedSymbols: ["MSFT", "SPX"],
            unsubscribedSymbols: ["KO"],
            refusesFundValueTicks: true,
            newsProviders: [("BRFG", "Briefing.com General Market Columns")],
            positionSymbol: "NVDA"
        )
        let liveDay = Self.scenario(
            account: Self.live,
            netLiquidation: 500_000,
            delayedSymbols: [],
            unsubscribedSymbols: [],
            refusesFundValueTicks: false,
            newsProviders: [("FLY", "The Fly")],
            positionSymbol: "TSLA"
        )

        let rig = try await BrokerRig.connected(
            paperDay,
            configure: { $0.delayedPriceSeconds = 600 },
            configureClient: { $0.admitsLiveAccounts = true }
        )

        // Populate all paper login-scoped state: delayedSymbols, desiredMarketDataType(.delayed),
        // refusedTwice, hasRefusedFigures, lateCandles, providers, and open quote lines.
        await rig.broker.subscribeQuotes([Self.apple, Self.msft, Self.coke, Self.spy, Self.spx])
        try await rig.until("paper quotes & delayed/refused state populated") {
            let info = await rig.broker.gatewayInfo()
            let refused = await rig.broker.refusedTwice
            return info.delayedSymbols.contains("MSFT")
                && info.delayedSymbols.contains("SPX")
                && !refused.isEmpty
        }

        await rig.broker.followFigures(of: [Self.spy])
        try await rig.until("paper gateway refused fund ticks") { await rig.broker.hasRefusedFigures }

        let spxBars = try await rig.broker.barAnswer(
            contract: Self.spx, interval: .minute5, query: .latest(count: 10), extendedHours: false, keepUpToDate: false
        )
        #expect(spxBars.isDelayed)
        #expect(await !rig.broker.lateCandles.isEmpty)

        let paperProviders = await rig.broker.newsProviders()
        #expect(paperProviders.map(\.code) == ["BRFG"])

        // Hold connections closed briefly after disconnect so we can inspect disconnected state before Live accepts.
        await rig.gateway.failConnections(with: .connectionRefused("switching login"))
        await rig.gateway.setWelcome(.accountsOnRequest)
        let beforeSwitchRequests = await rig.gateway.requests.count
        let disconnectStart = await rig.log.count

        await rig.gateway.signIn(to: liveDay)
        try await rig.until("broker notices disconnect") { await rig.broker.connectionState().isReconnecting }

        // On disconnect, login-scoped state is already cleared.
        #expect(await rig.broker.delayedSymbols.isEmpty)
        #expect(await rig.broker.gatewayInfo().delayedSymbols.isEmpty)
        #expect(await rig.broker.lateCandles.isEmpty)
        #expect(await rig.broker.refusedTwice.isEmpty)
        #expect(await rig.broker.hasRefusedFigures == false)
        #expect(await rig.broker.providers == nil)

        // Allow Live login to accept the auto-reconnect.
        await rig.gateway.failConnections(with: nil)
        _ = try await rig.log.first(from: disconnectStart, Self.isConnected(to: Self.live))

        // Wait for Live quotes to arrive from the re-opened lines without needing a synthetic trade!
        try await rig.until("live initial quotes arrive on all open lines") {
            let events = await rig.log.since(disconnectStart)
            let connectedIndex = events.firstIndex { Self.isConnected(to: Self.live)($0) == true } ?? events.endIndex
            let afterConnect = events[connectedIndex...]
            let gotApple = afterConnect.contains {
                if case .quoteUpdated(Self.apple.id, let q) = $0 { q.hasPrice && !q.feedKind.isDelayed } else { false }
            }
            let gotMSFT = afterConnect.contains {
                if case .quoteUpdated(Self.msft.id, let q) = $0 { q.hasPrice && !q.feedKind.isDelayed } else { false }
            }
            let gotCoke = afterConnect.contains {
                if case .quoteUpdated(Self.coke.id, let q) = $0 { q.hasPrice && !q.feedKind.isDelayed } else { false }
            }
            return gotApple && gotMSFT && gotCoke
        }

        // Check request order on the Live session.
        let liveRequests = Array((await rig.gateway.requests).dropFirst(beforeSwitchRequests))
        let liveSessionId = try #require(liveRequests.last(where: { $0.message.name == "StartApiRequest" })?.session)
        let sessionRequests = liveRequests.filter { $0.session == liveSessionId }
        let names = sessionRequests.map(\.message.name)

        // Because Welcome == .accountsOnRequest, ManagedAccounts arrives ONLY after ManagedAccountsRequest.
        // Nothing except StartApiRequest and ManagedAccountsRequest may precede ManagedAccounts!
        let managedIndex = try #require(names.firstIndex(of: "ManagedAccountsRequest"))
        #expect(Array(names.prefix(managedIndex + 1)) == ["StartApiRequest", "ManagedAccountsRequest"], "Unexpected requests before managedAccounts: \(names.prefix(managedIndex + 1))")

        let afterManaged = Array(sessionRequests.dropFirst(managedIndex + 1))
        let afterNames = afterManaged.map(\.message.name)

        // Live must NEVER receive Paper's account code, bogus cancels for Paper, or Paper's delayed MarketDataType(3).
        for req in afterManaged {
            if req.message.name == "AccountDataRequest" {
                #expect(req.message.flag("subscribe") == true, "Must not send unsubscribe for former account on new socket")
                #expect(req.message.text("acctCode") == Self.live.text, "Wrong account in AccountDataRequest: \(req.message.text("acctCode"))")
            }
            if req.message.name == "PnLRequest" || req.message.name == "PnLSingleRequest" {
                #expect(req.message.text("account") == Self.live.text, "Wrong account in \(req.message.name): \(req.message.text("account"))")
            }
            #expect(req.message.name != "CancelAccountSummary", "Must not send cancel on fresh socket")
            #expect(req.message.name != "CancelPnL", "Must not send cancel on fresh socket")
            #expect(req.message.name != "CancelPnLSingle", "Must not send cancel on fresh socket")
            #expect(req.message.name != "CancelPositions", "Must not send cancel on fresh socket")
            if req.message.name == "MarketDataTypeRequest" {
                #expect(req.message.integer("marketDataType") != 3, "Live login inherited Paper's delayed MarketDataType(3)")
            }
        }

        // Account data, summary, PnL, positions, and market data were all asked anew for Live.
        #expect(afterNames.contains("PositionsRequest"))
        #expect(afterNames.contains("AccountDataRequest"))
        #expect(afterNames.contains("AccountSummaryRequest"))
        #expect(afterNames.contains("PnLRequest"))
        #expect(afterNames.contains("MarketDataRequest"))

        // Summary & account figures for Live are present at once; badge/mode is LIVE.
        let state = await rig.broker.connectionState()
        #expect(state.accountId == Self.live && state.mode == .live)
        let figures = try #require(await rig.broker.accountFigures(of: Self.live))
        #expect(figures.netLiquidation == 500_000)
        #expect(figures.buyingPower == 1_000_000)
        #expect(figures.excessLiquidity == 250_000)
        #expect(await rig.broker.accountFigures(of: Self.paper) == nil)
        #expect(await rig.broker.positions(of: Self.live).map(\.contract.symbol) == ["TSLA"])

        // Login-scoped state is clean and reflects Live, not Paper.
        let liveInfo = await rig.broker.gatewayInfo()
        #expect(liveInfo.accountId == Self.live && liveInfo.accountMode == .live)
        #expect(liveInfo.delayedSymbols.isEmpty)
        #expect(await rig.broker.lateCandles.isEmpty)
        #expect(await rig.broker.refusedTwice.isEmpty)
        #expect(await rig.broker.hasRefusedFigures == false)
        let liveProviders = await rig.broker.newsProviders()
        #expect(liveProviders.map(\.code) == ["FLY"])

        // Further live ticks keep flowing on re-opened lines.
        let tick: Quote = try await rig.after { await rig.gateway.trade("AAPL", price: 229.50) } until: {
            if case .quoteUpdated(Self.apple.id, let q) = $0, q.last == 229.50 { q } else { nil }
        }
        #expect(!tick.feedKind.isDelayed)

        await rig.end()
    }

    // MARK: - 2. AccountSummary present at once (even when only AccountSummary supplies fields)

    @Test("AccountSummary is unsubscribed on leave and resubscribed on Paper -> Live reconnect and on showAccount")
    func accountSummaryPresentAtOnce() async throws {
        // Part A: Paper -> Live reconnect where AccountDataRequest is silenced so ONLY AccountSummary delivers Live's figures.
        let paperDay = Self.scenario(account: Self.paper, netLiquidation: 250_000, positionSymbol: "NVDA")
        let liveDay = Self.scenario(account: Self.live, netLiquidation: 620_000, positionSymbol: "TSLA")
        let rig = try await BrokerRig.connected(
            paperDay,
            configure: { $0.loadSeconds = 1.5 },
            configureClient: { $0.admitsLiveAccounts = true }
        )
        #expect(await rig.broker.accountFigures(of: Self.paper)?.netLiquidation == 250_000)

        let beforeSummary = await rig.gateway.requests(named: "AccountSummaryRequest").count
        let beforeSwitch = await rig.gateway.requests.count
        let start = await rig.log.count
        await rig.gateway.interruptNext("AccountDataRequest", .silence)
        await rig.gateway.signIn(to: liveDay)
        _ = try await rig.log.first(from: start, Self.isConnected(to: Self.live))

        let liveReqs = Array((await rig.gateway.requests).dropFirst(beforeSwitch))
        let liveSession = try #require(liveReqs.last(where: { $0.message.name == "StartApiRequest" })?.session)
        let liveAcctDataCount = liveReqs.count { $0.session == liveSession && $0.message.name == "AccountDataRequest" }
        #expect(liveAcctDataCount == 1, "Only one AccountDataRequest should be sent on Live (which was silenced so only AccountSummary answered)")
        #expect(await rig.gateway.requests(named: "AccountSummaryRequest").count > beforeSummary)
        let liveFigures = try #require(await rig.broker.accountFigures(of: Self.live))
        #expect(liveFigures.netLiquidation == 620_000)
        #expect(liveFigures.buyingPower == 1_240_000)
        #expect(liveFigures.excessLiquidity == 310_000)
        await rig.end()

        // Part B: Multi-account showAccount(_:) on the same connection unsubscribes and resubscribes AccountSummary.
        var multiDay = Self.scenario(account: Self.paper, netLiquidation: 250_000)
        multiDay.cashAccounts = [(Self.secondPaper.text, 45_000)]
        let rig2 = try await BrokerRig.connected(multiDay, configure: { $0.loadSeconds = 1.5 })
        // What IBKR said to the login stays for another account of the same login.
        #expect(await rig2.broker.newsProviders().map(\.code) == ["BRFG"])
        let cancelsBefore = await rig2.gateway.requests(named: "CancelAccountSummary").count
        let summaryBefore = await rig2.gateway.requests(named: "AccountSummaryRequest").count

        await rig2.gateway.interruptNext("AccountDataRequest", .silence)
        try await rig2.broker.showAccount(Self.secondPaper)

        #expect(await rig2.gateway.requests(named: "CancelAccountSummary").count == cancelsBefore + 1)
        #expect(await rig2.gateway.requests(named: "AccountSummaryRequest").count == summaryBefore + 1)
        let secondFigures = try #require(await rig2.broker.accountFigures(of: Self.secondPaper))
        #expect(secondFigures.netLiquidation == 45_000)
        #expect(secondFigures.buyingPower == 180_000)
        #expect(await rig2.broker.providers?.map(\.code) == ["BRFG"], "Another account of the same login is not another login")
        await rig2.end()
    }

    // MARK: - 3. Live -> disconnect -> Paper

    @Test("Live -> disconnect -> Paper: reverse switch sends nothing before managedAccounts, drops live delayed wish, clears state, restores quotes")
    func liveToPaperReconnect() async throws {
        let liveDay = Self.scenario(
            account: Self.live,
            netLiquidation: 500_000,
            delayedSymbols: ["SPX"],
            unsubscribedSymbols: ["KO"],
            refusesFundValueTicks: true,
            newsProviders: [("FLY", "The Fly")],
            positionSymbol: "TSLA"
        )
        let paperDay = Self.scenario(
            account: Self.paper,
            netLiquidation: 250_000,
            delayedSymbols: [],
            unsubscribedSymbols: [],
            refusesFundValueTicks: false,
            newsProviders: [("BRFG", "Briefing.com General Market Columns")],
            positionSymbol: "NVDA"
        )

        let rig = try await BrokerRig.connected(
            liveDay,
            configure: { $0.delayedPriceSeconds = 600 },
            configureClient: { $0.admitsLiveAccounts = true }
        )

        await rig.broker.subscribeQuotes([Self.apple, Self.spx, Self.coke, Self.spy])
        try await rig.until("live login state populated") {
            let info = await rig.broker.gatewayInfo()
            let refused = await rig.broker.refusedTwice
            return info.accountMode == .live && info.delayedSymbols.contains("SPX") && !refused.isEmpty
        }
        await rig.broker.followFigures(of: [Self.spy])
        try await rig.until("live gateway refused fund ticks") { await rig.broker.hasRefusedFigures }
        _ = try await rig.broker.barAnswer(
            contract: Self.spx, interval: .minute5, query: .latest(count: 10), extendedHours: false, keepUpToDate: false
        )
        #expect(await !rig.broker.lateCandles.isEmpty)
        #expect(await rig.broker.newsProviders().map(\.code) == ["FLY"])

        await rig.gateway.setWelcome(.accountsOnRequest)
        let beforeSwitchRequests = await rig.gateway.requests.count
        let start = await rig.log.count

        await rig.gateway.signIn(to: paperDay)
        _ = try await rig.log.first(from: start, Self.isConnected(to: Self.paper))

        try await rig.until("paper initial live quotes arrive") {
            let events = await rig.log.since(start)
            let connectedIndex = events.firstIndex { Self.isConnected(to: Self.paper)($0) == true } ?? events.endIndex
            let afterConnect = events[connectedIndex...]
            let gotApple = afterConnect.contains {
                if case .quoteUpdated(Self.apple.id, let q) = $0 { q.hasPrice && !q.feedKind.isDelayed } else { false }
            }
            let gotSPX = afterConnect.contains {
                if case .quoteUpdated(Self.spx.id, let q) = $0 { q.hasPrice && !q.feedKind.isDelayed } else { false }
            }
            return gotApple && gotSPX
        }

        let paperRequests = Array((await rig.gateway.requests).dropFirst(beforeSwitchRequests))
        let paperSessionId = try #require(paperRequests.last(where: { $0.message.name == "StartApiRequest" })?.session)
        let sessionRequests = paperRequests.filter { $0.session == paperSessionId }
        let names = sessionRequests.map(\.message.name)
        let managedIndex = try #require(names.firstIndex(of: "ManagedAccountsRequest"))
        #expect(Array(names.prefix(managedIndex + 1)) == ["StartApiRequest", "ManagedAccountsRequest"])

        let afterManaged = Array(sessionRequests.dropFirst(managedIndex + 1))
        for req in afterManaged {
            if req.message.name == "AccountDataRequest" {
                #expect(req.message.flag("subscribe") == true)
                #expect(req.message.text("acctCode") == Self.paper.text)
            }
            if req.message.name == "PnLRequest" || req.message.name == "PnLSingleRequest" {
                #expect(req.message.text("account") == Self.paper.text)
            }
            if req.message.name == "MarketDataTypeRequest" {
                #expect(req.message.integer("marketDataType") != 3, "Paper login inherited Live's delayed MarketDataType(3)")
            }
        }

        #expect(await rig.broker.connectionState().mode == .paper)
        #expect(await rig.broker.gatewayInfo().accountMode == .paper)
        #expect(await rig.broker.accountFigures(of: Self.paper)?.netLiquidation == 250_000)
        #expect(await rig.broker.accountFigures(of: Self.live) == nil)
        #expect(await rig.broker.delayedSymbols.isEmpty)
        #expect(await rig.broker.lateCandles.isEmpty)
        #expect(await rig.broker.refusedTwice.isEmpty)
        #expect(await rig.broker.hasRefusedFigures == false)
        #expect(await rig.broker.newsProviders().map(\.code) == ["BRFG"])

        await rig.end()
    }

    // MARK: - 4. Direct IBClient.reconnect() drops replay when login changes

    @Test("IBClient.reconnect() does not replay previous login subscriptions when managedAccounts names another login")
    func clientReconnectSkipsReplayOnDifferentLogin() async throws {
        let paperDay = Self.scenario(account: Self.paper, netLiquidation: 250_000)
        let liveDay = Self.scenario(account: Self.live, netLiquidation: 500_000)
        var config = MockGatewayRig.wideOpen()
        config.admitsLiveAccounts = true
        let rig = await MockGatewayRig(paperDay, configuration: config)

        try await rig.client.connect()
        try await rig.client.setMarketDataType(.delayed)
        try await rig.client.subscribePositions()
        try await rig.client.subscribeAccountUpdates(account: Self.paper.text)
        _ = try await rig.client.subscribeAccountSummary(tags: IBAccountAggregator.summaryTags)
        _ = try await rig.client.subscribePnL(account: Self.paper.text)
        let appleTarget = IBSubscriptionTarget(wireContract: IBContractMapper.wire(Self.apple), contractId: Self.apple.id)
        _ = try await rig.heard {
            _ = try await rig.client.subscribeMarketData(target: appleTarget)
        }

        let beforeCount = await rig.gateway.requests.count
        await rig.gateway.signIn(to: liveDay)
        let reconnected = try await rig.client.reconnect()
        #expect(reconnected.managedAccounts == [Self.live.text])

        let afterRequests = Array((await rig.gateway.requests).dropFirst(beforeCount))
        let liveSession = try #require(afterRequests.last(where: { $0.message.name == "StartApiRequest" })?.session)
        let names = afterRequests.filter { $0.session == liveSession }.map(\.message.name)
        #expect(names == ["StartApiRequest"], "Old login subscriptions were replayed onto new login: \(names)")

        await rig.end()
    }
}
