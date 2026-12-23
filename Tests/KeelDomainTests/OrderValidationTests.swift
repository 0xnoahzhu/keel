import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport

@Suite("KeelDomain T03 — Order Types, Validation, Ticket Math, Typed Orders, and Review Sentences")
struct OrderValidationTests {

    // MARK: - Canonical Test Fixtures (`DATA-KIT` v1.1, `DU0000000`)

    private static func makeAccount(mode: AccountMode = .paper) throws -> AccountFigures {
        try AccountFigures(
            accountId: mode == .paper ? "DU0000000" : "U0000000",
            mode: mode,
            netLiquidation: 248_840.30,
            dayPnL: 5_640.20,
            unrealizedPnL: 27_074.20,
            realizedPnL: 412.60,
            excessLiquidity: 122_059.00,
            buyingPower: 382_250.00,
            initialMargin: 153_278.00,
            maintenanceMargin: 126_782.00,
            cash: -237_295.70,
            stockMarketValue: 487_926.20,
            optionMarketValue: -1_790.00,
            equityWithLoan: 248_840.50,
            availableFunds: 95_562.50,
            leverage: 1.97,
            accruedDividends: 42.18,
            accruedInterest: -42.38,
            sma: 96_410.00,
            cushion: 0.49,
            dayTradesRemaining: 3
        )
    }

    private static func makeUniverse() throws -> [Contract] {
        [
            try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ"),
            try Contract.stock("AAPL", conId: 265_598, name: "Apple Inc.", primaryExchange: "NASDAQ"),
            try Contract.stock("AMD", conId: 4_391, name: "Advanced Micro Devices", primaryExchange: "NASDAQ"),
            try Contract.stock("MSFT", conId: 272_093, name: "Microsoft Corp", primaryExchange: "NASDAQ"),
            try Contract.stock("AMZN", conId: 36_919_37, name: "Amazon.com Inc.", primaryExchange: "NASDAQ"),
            try Contract.stock("META", conId: 107_113_386, name: "Meta Platforms Inc.", primaryExchange: "NASDAQ"),
            try Contract.stock("TSLA", conId: 76_792_991, name: "Tesla Inc.", primaryExchange: "NASDAQ"),
            try Contract.stock("INTC", conId: 270_639, name: "Intel Corp", primaryExchange: "NASDAQ"),
            try Contract.stock("MU", conId: 296_153, name: "Micron Technology", primaryExchange: "NASDAQ"),
            try Contract.stock("BRK.B", conId: 720_636_91, name: "Berkshire Hathaway B", primaryExchange: "NYSE"),
            try Contract.etf("SPY", conId: 756_733, name: "SPDR S&P 500 ETF Trust", primaryExchange: "ARCA"),
            try Contract.etf("QQQ", conId: 320_227_571, name: "Invesco QQQ Trust", primaryExchange: "NASDAQ"),
            try Contract.etf("IWM", conId: 9_579_970, name: "iShares Russell 2000 ETF", primaryExchange: "ARCA"),
            try Contract.index("SPX", conId: 416_904, name: "S&P 500 Index", exchange: "CBOE", proxyETFSymbol: "SPY"),
            try Contract.index("VIX", conId: 13_455_763, name: "CBOE Volatility Index", exchange: "CBOE")
        ]
    }

    private static func makeQuotes() -> [String: Quote] {
        [
            "NVDA": Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36, previousClose: 178.39),
            "AAPL": Quote(symbol: "AAPL", last: 221.26, bid: 221.25, ask: 221.27, previousClose: 226.10),
            "AMD": Quote(symbol: "AMD", last: 141.12, bid: 141.10, ask: 141.14, previousClose: 136.80),
            "MSFT": Quote(symbol: "MSFT", last: 451.55, bid: 451.50, ask: 451.60, previousClose: 447.92),
            "AMZN": Quote(symbol: "AMZN", last: 217.61, bid: 217.60, ask: 217.62, previousClose: 213.20),
            "META": Quote(symbol: "META", last: 602.78, bid: 602.70, ask: 602.86, previousClose: 607.89),
            "TSLA": Quote(symbol: "TSLA", last: 346.77, bid: 346.70, ask: 346.84, previousClose: 347.99),
            "INTC": Quote(symbol: "INTC", last: 24.18, bid: 24.17, ask: 24.19, previousClose: 23.80),
            "MU": Quote(symbol: "MU", last: 118.40, bid: 118.38, ask: 118.42, previousClose: 116.50),
            "BRK B": Quote(symbol: "BRK B", last: 452.10, bid: 452.00, ask: 452.20, previousClose: 450.00),
            "SPY": Quote(symbol: "SPY", last: 613.30, bid: 613.29, ask: 613.31, previousClose: 606.51),
            "QQQ": Quote(symbol: "QQQ", last: 535.33, bid: 535.31, ask: 535.35, previousClose: 527.63),
            "IWM": Quote(symbol: "IWM", last: 236.20, bid: 236.18, ask: 236.22, previousClose: 234.14),
            "SPX": Quote(symbol: "SPX", last: 6_151.40, previousClose: 6_083.27),
            "VIX": Quote(symbol: "VIX", last: 15.82, previousClose: 15.34)
        ]
    }

    // MARK: - 1. 18 Stock Types, 10 Option Types, 8 Verbatim Dimmed Reasons, and OPG Derivation

    @Test("All 18 stock/ETF menu entries, 6 section groups, 10 option entries, 8 verbatim option dimmed reasons, and MKT+OPG/LMT+OPG derivation hold")
    func menuCatalogueAndOpgDerivation() throws {
        // Verify public signature references exist with exact types from PLAN.md
        let _: (OrderDraft, OrderValidationContext) -> OrderCheckResult = OrderValidator.check(_:context:)
        let _: (OrderDraft, Quote?, AccountFigures, PriceIncrementRule?) -> TicketMetrics = TicketCalculator.evaluate(_:quote:account:rule:)
        let _: (Order, OrderDescriptionContext) -> String = OrderDescriber.sentence(_:context:)
        let _: (Order, Quote?, Position?) -> [ReviewWarning] = OrderDescriber.warnings(_:quoteAtReview:position:)
        let _: (String, [Contract], [String: Quote], AccountFigures) -> ParsedCommand = OrderCommandParser.parse(_:universe:quotes:account:)

        #expect(OrderMenu.groups.map(\.label) == [
            "Basic", "Stops", "Trailing", "If Touched", "Open and Close", "Pegged"
        ])

        let expectedIds = [
            "LMT", "MKT", "MTL", "MIDPRICE",
            "STP", "STP LMT",
            "TRAIL", "TRAIL LIMIT", "TRAIL MIT",
            "MIT", "LIT",
            "MKT+OPG", "LMT+OPG", "MOC", "LOC",
            "REL", "SNAP MID", "SNAP MKT"
        ]
        #expect(OrderMenu.entries.map(\.id.rawValue) == expectedIds)
        #expect(OrderMenu.entries.count == 18)

        let expectedOptionIds = [
            "LMT", "MKT", "MTL", "STP", "STP LMT",
            "TRAIL", "TRAIL LIMIT", "MIT", "LIT", "REL"
        ]
        #expect(OrderMenu.optionSupportedEntries.map(\.id.rawValue) == expectedOptionIds)
        #expect(OrderMenu.optionSupportedEntries.count == 10)
        #expect(OrderMenu.optionDimmedEntries.count == 8)

        let expectedOptionReasons: [OrderMenuEntryId: String] = [
            .midPrice: "MidPrice is for stocks and ETFs only.",
            .trailingMarketIfTouched: "Not for options yet: IB has accepted it for stocks only. It waits for a test on an option.",
            .marketOnOpen: "Options cannot use Market on Open: IB refuses opening-auction orders for options routed SMART.",
            .limitOnOpen: "Options cannot use Limit on Open: IB refuses opening-auction orders for options routed SMART.",
            .marketOnClose: "Options cannot use Market on Close.",
            .limitOnClose: "Options cannot use Limit on Close.",
            .snapToMidpoint: "Not for options yet: IB has accepted it for stocks only. It waits for a test on an option.",
            .snapToMarket: "Not for options yet: IB has accepted it for stocks only. It waits for a test on an option."
        ]
        for entry in OrderMenu.entries {
            #expect(entry.optionDimmedReason == expectedOptionReasons[entry.id])
        }

        // Paper-accepted types
        let paperTypes = OrderMenu.entries.filter { $0.evidence == .paper }.map(\.id)
        #expect(paperTypes == [.trailingMarketIfTouched, .snapToMidpoint, .snapToMarket])
        for id in paperTypes {
            #expect(id.entry.paperNote == "Not in IB's API documentation. IB accepted it on a paper account; the IB preview checks it before anything is sent.")
        }

        // MKT+OPG / LMT+OPG derivation
        #expect(OrderMenuEntryId.derive(orderType: "MKT", tif: .opg) == .marketOnOpen)
        #expect(OrderMenuEntryId.derive(orderType: "LMT", tif: .opg) == .limitOnOpen)
        #expect(OrderMenuEntryId.derive(orderType: "LMT", tif: .gtc) == .limit)
        #expect(OrderMenuEntryId.derive(orderType: "TRAIL MIT", tif: .day) == .trailingMarketIfTouched)
        #expect(OrderMenuEntryId.derive(orderType: "MKT+OPG", tif: .day) == nil)
        #expect(OrderMenuEntryId.derive(orderType: "XYZ", tif: .day) == nil)

        let nvda = try Contract.stock("NVDA")
        let mooOrder = try Order(orderId: 10, contract: nvda, side: .buy, orderType: "MKT", totalQuantity: 100, tif: .opg)
        let looOrder = try Order(orderId: 11, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: 183.0, tif: .opg)
        #expect(mooOrder.menuEntryId == .marketOnOpen)
        #expect(looOrder.menuEntryId == .limitOnOpen)

        // Mac menu type-select skipping dimmed entries
        #expect(OrderMenu.typeSelect(prefix: "st") == .stop)
        #expect(OrderMenu.typeSelect(prefix: "stop l") == .stopLimit)
        #expect(OrderMenu.typeSelect(prefix: "tr") == .trailingStop)
        #expect(OrderMenu.typeSelect(prefix: "market i") == .marketIfTouched)
        #expect(OrderMenu.typeSelect(prefix: "mid", inertReasons: expectedOptionReasons) == nil)
    }

    // MARK: - 2. Bidirectional Inert Matrix (`R1`–`R8`, Mirror, `sv < 228`, `More from IB`, `BAG` Combos)

    @Test("R1 through R8, bidirectional mirror sentences, sv < 228 Early gate, More from IB misfits, and BAG combos validate verbatim")
    func bidirectionalInertMatrixAndGates() throws {
        let nvda = try Contract.stock("NVDA")
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)

        // R1: Working order keeps its order type
        let workingStp = OrderDraft(contract: nvda, side: .sell, orderType: "STP", stopPrice: 172.0, tif: .gtc)
        let r1 = OrderValidator.check(workingStp, context: OrderValidationContext(isWorkingOrder: true))
        for entry in OrderMenu.entries {
            if entry.id == .stop {
                #expect(r1.inert.types[entry.id] == nil)
            } else {
                #expect(r1.inert.types[entry.id] == "A working order keeps its order type: cancel it and place a new order to change it.")
            }
        }
        #expect(r1.lockedHoursReason == "IBKR keeps a working order in its trading hours: cancel it and place a new order to change them.")
        #expect(r1.inert.tifs[.day] == nil)
        #expect(r1.inert.tifs[.ioc] == nil)
        #expect(r1.inert.tifs[.gtd] == "A working order can change its time in force only between DAY and GTC, or to IOC.")

        // R2: Option ticket 8 dimmed entries verbatim
        let optDraft = OrderDraft(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 4.60)
        let r2 = OrderValidator.check(optDraft)
        for entry in OrderMenu.entries {
            #expect(r2.inert.types[entry.id] == entry.optionDimmedReason)
        }
        #expect(r2.lockedHoursReason == "Options trade in regular hours only.")

        // R3: ContractDetails.orderTypes filter (including IB shorthand codes)
        let r3 = OrderValidator.check(
            OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0),
            context: OrderValidationContext(supportedOrderTypes: ["LMT", "MKT", "MIDPX", "STPLMT"])
        )
        #expect(r3.inert.types[.limit] == nil)
        #expect(r3.inert.types[.midPrice] == nil)
        #expect(r3.inert.types[.stopLimit] == nil)
        #expect(r3.inert.types[.relative] == "Not offered by IBKR for this contract.")

        // R4: Early and Early + Day across all 18 entries word for word
        let extendedCapableNonLimit: Set<OrderMenuEntryId> = [
            .market, .stop, .stopLimit, .trailingStop, .trailingStopLimit,
            .limitIfTouched, .relative, .snapToMidpoint
        ]
        for hours in [TradingHoursChoice.early, .earlyDay] {
            let check = OrderValidator.check(
                OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0, tif: .day, tradingHours: hours)
            )
            for entry in OrderMenu.entries {
                if entry.id == .limit {
                    #expect(check.inert.types[entry.id] == nil)
                } else if entry.id == .limitOnOpen {
                    #expect(check.inert.types[entry.id] == "\(hours.label) takes DAY orders only. Choose Regular hours for a limit-on-open order.")
                } else {
                    let alt = extendedCapableNonLimit.contains(entry.id) ? "Regular or Extended" : "Regular"
                    #expect(check.inert.types[entry.id] == "\(hours.label) takes limit orders only. Choose \(alt) hours for \(entry.phrase).")
                }
            }
        }

        // R5: Extended hours dims the 9 regular-hours-only types
        let r5Ids: Set<OrderMenuEntryId> = [
            .marketToLimit, .midPrice, .trailingMarketIfTouched, .marketIfTouched,
            .marketOnOpen, .limitOnOpen, .marketOnClose, .limitOnClose, .snapToMarket
        ]
        let r5 = OrderValidator.check(OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0, tradingHours: .extended))
        for entry in OrderMenu.entries {
            let expected = r5Ids.contains(entry.id)
                ? "\(entry.label) works in regular hours only. Choose Regular hours first."
                : nil
            #expect(r5.inert.types[entry.id] == expected)
        }

        // R6: GTC, IOC, GTD dim Market on Close and Limit on Close (but not when currently on MKT+OPG)
        for tif in [TimeInForce.gtc, .ioc, .gtd] {
            let r6 = OrderValidator.check(OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0, tif: tif))
            #expect(r6.inert.types[.marketOnClose] == "Market on Close is a DAY order only. Choose DAY first.")
            #expect(r6.inert.types[.limitOnClose] == "Limit on Close is a DAY order only. Choose DAY first.")
            #expect(r6.inert.types[.limit] == nil)
        }
        let fromMoo = OrderValidator.check(
            OrderDraft(contract: nvda, orderType: "MKT", tif: .opg, tifBeforeOpeningAuction: .gtc)
        )
        #expect(fromMoo.inert.types[.marketOnClose] == nil)

        // R7: Option FOK takes Limit and Market only (8 option-excluded entries keep R2)
        let r7 = OrderValidator.check(OrderDraft(contract: nvdaCall, orderType: "LMT", quantity: 1, limitPrice: 4.60, tif: .fok))
        for entry in OrderMenu.entries {
            if let optWhy = entry.optionDimmedReason {
                #expect(r7.inert.types[entry.id] == optWhy)
            } else if entry.id == .limit || entry.id == .market {
                #expect(r7.inert.types[entry.id] == nil)
            } else {
                #expect(r7.inert.types[entry.id] == "Fill or kill takes Limit and Market orders only. Choose another time in force first.")
            }
        }

        // R8: Stop and target on dims trailing types and opening-auction types
        let r8 = OrderValidator.check(
            OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0, hasBracket: true, bracketStopPrice: 180.0, bracketTargetPrice: 192.0)
        )
        for entry in OrderMenu.entries {
            if entry.group == .trailing {
                #expect(r8.inert.types[entry.id] == "Turn off Stop and target first: a trailing order is already an exit.")
            } else if entry.id == .marketOnOpen || entry.id == .limitOnOpen {
                #expect(r8.inert.types[entry.id] == "Turn off Stop and target first: it cannot be attached to an opening-auction order.")
            } else {
                #expect(r8.inert.types[entry.id] == nil)
            }
        }

        // Reverse mirror (§2.4): hours, TIF, and bracket when each type is selected
        for id in r5Ids {
            let entry = id.entry
            let mirror = OrderValidator.check(
                OrderDraft(contract: nvda, orderType: entry.apiOrderType, tif: entry.forcedTif ?? .day)
            )
            let expected = "\(entry.label) works in regular hours only."
            #expect(mirror.inert.hours[.extended] == expected)
            #expect(mirror.inert.hours[.early] == expected)
            #expect(mirror.inert.hours[.earlyDay] == expected)
        }
        let stpMirror = OrderValidator.check(OrderDraft(contract: nvda, orderType: "STP", stopPrice: 188.0))
        #expect(stpMirror.inert.hours[.early] == "The Early sessions take limit orders only.")
        #expect(stpMirror.inert.hours[.earlyDay] == "The Early sessions take limit orders only.")

        for closeType in [OrderMenuEntryId.marketOnClose, .limitOnClose] {
            let mirror = OrderValidator.check(OrderDraft(contract: nvda, orderType: closeType.rawValue, limitPrice: 185.0))
            for tif in [TimeInForce.gtc, .ioc, .gtd] {
                #expect(mirror.inert.tifs[tif] == "\(closeType.entry.label) is a DAY order only.")
            }
        }
        let optStpMirror = OrderValidator.check(OrderDraft(contract: nvdaCall, orderType: "STP", stopPrice: 5.20))
        #expect(optStpMirror.inert.tifs[.fok] == "Fill or kill takes Limit and Market orders only.")

        let trailLimitMirror = OrderValidator.check(OrderDraft(contract: nvda, orderType: "TRAIL LIMIT"))
        #expect(trailLimitMirror.inert.bracket == "A trailing order is already an exit: attach a stop and target to an entry order.")

        let looMirror = OrderValidator.check(OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 183.0, tif: .opg))
        #expect(looMirror.inert.bracket == "A stop and target cannot be attached to an opening-auction order.")

        // Server version < 228 Early gate (`HOURS-SPEC.md` §2)
        let sv221Check = OrderValidator.check(
            OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0, tif: .day, tradingHours: .early),
            context: OrderValidationContext(serverVersion: 221)
        )
        #expect(!sv221Check.isValid)
        #expect(sv221Check.inert.hours[.early] == "The Early sessions need IB Gateway 10.53 or later. Update it, or choose Extended hours.")
        #expect(sv221Check.inert.hours[.earlyDay] == "The Early sessions need IB Gateway 10.53 or later. Update it, or choose Extended hours.")
        #expect(sv221Check.problems.contains(OrderFieldProblem(field: "hours", text: "The Early sessions need IB Gateway 10.53 or later. Update it, or choose Extended hours.")))

        let sv228Check = OrderValidator.check(
            OrderDraft(contract: nvda, orderType: "LMT", limitPrice: 184.0, tif: .day, tradingHours: .early),
            context: OrderValidationContext(serverVersion: 228)
        )
        #expect(sv228Check.isValid)
        #expect(sv228Check.inert.hours[.early] == nil)

        // More from IB inert & misfit flagging
        #expect(stpMirror.inert.algo == "IB Adaptive works on limit and market orders in regular hours only.")
        #expect(stpMirror.inert.sendCondition == "IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only.")
        #expect(optStpMirror.inert.sendCondition == "IB takes conditions on Limit, Market and Relative orders only.")
        #expect(OrderValidator.check(OrderDraft(contract: nvda, orderType: "SNAP MKT")).inert.sendCondition == nil)
        #expect(OrderValidator.check(OrderDraft(contract: nvda, orderType: "MIDPRICE")).inert.cancelCondition == nil)
        #expect(OrderValidator.check(OrderDraft(contract: nvda, orderType: "REL")).inert.cancelCondition == "Cancel if works on limit and midprice orders only.")
        #expect(OrderValidator.check(OrderDraft(contract: nvdaCall, orderType: "REL")).inert.cancelCondition == "Cancel if works on limit orders only.")
        #expect(OrderValidator.check(OrderDraft(contract: nvda, orderType: "LOC")).inert.iceberg == "IB takes a display size on Limit orders only.")
        #expect(trailLimitMirror.inert.adjustableStop == nil)
        #expect(OrderValidator.check(OrderDraft(contract: nvda, orderType: "MIT")).inert.adjustableStop == "One-time stop adjustment: for stop orders only.")

        let misfitDraft = OrderDraft(
            contract: nvda,
            orderType: "STP",
            stopPrice: 188.0,
            conditions: [OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 600.0)],
            adjustableStop: OneTimeStopAdjustment(triggerPrice: 192.0, adjustedStopPrice: 189.0)
        )
        let misfitResult = OrderValidator.check(misfitDraft)
        #expect(!misfitResult.isValid)
        #expect(misfitResult.moreFromIBSetCount == 2)
        #expect(misfitResult.moreFromIBMisfitCount == 1)
        #expect(misfitResult.moreFromIBHeader == "More from IB (2 set, 1 does not fit)")
        #expect(misfitResult.problems.contains(
            OrderFieldProblem(
                field: "cond",
                text: "IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only. Remove it or choose another type."
            )
        ))

        // BAG combos (Combo Limit & Combo Market; regular hours only; no FOK, OPG, or bracket)
        let leg1 = try ComboOrderLeg(conId: 900_001, ratio: 1, side: .buy)
        let leg2 = try ComboOrderLeg(conId: 900_002, ratio: 1, side: .sell)
        let comboLimit = OrderDraft(
            contract: nvda,
            comboLegs: [leg1, leg2],
            comboName: "bull call spread",
            side: .buy,
            orderType: "LMT",
            quantity: 2,
            limitPrice: 2.15,
            tif: .gtc
        )
        #expect(OrderValidator.check(comboLimit).isValid)

        let comboMarket = OrderDraft(
            contract: nvda,
            comboLegs: [leg1, leg2],
            side: .sell,
            orderType: "MKT",
            quantity: 1,
            tif: .ioc
        )
        #expect(OrderValidator.check(comboMarket).isValid)

        let invalidComboFok = OrderDraft(
            contract: nvda,
            comboLegs: [leg1, leg2],
            orderType: "LMT",
            limitPrice: -1.40,
            tif: .fok
        )
        let invalidComboCheck = OrderValidator.check(invalidComboFok)
        #expect(!invalidComboCheck.isValid)
        #expect(invalidComboCheck.problems.contains(OrderFieldProblem(field: "tif", text: "Fill or kill is not offered for combination orders.")))
    }

    // MARK: - 3. Type-Switch Price Isolation (`D10`, `S2`), `OPG` TIF Memory, Quote-Following, and Grid Snapping

    @Test("Type-switch price isolation (D10), far-side limit clamp (S2), OPG TIF memory, quote-following drafts, and increment snapping hold")
    func typeSwitchIsolationQuoteFollowingAndSnapping() throws {
        let nvda = try Contract.stock("NVDA")
        let q0 = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36)
        let q1 = Quote(symbol: "NVDA", last: 185.10, bid: 185.08, ask: 185.12)

        // Untouched draft follows live quote ticks; stops following once touched
        let untouched = OrderDraft.fresh(contract: nvda, side: .buy, menuType: .limit, quote: q0)
        #expect(!untouched.isTouched)
        #expect(untouched.limitPrice == 184.36)

        let followed = untouched.followingQuote(q1)
        #expect(!followed.isTouched)
        #expect(followed.limitPrice == 185.12)

        let edited = followed.editing { $0.limitPrice = 183.50 }
        #expect(edited.isTouched)
        #expect(edited.followingQuote(q0).limitPrice == 183.50)

        // D10: Limit price NEVER leaks into Stop or Trigger; Limit -> Stop -> Market -> Limit restores the typed limit
        let swToStop = edited.switchingMenuType(to: .stop, quote: q0)
        #expect(swToStop.draft.limitPrice == nil)
        #expect(swToStop.draft.stopPrice == 186.20) // ceil_0.01(184.35 * 1.01 = 186.1935) -> 186.20
        #expect(swToStop.draft.stopPrice != 183.50)

        let swToMit = swToStop.draft.switchingMenuType(to: .marketIfTouched, quote: q0)
        #expect(swToMit.draft.stopPrice == nil)
        #expect(swToMit.draft.triggerPrice == 182.50) // floor_0.01(184.35 * 0.99 = 182.5065) -> 182.50

        let swToMkt = swToMit.draft.switchingMenuType(to: .market, quote: q0)
        #expect(swToMkt.draft.limitPrice == nil)
        let backToLimit = swToMkt.draft.switchingMenuType(to: .limit, quote: q0)
        #expect(backToLimit.draft.limitPrice == 183.50)

        // S2: Carried buy limit (184.36) under the new stop (186.20) on switch to Stop Limit clamps to stop and announces once
        let buyAtAsk = OrderDraft.fresh(contract: nvda, side: .buy, menuType: .limit, quote: q0)
            .editing { $0.limitPrice = 184.36 }
        let swToStpLmt = buyAtAsk.switchingMenuType(to: .stopLimit, quote: q0)
        #expect(swToStpLmt.draft.stopPrice == 186.20)
        #expect(swToStpLmt.draft.limitPrice == 186.20)
        #expect(swToStpLmt.notice == "Limit set to the stop 186.20: your limit 184.36 was under it and would fill only if the price came back.")

        // Typing a limit under the stop afterwards stays as typed and produces warning W5
        let manualFarLimit = swToStpLmt.draft.editing { $0.limitPrice = 185.00 }
        #expect(manualFarLimit.limitPrice == 185.00)
        let w5 = OrderDescriber.warnings(manualFarLimit, quoteAtReview: q0)
        #expect(w5.contains(where: { $0.id == "W5" && !$0.mustTick }))

        // Section 7: Market on Open / Limit on Open OPG TIF memory & restoration
        let gtcLimit = buyAtAsk.editing { $0.tif = .gtc }
        let toMoo = gtcLimit.switchingMenuType(to: .marketOnOpen, quote: q0)
        #expect(toMoo.draft.orderType == "MKT")
        #expect(toMoo.draft.tif == .opg)
        #expect(toMoo.draft.menuEntryId == .marketOnOpen)
        #expect(toMoo.draft.tifBeforeOpeningAuction == .gtc)
        #expect(toMoo.notice == "Time in force: at the open. Your GTC comes back if you choose another type.")

        let mooToLoo = toMoo.draft.switchingMenuType(to: .limitOnOpen, quote: q0)
        #expect(mooToLoo.draft.orderType == "LMT")
        #expect(mooToLoo.draft.tif == .opg)
        #expect(mooToLoo.draft.menuEntryId == .limitOnOpen)
        #expect(mooToLoo.draft.limitPrice == 184.36)
        #expect(mooToLoo.draft.tifBeforeOpeningAuction == .gtc)

        let looBackToLimit = mooToLoo.draft.switchingMenuType(to: .limit, quote: q0)
        #expect(looBackToLimit.draft.tif == .gtc)
        #expect(looBackToLimit.draft.tifBeforeOpeningAuction == nil)
        #expect(looBackToLimit.notice == "Time in force back to GTC.")

        let mooToMoc = toMoo.draft.switchingMenuType(to: .marketOnClose, quote: q0)
        #expect(mooToMoc.draft.tif == .day)
        #expect(mooToMoc.notice == "Time in force: DAY. Market on Close is a DAY order only.")

        // Option 3-tick minimum distance & MarketRule tier snapping (`0.01` below 3.00, `0.05` from 3.00; SPY `0.01`)
        let nvdaOpt = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        let optQuote = Quote(symbol: "NVDA", last: 4.60, bid: 4.55, ask: 4.65)
        // 1% of 4.60 is 0.046 (< 1 tick of 0.05); 3 ticks is 0.15 -> buy stop defaults to 4.75
        let optStopDraft = OrderDraft.fresh(contract: nvdaOpt, side: .buy, menuType: .stop, quote: optQuote)
        #expect(optStopDraft.stopPrice == 4.75)

        let optRule = try PriceIncrementRule(
            ruleId: 110,
            bands: [
                PriceIncrementBand(lowEdge: 0.0, increment: 0.01),
                PriceIncrementBand(lowEdge: 3.0, increment: 0.05)
            ]
        )
        #expect(OrderPriceGrid.step(2.99, direction: 1, contract: nvdaOpt, rule: optRule) == 3.00)
        #expect(OrderPriceGrid.step(3.00, direction: 1, contract: nvdaOpt, rule: optRule) == 3.05)
        #expect(OrderPriceGrid.step(3.00, direction: -1, contract: nvdaOpt, rule: optRule) == 2.99)

        let spyOpt = try Contract.option(underlying: "SPY", expiry: "20261211", strike: 615, right: .put)
        #expect(OrderPriceGrid.step(5.40, direction: 1, contract: spyOpt) == 5.41)

        // Forgiving price expressions
        let parsedAsk = try OrderPriceGrid.parsePriceInput("ask", quote: q0, contract: nvda).get()
        #expect(parsedAsk.value == 184.36)
        let parsedMinusOne = try OrderPriceGrid.parsePriceInput("\u{2212}1", quote: q0, referencePrice: 184.36, contract: nvda).get()
        #expect(parsedMinusOne.value == 183.36)
        let badInput = OrderPriceGrid.parsePriceInput("nonsense", quote: q0, contract: nvda)
        #expect(badInput == .failure(.invalidPrice("Type a price, or bid, ask, mid, last, +0.5% or \u{2212}1.")))
    }

    // MARK: - 4. Ticket Math, Sizing (`Shares`, `$`, `Risk $`), Offset Sign Conventions, and Field Errors

    @Test("TicketCalculator evaluates all 18 types, offset sign conventions (REL, SNAP, TRAIL), shares/$/Risk $ sizing, and F1–F8 errors")
    func ticketMathOffsetsAndSizing() throws {
        let account = try Self.makeAccount()
        let nvda = try Contract.stock("NVDA")
        let q = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36)
        let nvdaPos = try Position(contract: nvda, quantity: 600, averagePrice: 176.20, marketPrice: 184.35)

        // Every one of the 18 menu entries evaluates validly with positive reference price when fields are populated
        for entry in OrderMenu.entries {
            let draft = OrderDraft(
                contract: nvda,
                side: .buy,
                orderType: entry.apiOrderType,
                quantity: 100,
                limitPrice: 185.00,
                stopPrice: 186.00,
                triggerPrice: 182.00,
                trailing: .amount(1.84),
                limitOffset: 0.18,
                offsetValue: 0.01,
                tif: entry.forcedTif ?? .day
            )
            let metrics = TicketCalculator.evaluate(draft, quote: q, account: account, rule: nil)
            #expect(metrics.isValid, "Expected \(entry.id.rawValue) ticket to be valid, got: \(metrics.problems)")
            #expect(metrics.price > 0)
            #expect(metrics.menuEntryId == entry.id)
        }

        // Offset sign conventions (ANSWERS.md Q4):
        // 1. REL: Buy = Bid + offset, Sell = Ask − offset
        let relBuy = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .buy, orderType: "REL", offsetValue: 0.02, offsetMode: .amount),
            quote: q
        )
        #expect(relBuy.peg == 184.36) // 184.34 + 0.02
        let relSell = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .sell, orderType: "REL", offsetValue: 0.02, offsetMode: .amount),
            quote: q
        )
        #expect(relSell.peg == 184.34) // 184.36 - 0.02

        // 2. SNAP MID: Buy = Midpoint − offset, Sell = Midpoint + offset
        let snapMidBuy = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MID", offsetValue: 0.02),
            quote: q
        )
        #expect(snapMidBuy.peg == 184.33) // 184.35 - 0.02
        let snapMidSell = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .sell, orderType: "SNAP MID", offsetValue: 0.02),
            quote: q
        )
        #expect(snapMidSell.peg == 184.37) // 184.35 + 0.02

        // 3. SNAP MKT: Buy = Ask − offset, Sell = Bid + offset
        let snapMktBuy = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MKT", offsetValue: 0.02),
            quote: q
        )
        #expect(snapMktBuy.peg == 184.34) // 184.36 - 0.02
        let snapMktSell = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .sell, orderType: "SNAP MKT", offsetValue: 0.02),
            quote: q
        )
        #expect(snapMktSell.peg == 184.36) // 184.34 + 0.02

        // 4. TRAIL & TRAIL LIMIT: Sell = last − trail (limit = stop − limitOffset); Buy = last + trail (limit = stop + limitOffset)
        let trailLmtSell = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .sell, orderType: "TRAIL LIMIT", trailing: .amount(2.00), limitOffset: 0.18),
            quote: q
        )
        #expect(trailLmtSell.start == 182.35)
        #expect(trailLmtSell.limit == 182.17)
        let trailLmtBuy = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .buy, orderType: "TRAIL LIMIT", trailing: .amount(2.00), limitOffset: 0.18),
            quote: q
        )
        #expect(trailLmtBuy.start == 186.35)
        #expect(trailLmtBuy.limit == 186.53)

        // 5. TRAIL MIT: Buy trigger = last − trail; Sell trigger = last + trail
        let trailMitBuy = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .buy, orderType: "TRAIL MIT", trailing: .amount(1.50)),
            quote: q
        )
        #expect(trailMitBuy.start == 182.85)
        let trailMitSell = TicketCalculator.levels(
            for: OrderDraft(contract: nvda, side: .sell, orderType: "TRAIL MIT", trailing: .amount(1.50)),
            quote: q
        )
        #expect(trailMitSell.start == 185.85)

        // MOC uses last price regardless of remembered limit
        let mocMetrics = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "MOC", quantity: 100, rememberedLimitPrice: 150.00),
            quote: q,
            account: account
        )
        #expect(mocMetrics.price == 184.35)

        // Shares, Dollar ($), and Risk $ sizing + position-after average cost
        let plainLimit = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184.00),
            quote: q,
            account: account,
            position: nvdaPos
        )
        #expect(plainLimit.shares == 100)
        #expect(plainLimit.notional == 18_400.00)
        #expect(plainLimit.percentOfNetLiquidation == 7.39)
        #expect(plainLimit.positionAfter.quantity == 700)
        #expect(abs(plainLimit.positionAfter.averagePrice - 177.3143) < 1e-4)
        #expect(plainLimit.buyingPowerAfter == account.buyingPower - 18_400.00)
        #expect(plainLimit.estimatedCommission == 0.35)

        let dollarSized = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "LMT", sizeMode: .dollars, dollarAmount: 5_000.0, limitPrice: 184.00),
            quote: q,
            account: account
        )
        #expect(dollarSized.shares == 27)
        #expect(dollarSized.notional == 4_968.00)

        let riskSized = TicketCalculator.evaluate(
            OrderDraft(
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                sizeMode: .riskDollars,
                riskDollars: 500.0,
                limitPrice: 184.00,
                hasBracket: true,
                bracketStopPrice: 180.00,
                bracketTargetPrice: 196.00
            ),
            quote: q,
            account: account
        )
        #expect(riskSized.isValid)
        #expect(riskSized.shares == 125)
        #expect(riskSized.riskDollars == 500.00)
        #expect(riskSized.rewardDollars == 1_500.00)
        #expect(riskSized.rMultiple == 3.0)
        #expect(riskSized.distanceToStopPercent == -2.17)

        // Field errors F1–F7 verbatim
        let emptyMit = TicketCalculator.evaluate(OrderDraft(contract: nvda, orderType: "MIT"), quote: q, account: account)
        #expect(emptyMit.fieldProblems == [OrderFieldProblem(field: "triggerPrice", text: "Enter a trigger price.")])

        let wrongBuyStop = TicketCalculator.evaluate(OrderDraft(contract: nvda, side: .buy, orderType: "STP", stopPrice: 180.0), quote: q, account: account)
        #expect(wrongBuyStop.fieldProblems == [OrderFieldProblem(field: "stopPrice", text: "A buy stop must sit above the market (184.35), or IBKR rejects it.")])

        let badTrailLmt = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, orderType: "TRAIL LIMIT", trailing: .percent(120.0)),
            quote: q,
            account: account
        )
        #expect(badTrailLmt.fieldProblems == [
            OrderFieldProblem(field: "trailing", text: "Enter a percentage above 0 and under 100."),
            OrderFieldProblem(field: "limitOffset", text: "Enter a limit offset of 0 or more.")
        ])

        let badTrailInit = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "TRAIL", trailing: .amount(1.0), initialStop: 180.0),
            quote: q,
            account: account
        )
        #expect(badTrailInit.fieldProblems == [
            OrderFieldProblem(field: "initialStop", text: "A buy trailing stop must start above the market (184.35).")
        ])

        // Index ticket is neutral and invalid; Early + Day estimate surfaces 10378 refusal
        let spx = try Contract.index("SPX", proxyETFSymbol: "SPY")
        let spxTicket = TicketCalculator.evaluate(OrderDraft(contract: spx, limitPrice: 6_150.0), quote: nil, account: account)
        #expect(!spxTicket.isValid)
        #expect(spxTicket.buyingPowerAfter == account.buyingPower)
        #expect(spxTicket.estimatedCommission == 0.0)
        #expect(spxTicket.problems.first == "An index cannot be traded. Trade its ETF or its options.")

        let earlyDayWhatIf = TicketCalculator.estimateWhatIf(
            OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184.0, tradingHours: .earlyDay),
            quote: q,
            account: account
        )
        #expect(earlyDayWhatIf.refusal?.code == 10_378)
        #expect(earlyDayWhatIf.refusal?.suggestedHoursChoices == [.early, .extended])
    }

    // MARK: - 5. Order Sentences, Review Rows, Warnings `W1`–`W10`, and 0.6 s Review Arming

    @Test("OrderDescriber generates verbatim sentences, review detail rows, warnings W1–W10, and 0.6 s review arming state")
    func sentencesReviewRowsWarningsAndArming() async throws {
        let nvda = try Contract.stock("NVDA")
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        let q = Quote(symbol: "NVDA", last: 184.18, bid: 184.35, ask: 184.36)
        let optQ = Quote(symbol: "NVDA", last: 4.60, bid: 4.55, ask: 4.65)
        let ctx = OrderDescriptionContext(quote: q, now: TestClock.canonicalNow)

        // Canonical sentences across order types (`ORDER-WINDOW-TYPES.md` §4.1 & §12)
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184.36), context: ctx)
            == "Buy 100 NVDA, limit 184.36, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "MTL", quantity: 100), context: ctx)
            == "Buy 100 NVDA, market to limit, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "MIDPRICE", quantity: 100, priceCap: 185.00), context: ctx)
            == "Buy 100 NVDA, at the midpoint, at most 185.00, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvda, side: .buy, orderType: "STP LMT", quantity: 100, limitPrice: 186.50, stopPrice: 186.00, tradingHours: .extended),
                context: ctx
            ) == "Buy 100 NVDA, stop 186.00, then limit 186.50, day order, extended hours (until 8:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvda, side: .sell, orderType: "TRAIL", quantity: 100, trailing: .amount(1.84), tif: .gtc),
                context: ctx
            ) == "Sell 100 NVDA, trailing stop 1.84 behind (now 182.34), good till cancelled, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100, trailing: .amount(1.84), limitOffset: 0.18),
                context: ctx
            ) == "Sell 100 NVDA, trailing stop 1.84 behind (now 182.34), then limit 0.18 past the stop, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvda, side: .sell, orderType: "TRAIL MIT", quantity: 100, trailing: .amount(1.84)),
                context: ctx
            ) == "Sell 100 NVDA, trailing market if touched 1.84 (trigger now 186.02), day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "MKT", quantity: 100, tif: .opg), context: ctx)
            == "Buy 100 NVDA, market on open, in the opening auction at 9:30 AM ET on Mon, Dec 7"
        )
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .sell, orderType: "LOC", quantity: 100, limitPrice: 185.00), context: ctx)
            == "Sell 100 NVDA, limit on close 185.00, in today's closing auction at 4:00 PM ET"
        )
        // Black Friday half-day closing auction at 1:00 PM ET
        let blackFridayNoon = TradeDate(year: 2026, month: 11, day: 27).easternDate(hour: 12, minute: 0)
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvda, side: .buy, orderType: "MOC", quantity: 100),
                context: OrderDescriptionContext(quote: q, now: blackFridayNoon)
            ) == "Buy 100 NVDA, market on close, in today's closing auction at 1:00 PM ET"
        )
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvda, side: .buy, orderType: "REL", quantity: 100, offsetValue: 0.01, offsetMode: .amount, priceCap: 185.00),
                context: ctx
            ) == "Buy 100 NVDA, relative, the bid + 0.01, at most 185.00, day order, regular hours (until 4:00 PM ET)"
        )
        // Snap zero-offset omission vs non-zero offset (`ORDER-WINDOW-TYPES.md` §12)
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MID", quantity: 100, offsetValue: 0.0), context: ctx)
            == "Buy 100 NVDA, snap to midpoint, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MID", quantity: 100, offsetValue: 0.02), context: ctx)
            == "Buy 100 NVDA, snap to midpoint \u{2212} 0.02, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(
            OrderDescriber.sentence(OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MKT", quantity: 100, offsetValue: 0.0), context: ctx)
            == "Buy 100 NVDA, snap to market, the ask, day order, regular hours (until 4:00 PM ET)"
        )
        // Option contract pluralization (1 Call vs 2 Calls)
        #expect(
            OrderDescriber.sentence(
                OrderDraft(contract: nvdaCall, side: .buy, orderType: "STP", quantity: 2, stopPrice: 6.00),
                context: OrderDescriptionContext(quote: optQ, now: TestClock.canonicalNow)
            ) == "Buy 2 NVDA Dec 11 185 Calls, stop 6.00, day order, regular hours (until 4:00 PM ET)"
        )

        // Review rows (`§3` & `§4.2`), including W7 "Checked by" on paper-accepted types
        let snapRows = OrderDescriber.reviewRows(
            OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MID", quantity: 100, offsetValue: 0.0),
            context: ctx
        )
        #expect(snapRows.contains(ReviewDetailRow(label: "Checked by", value: "The IB preview. This type is not in IB's API documentation.")))

        // Warnings W1–W10 verbatim
        // W1: Market (mustTick = true)
        let w1 = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "MKT", quantity: 100), quoteAtReview: q)
        #expect(w1 == [ReviewWarning(id: "W1", text: "Market order: it fills at whatever price is there.", mustTick: true)])

        // W2: Market on Open (no W1!) and Market on Close (+ W6)
        let w2Open = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "MKT", quantity: 100, tif: .opg), quoteAtReview: q)
        #expect(w2Open.map(\.id) == ["W2"])
        #expect(w2Open[0].mustTick)
        #expect(w2Open[0].text == "Market on Open: it fills at the opening price, whatever it is.")

        let w2w6Close = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "MOC", quantity: 100), quoteAtReview: q)
        #expect(w2w6Close.map(\.id) == ["W2", "W6"])
        #expect(w2w6Close[0].mustTick)
        #expect(!w2w6Close[1].mustTick)

        // W3: Market to Limit
        let w3 = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "MTL", quantity: 100), quoteAtReview: q)
        #expect(w3 == [ReviewWarning(id: "W3", text: "Market to limit: the part that does not fill at once waits as a limit at its first price.", mustTick: false)])

        // W4: Market if Touched (mustTick = true) & Limit if Touched (mustTick = false) when trigger already reached
        let w4Mit = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "MIT", quantity: 100, triggerPrice: 186.00), quoteAtReview: q)
        #expect(w4Mit == [
            ReviewWarning(
                id: "W4",
                text: "The trigger 186.00 is already reached (last 184.18): this becomes a market order at once.",
                mustTick: true
            )
        ])
        let w4Lit = OrderDescriber.warnings(
            OrderDraft(contract: nvda, side: .buy, orderType: "LIT", quantity: 100, limitPrice: 186.50, triggerPrice: 186.00),
            quoteAtReview: q
        )
        #expect(w4Lit == [
            ReviewWarning(
                id: "W4",
                text: "The trigger 186.00 is already reached (last 184.18): this becomes a limit order at once.",
                mustTick: false
            )
        ])

        // W5: Stop Limit / Limit if Touched far-side limit
        let w5 = OrderDescriber.warnings(
            OrderDraft(contract: nvda, side: .buy, orderType: "STP LMT", quantity: 100, limitPrice: 185.00, stopPrice: 186.00),
            quoteAtReview: q
        )
        #expect(w5 == [
            ReviewWarning(
                id: "W5",
                text: "The limit 185.00 is under the stop 186.00: after the trigger it fills only if the price comes back to 185.00.",
                mustTick: false
            )
        ])

        // W7: Paper types emit NO warning checkbox line (Checked by row handles W7)
        let w7None = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "SNAP MID", quantity: 100, offsetValue: 0.0), quoteAtReview: q)
        #expect(w7None.isEmpty)

        // W8: MidPrice and Relative far-side price cap
        let w8Mid = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "MIDPRICE", quantity: 100, priceCap: 183.00), quoteAtReview: q)
        #expect(w8Mid == [
            ReviewWarning(
                id: "W8",
                text: "The price cap 183.00 is under the midpoint (184.355): it waits until the midpoint falls to it.",
                mustTick: false
            )
        ])
        let w8Rel = OrderDescriber.warnings(OrderDraft(contract: nvda, side: .buy, orderType: "REL", quantity: 100, offsetValue: 0.01, priceCap: 183.00), quoteAtReview: q)
        #expect(w8Rel == [
            ReviewWarning(
                id: "W8",
                text: "The price cap 183.00 is under the bid (184.35): it waits until the bid falls to it.",
                mustTick: false
            )
        ])

        // W9: Option stop/trailing/touched double bid/ask trigger + short option assignment warning (§12)
        let optMitSell = OrderDraft(contract: nvdaCall, side: .sell, orderType: "MIT", quantity: 1, triggerPrice: 4.10)
        let optWarns = OrderDescriber.warnings(optMitSell, quoteAtReview: optQ, position: nil)
        #expect(optWarns.map(\.id) == ["short", "W4", "W9"])
        #expect(optWarns[0].text == "You hold no NVDA Dec 11 185 Call: this opens a short option position, and IBKR may assign you.")
        #expect(optWarns[0].mustTick)
        #expect(optWarns[2].text == "Option stops trigger on the bid and ask (double bid/ask), IBKR's default for options.")

        // W10: Unrecorded Extended hours note on N1 types
        let w10 = OrderDescriber.warnings(
            OrderDraft(contract: nvda, side: .buy, orderType: "STP", quantity: 100, stopPrice: 186.00, tradingHours: .extended),
            quoteAtReview: q
        )
        #expect(w10.map(\.id) == ["hours", "W10"])
        #expect(w10[1].text == "No IB answer is on record for a stop outside regular hours. The IB preview checks it.")

        // 0.6 s review arming gate via TestClock
        let clock = TestClock()
        var armState = ReviewArmingState(warnings: w1)
        #expect(!armState.isArmed)
        #expect(armState.statusReason == "Confirm arms in a moment\u{2026}")

        let initialArmState = armState
        let armingTask = Task {
            try await initialArmState.armedAfterDelay(using: clock)
        }
        try await Task.sleep(for: .milliseconds(10))
        clock.advance(by: .milliseconds(590))
        armState.advanceTime(by: 0.59)
        #expect(!armState.isArmed)

        clock.advance(by: .milliseconds(10))
        var waitedState = try await armingTask.value
        #expect(waitedState.hasWaitedArmingDelay)
        #expect(!waitedState.isArmed)
        #expect(waitedState.statusReason == "Tick each warning to confirm.")

        waitedState.toggleTick(warningId: "W1")
        #expect(waitedState.isArmed)
        #expect(waitedState.statusReason == "Nothing is sent until you confirm.")
    }

    // MARK: - 6. `⌘K` `OrderCommandParser` Across All 18 Order Types and Blocking Rules

    @Test("OrderCommandParser parses all 18 typed order forms, enforces blocks (moc gtc, loc ext, options, indices), and isolates STP stop fields")
    func typedOrderCommandParser() throws {
        let universe = try Self.makeUniverse()
        let quotes = Self.makeQuotes()
        let account = try Self.makeAccount()
        let nvdaContract = try Contract.stock("NVDA")
        let tslaPut = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
        let positions = [
            try Position(contract: nvdaContract, quantity: 600, averagePrice: 176.20, marketPrice: 184.35),
            try Position(contract: tslaPut, quantity: -2, averagePrice: 9.80, marketPrice: 8.95)
        ]

        func parse(_ cmd: String) -> ParsedCommand {
            OrderCommandParser.parse(cmd, universe: universe, quotes: quotes, account: account, positions: positions)
        }

        // Non-order strings are cleanly flagged as `isOrderCommand == false`
        for nonOrder in ["", "   ", "hello", "buy", "nvda 100", "what is nvda", "100", "buy constructor 5", "buy 100"] {
            let res = OrderCommandParser.parse(nonOrder, universe: universe, quotes: quotes, account: account)
            #expect(!res.isOrderCommand, "Expected '\(nonOrder)' not to be an order command")
            #expect(!res.isValid)
        }

        // Basic Limit, Market, `at market`, `$5000`, `1.5k`, `BRK.B`, and `close`
        let plainLimit = parse("buy nvda 100 @ 184")
        #expect(plainLimit.isOrderCommand && plainLimit.isValid)
        #expect(plainLimit.menuEntryId == .limit)
        #expect(plainLimit.quantity == 100)
        #expect(plainLimit.limitPrice == 184.0)
        #expect(plainLimit.notional == 18_400.0)
        #expect(plainLimit.percentOfNetLiquidation == 7.39)
        #expect(plainLimit.summary == "Buy 100 NVDA limit 184.00")

        let atMarket = parse("buy nvda at market")
        #expect(atMarket.isValid && atMarket.menuEntryId == .market)
        #expect(!atMarket.diagnostics.contains(where: { $0.text.contains("Ignored") }))

        let kQty = parse("buy 1.5k nvda")
        #expect(kQty.isValid && kQty.quantity == 1_500 && kQty.limitPrice == 184.36)

        let brkb = parse("buy 10 shares of brk.b @ 450")
        #expect(brkb.isValid && brkb.symbol == "BRK B" && brkb.quantity == 10 && brkb.limitPrice == 450.0)

        let closeNvda = parse("close nvda")
        #expect(closeNvda.isValid && closeNvda.side == .sell && closeNvda.quantity == 600 && closeNvda.isClosingPosition)

        let closeTsla = parse("close tsla")
        #expect(!closeTsla.isValid)
        #expect(closeTsla.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "You hold no TSLA shares to close: close the option from the chain.")))

        // Typed STP places stop price into `draft.stopPrice`, NEVER into `draft.bracketStopPrice` (`ORDER-WINDOW-TYPES.md` §0 & §6)
        let typedStp = parse("sell aapl 50 stp 215")
        #expect(typedStp.isValid)
        #expect(typedStp.menuEntryId == .stop)
        #expect(typedStp.draft?.stopPrice == 215.0)
        #expect(typedStp.draft?.bracketStopPrice == nil)
        #expect(typedStp.draft?.hasBracket == false)

        // MIT, LIT (with and without `@`), MTL, MIDPRICE, TRAIL LIMIT (`trail ... offset`), TRAIL MIT, MOO, LOO, REL, SNAP MID, SNAP MKT
        let mit = parse("buy 100 nvda mit 180")
        #expect(mit.isValid)
        #expect(mit.menuEntryId == .marketIfTouched)
        #expect(mit.triggerPrice == 180.0)
        #expect(mit.orderFactText == "Market if Touched 180.00")
        #expect(mit.draft?.triggerPrice == 180.0)

        let litWithLimit = parse("buy 100 nvda lit 180 @ 180.5")
        #expect(litWithLimit.isValid)
        #expect(litWithLimit.menuEntryId == .limitIfTouched)
        #expect(litWithLimit.triggerPrice == 180.0)
        #expect(litWithLimit.limitPrice == 180.5)
        #expect(litWithLimit.draft?.triggerPrice == 180.0)
        #expect(litWithLimit.draft?.limitPrice == 180.5)

        let litDefaultLimit = parse("buy 100 nvda lit 180")
        #expect(litDefaultLimit.isValid)
        #expect(litDefaultLimit.limitPrice == 180.0)
        #expect(litDefaultLimit.defaults.contains("No limit given: the limit is the trigger 180.00"))

        let trailOffset = parse("sell 100 nvda trail 2 offset 0.10")
        #expect(trailOffset.isValid)
        #expect(trailOffset.menuEntryId == .trailingStopLimit)
        #expect(trailOffset.trailing == .amount(2.0))
        #expect(trailOffset.limitOffset == 0.10)
        #expect(trailOffset.draft?.orderType == "TRAIL LIMIT")
        #expect(trailOffset.draft?.limitOffset == 0.10)
        #expect(!trailOffset.diagnostics.contains(where: { $0.text.contains("Two order types") }))

        let trailMit = parse("buy 100 nvda trail mit 1.5")
        #expect(trailMit.isValid && trailMit.menuEntryId == .trailingMarketIfTouched && trailMit.trailing == .amount(1.5))

        let mtl = parse("buy 100 nvda mtl")
        #expect(mtl.isValid && mtl.menuEntryId == .marketToLimit)

        let midCap = parse("buy 100 nvda midprice 185")
        #expect(midCap.isValid && midCap.menuEntryId == .midPrice && midCap.priceCap == 185.0)

        let mooGtc = parse("buy 100 nvda moo gtc")
        #expect(!mooGtc.isValid && mooGtc.menuEntryId == .marketOnOpen && mooGtc.tif == .opg)
        #expect(mooGtc.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "\u{201C}gtc\u{201D} does not fit: market on open is sent at the open (OPG).")))

        let loo = parse("buy 100 nvda loo 183")
        #expect(loo.isValid && loo.menuEntryId == .limitOnOpen && loo.tif == .opg && loo.limitPrice == 183.0)

        let relCap = parse("buy 100 nvda rel 0.02 cap 185")
        #expect(relCap.isValid && relCap.menuEntryId == .relative && relCap.offsetValue == 0.02 && relCap.priceCap == 185.0)

        let snapMid = parse("buy 100 nvda snap mid 0.01")
        #expect(snapMid.isValid && snapMid.menuEntryId == .snapToMidpoint && snapMid.offsetValue == 0.01)

        let snapMkt = parse("buy 100 nvda snap mkt")
        #expect(snapMkt.isValid && snapMkt.menuEntryId == .snapToMarket && snapMkt.offsetValue == 0.0)

        // Blocking rules: `moc gtc`, `loc 186 ext`, missing required numbers, early bracket, options, negative qty, index, past GTD
        let mocGtc = parse("sell 100 nvda moc gtc")
        #expect(!mocGtc.isValid)
        #expect(mocGtc.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Market on Close is a DAY order only.")))

        let locExt = parse("sell 100 nvda loc 186 ext")
        #expect(!locExt.isValid)
        #expect(locExt.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Limit on Close works in regular hours only.")))

        let mitMissing = parse("buy 100 nvda mit")
        #expect(!mitMissing.isValid)
        #expect(mitMissing.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "mit needs a trigger price, for example buy 100 nvda mit 180.")))

        let earlyAttachedStop = parse("buy 100 nvda 184 stop 179 early + day")
        #expect(!earlyAttachedStop.isValid)
        #expect(earlyAttachedStop.tradingHours == .earlyDay)
        #expect(earlyAttachedStop.diagnostics.contains(
            ParsedCommandDiagnostic(level: .block, text: "A stop and target cannot be attached in the Early sessions (the stop is a stop order).")
        ))

        let typedOption = parse("buy 100 tsla dec 18 340 p 9.5")
        #expect(!typedOption.isValid)
        #expect(typedOption.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Options are not typed here: pick the contract in the option chain.")))

        let negativeQty = parse("buy -5 nvda 184")
        #expect(!negativeQty.isValid && negativeQty.quantity == 5 && negativeQty.limitPrice == 184.0)
        #expect(negativeQty.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "A quantity cannot be negative: buy or sell gives the direction.")))

        let pastGtd = parse("buy 100 nvda 184 gtd dec 3")
        #expect(!pastGtd.isValid)
        #expect(pastGtd.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "GTD needs a date in the future: Thu, Dec 3 has passed.")))

        let nextYearGtd = parse("buy 100 nvda 184 gtd jan 15")
        #expect(nextYearGtd.isValid && nextYearGtd.goodTillDate == "Fri, Jan 15 2027")

        let twoTypes = parse("buy 100 nvda mit 180 moc")
        #expect(!twoTypes.isValid && twoTypes.menuEntryId == .marketOnClose)
        #expect(twoTypes.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Two order types typed (\u{201C}mit 180\u{201D}, \u{201C}moc\u{201D}): type only one.")))

        let spxBlock = parse("buy 1 spx")
        #expect(!spxBlock.isValid && spxBlock.summary == "Buy 1 SPX")
        #expect(spxBlock.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "An index cannot be traded. Trade its ETF or its options.")))
    }

    // MARK: - 7. `OrderDraft.toOrder` Round-Trips, Option Increment Levels, Combos, and `Codable` Parity

    @Test("OrderDraft.toOrder round-trips into Order across all 18 types, option 0.05/0.01 pegs, BAG credit spreads, close warnings, and Codable")
    func orderRoundTripsOptionLevelsAndCodable() throws {
        let universe = try Self.makeUniverse()
        let quotes = Self.makeQuotes()
        let account = try Self.makeAccount(mode: .live)
        let nvda = try Contract.stock("NVDA")
        let nvdaQuote = quotes["NVDA"]!

        // Round-trip every one of the 18 menu types from OrderDraft -> Order -> OrderDescriber & OrderValidator
        for entry in OrderMenu.entries {
            let draft = OrderDraft(
                contract: nvda,
                side: entry == OrderMenu.entry(for: .trailingStop) ? .sell : .buy,
                orderType: entry.apiOrderType,
                quantity: 100,
                limitPrice: 185.00,
                stopPrice: entry == OrderMenu.entry(for: .trailingStop) ? nil : 186.00,
                triggerPrice: 182.00,
                trailing: .percent(1.0),
                limitOffset: 0.18,
                offsetValue: 0.02,
                offsetMode: entry.id == .relative ? .percent : .amount,
                priceCap: 187.00,
                tif: entry.forcedTif ?? .day
            )
            let order = try draft.toOrder(orderId: 500, quote: nvdaQuote)
            #expect(order.menuEntryId == entry.id)
            #expect(OrderValidator.check(order).isValid)
            let draftSentence = OrderDescriber.sentence(draft, context: OrderDescriptionContext(quote: nvdaQuote))
            let orderSentence = OrderDescriber.sentence(order, context: OrderDescriptionContext(quote: nvdaQuote))
            #expect(orderSentence == draftSentence)
        }

        // Canonical working orders description parity (`DATA-KIT` v1.1)
        let workingStop = try Order(
            id: "o1",
            orderId: 4021,
            contract: nvda,
            side: .sell,
            orderType: "STP",
            totalQuantity: 600,
            auxPrice: 172.00,
            tif: .gtc,
            status: .preSubmitted
        )
        let dStop = OrderDescriber.describe(workingStop, context: OrderDescriptionContext(quote: nvdaQuote))
        #expect(dStop.title == "Sell stop 172.00")
        #expect(dStop.detail == "600 NVDA \u{00B7} GTC")
        #expect(dStop.distancePercent == -6.7)
        #expect(dStop.distanceText == "6.7% below the market")
        #expect(dStop.state == "Held at IB")
        #expect(dStop.stateNote == "Working \u{00B7} held at IB until 172.00 trades")
        #expect(dStop.sentence == "Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (until 4:00 PM ET)")

        // Close-position cancellation, >25% size, and LIVE account warnings
        let closeDraft = OrderDraft(
            contract: nvda,
            side: .sell,
            orderType: "MKT",
            quantity: 600,
            isClosingPosition: true
        )
        let closeWarnings = OrderDescriber.warnings(
            closeDraft,
            quoteAtReview: nvdaQuote,
            position: try Position(contract: nvda, quantity: 600, averagePrice: 176.20),
            context: ReviewWarningContext(
                accountNetLiquidation: account.netLiquidation,
                accountMode: account.mode,
                ordersCancelledByClose: [workingStop]
            )
        )
        #expect(closeWarnings.map(\.id) == ["W1", "cancel-o1", "size", "live"])
        #expect(closeWarnings.allSatisfy { $0.mustTick })
        #expect(closeWarnings[1].text == "Closing cancels your Sell stop 172.00 \u{00D7} 600 on NVDA.")

        // Single-leg option `0.05` increment snapping on Relative peg & option W4 + W9
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        let optQuote = Quote(symbol: "NVDA", last: 4.60, bid: 4.55, ask: 4.65)
        let optRelLevels = TicketCalculator.levels(
            for: OrderDraft(contract: nvdaCall, side: .buy, orderType: "REL", quantity: 1, offsetValue: 0.01),
            quote: optQuote
        )
        #expect(optRelLevels.priceIncrement == 0.05)
        #expect(optRelLevels.peg == 4.55) // round((4.55 + 0.01) / 0.05) * 0.05 = 4.55

        let optMitBuy = OrderDraft(contract: nvdaCall, side: .buy, orderType: "MIT", quantity: 1, triggerPrice: 5.10)
        #expect(OrderDescriber.warnings(optMitBuy, quoteAtReview: optQuote).map(\.id) == ["W4", "W9"])

        // BAG credit spread (negative net limit price)
        let leg1 = try ComboOrderLeg(conId: 10, ratio: 1, side: .sell)
        let leg2 = try ComboOrderLeg(conId: 11, ratio: 1, side: .buy)
        let creditCombo = OrderDraft(
            contract: nvda,
            comboLegs: [leg1, leg2],
            comboName: "iron condor",
            side: .sell,
            orderType: "LMT",
            quantity: 1,
            limitPrice: -1.85
        )
        let comboMetrics = TicketCalculator.evaluate(creditCombo, quote: nvdaQuote, account: account)
        #expect(comboMetrics.isValid)
        #expect(comboMetrics.notional == 185.00)
        #expect(
            OrderDescriber.sentence(creditCombo)
            == "Sell NVDA iron condor, 2 legs, net credit 1.85, regular hours (until 4:00 PM ET)"
        )

        // Command parser edge cases: fractional shares, duplicate TIF/hours, second condition, unused price
        let fracWarn = OrderCommandParser.parse("buy 10.5 nvda 184", universe: universe, quotes: quotes, account: account)
        #expect(!fracWarn.isValid && fracWarn.quantity == 10)
        #expect(fracWarn.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Whole shares only: 10, not 10.5.")))

        let fracBlock = OrderCommandParser.parse("buy 0.5 nvda 184", universe: universe, quotes: quotes, account: account)
        #expect(!fracBlock.isValid && fracBlock.quantity == 0)
        #expect(fracBlock.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Whole shares only: 0.5 is less than one share.")))

        let dupTif = OrderCommandParser.parse("buy 100 nvda 184 gtd fri gtc", universe: universe, quotes: quotes, account: account)
        #expect(!dupTif.isValid && dupTif.tif == .gtc && dupTif.goodTillDate == nil)
        #expect(dupTif.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Two times in force typed (\u{201C}gtd fri\u{201D}, \u{201C}gtc\u{201D}): type only one.")))

        let dupCond = OrderCommandParser.parse("buy 100 nvda 184 if spy < 600 if qqq > 500", universe: universe, quotes: quotes, account: account)
        #expect(!dupCond.isValid && dupCond.conditions.count == 1)
        #expect(dupCond.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "One condition only: \u{201C}if qqq > 500\u{201D} is too much.")))

        let unusedPx = OrderCommandParser.parse("buy 100 nvda 184 mtl", universe: universe, quotes: quotes, account: account)
        #expect(!unusedPx.isValid)
        #expect(unusedPx.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "\u{201C}184\u{201D} does not fit: a market-to-limit order takes no limit price.")))

        // JSON Codable round-trips for T03 models
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let draftData = try encoder.encode(creditCombo)
        #expect(try decoder.decode(OrderDraft.self, from: draftData) == creditCombo)
        let metricsData = try encoder.encode(comboMetrics)
        #expect(try decoder.decode(TicketMetrics.self, from: metricsData) == comboMetrics)
        let parsedData = try encoder.encode(dupCond)
        #expect(try decoder.decode(ParsedCommand.self, from: parsedData) == dupCond)
    }

    // MARK: - 8. Dollar & Risk-$ Sizing Parity Across Ticket, Sentences, Warnings, and `toOrder`

    @Test("Dollar ($), Risk $, and base-10 half-cent math resolve identical share counts across TicketCalculator, OrderDescriber, and OrderDraft.toOrder")
    func dollarAndRiskSizingAcrossSentenceWarningsAndToOrder() throws {
        let account = try Self.makeAccount()
        let nvda = try Contract.stock("NVDA")
        let q = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36)

        // $5,000 at 184.00 -> 27 shares everywhere (never the default 100)
        let dollarDraft = OrderDraft(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            sizeMode: .dollars,
            dollarAmount: 5_000.0,
            limitPrice: 184.00
        )
        let dollarMetrics = TicketCalculator.evaluate(dollarDraft, quote: q, account: account)
        #expect(dollarMetrics.shares == 27)
        #expect(
            OrderDescriber.sentence(dollarDraft, context: OrderDescriptionContext(quote: q))
            == "Buy 27 NVDA, limit 184.00, day order, regular hours (until 4:00 PM ET)"
        )
        let dollarOrder = try dollarDraft.toOrder(orderId: 701, quote: q)
        #expect(dollarOrder.totalQuantity == 27)

        // Large $100,000 short draft -> 543 shares triggers must-tick `short` (543 shares) and `size` (>25% net liq)
        let largeShortDollarDraft = OrderDraft(
            contract: nvda,
            side: .sell,
            orderType: "LMT",
            sizeMode: .dollars,
            dollarAmount: 100_000.0,
            limitPrice: 184.00
        )
        let largeWarnings = OrderDescriber.warnings(
            largeShortDollarDraft,
            quoteAtReview: q,
            position: try Position(contract: nvda, quantity: 100, averagePrice: 175.0),
            context: ReviewWarningContext(accountNetLiquidation: account.netLiquidation)
        )
        #expect(largeWarnings.map(\.id) == ["short", "size"])
        #expect(largeWarnings[0].text == "Sells 443 more than you hold: that part is a short sale.")
        #expect(largeWarnings[1].text == "Large order: 40.2% of net liquidation.")

        // Risk $500 across 184.00 -> 180.00 ($4.00 gap) -> 125 shares everywhere
        let riskDraft = OrderDraft(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            sizeMode: .riskDollars,
            riskDollars: 500.0,
            limitPrice: 184.00,
            hasBracket: true,
            bracketStopPrice: 180.00
        )
        #expect(
            OrderDescriber.sentence(riskDraft, context: OrderDescriptionContext(quote: q))
            == "Buy 125 NVDA, limit 184.00, day order, regular hours (until 4:00 PM ET)"
        )
        #expect(try riskDraft.toOrder(orderId: 702, quote: q).totalQuantity == 125)

        // Exact 0.005 decimal stop gap (184.01 vs 184.005) succeeds without IEEE-754 binary64 undershoot
        let halfCent = try Contract.stock("NVDA", minTick: 0.005)
        let tightRiskDraft = OrderDraft(
            contract: halfCent,
            side: .buy,
            orderType: "LMT",
            sizeMode: .riskDollars,
            riskDollars: 5.0,
            limitPrice: 184.01,
            bracketStopPrice: 184.005
        )
        let tightMetrics = TicketCalculator.evaluate(tightRiskDraft, quote: q, account: account)
        #expect(tightMetrics.isValid)
        #expect(tightMetrics.shares == 1_000)

        // Base-10 half-up cent rounding (no binary64 half-cent downward bias: 500 sh @ $0.201 -> 1% cap = $1.005 -> $1.01)
        #expect(OrderPriceGrid.cleanDecimal(1.005, decimals: 2) == 1.01)
        #expect(OrderPriceGrid.cleanDecimal(2.675, decimals: 2) == 2.68)
        #expect(OrderPriceGrid.cleanDecimal(35.855, decimals: 2) == 35.86)
        #expect(TicketCalculator.stockTieredCommission(shares: 500, price: 0.201) == 1.01)
    }

    // MARK: - 9. Option `0.05` Tick Defaults, Sub-Dollar `0.0001` `TRAIL LIMIT`, and Band-Crossing Snaps

    @Test("Option >= 3.00 TRAIL/TRAIL LIMIT defaults snap to 0.05, sub-dollar TRAIL LIMIT keeps 4-decimal ticks, and priceCap stays isolated")
    func optionTickDefaultsTierBoundariesAndSubDollarTrailLimit() throws {
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 175, right: .call)
        let opt12 = Quote(symbol: "NVDA", last: 12.00, bid: 11.95, ask: 12.05)
        let opt80 = Quote(symbol: "NVDA", last: 80.00, bid: 79.90, ask: 80.10)

        // 1% of 12.00 is 0.12 -> snaps to active 0.05 option tick (0.10, never 0.12!)
        let freshOptTrail = OrderDraft.fresh(contract: nvdaCall, side: .sell, menuType: .trailingStopLimit, quote: opt12)
        #expect(freshOptTrail.trailing == .amount(0.10))
        #expect(freshOptTrail.limitOffset == 0.05)

        // Following a quote at 80.00: 0.1% of 80.00 is 0.08 -> snaps to 0.10 on the 0.05 grid (never 0.08!)
        let followed80 = freshOptTrail.followingQuote(opt80)
        #expect(followed80.trailing == .amount(0.80))
        #expect(followed80.limitOffset == 0.10)
        let levels80 = TicketCalculator.levels(for: followed80, quote: opt80)
        #expect(levels80.start == 79.20)
        #expect(levels80.limit == 79.10)

        // Sub-dollar stock with 0.0001 tick rule keeps 4-decimal TRAIL LIMIT limit price
        let pennyStock = try Contract.stock("INTC", minTick: 0.0001)
        let subDollarRule = try PriceIncrementRule(
            ruleId: 26,
            bands: [
                PriceIncrementBand(lowEdge: 0.0, increment: 0.0001),
                PriceIncrementBand(lowEdge: 1.0, increment: 0.01)
            ]
        )
        let subQuote = Quote(symbol: "INTC", last: 0.5400, bid: 0.5399, ask: 0.5401)
        let subTrailLmt = OrderDraft(
            contract: pennyStock,
            side: .buy,
            orderType: "TRAIL LIMIT",
            trailing: .amount(0.0025),
            limitOffset: 0.0015
        )
        let subLevels = TicketCalculator.levels(for: subTrailLmt, quote: subQuote, rule: subDollarRule)
        #expect(subLevels.start == 0.5425)
        #expect(subLevels.limit == 0.5440)

        // Tier-boundary re-snap when rounding crosses a band edge (33 * 0.03 = 0.99 >= 0.98 -> re-snaps onto 0.05 grid at 1.00)
        let customRule = try PriceIncrementRule(
            ruleId: 999,
            bands: [
                PriceIncrementBand(lowEdge: 0.0, increment: 0.03),
                PriceIncrementBand(lowEdge: 0.98, increment: 0.05)
            ]
        )
        #expect(OrderPriceGrid.snapUp(0.97, contract: pennyStock, rule: customRule) == 1.00)
        #expect(OrderPriceGrid.snap(0.978, contract: pennyStock, rule: customRule) == 1.00)

        // Hidden priceCap survives MidPrice -> Stop -> MidPrice without leaking into Stop's OrderLevels.cap
        let q = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36)
        let nvda = try Contract.stock("NVDA")
        let midWithCap = OrderDraft(contract: nvda, side: .buy, orderType: "MIDPRICE", priceCap: 185.00)
        let switchedStop = midWithCap.switchingMenuType(to: .stop, quote: q).draft
        #expect(TicketCalculator.levels(for: switchedStop, quote: q).cap == nil)
        let backToMid = switchedStop.switchingMenuType(to: .midPrice, quote: q).draft
        #expect(TicketCalculator.levels(for: backToMid, quote: q).cap == 185.00)
    }

    // MARK: - 10. Summary Lines, Footer Warnings (`W3`–`W9`), Iceberg Bounds, and `OrderDescriber` States

    @Test("Field summary lines (incl. REL bid/ask), unticked W3–W9 footer warnings, iceberg bounds, STP LMT distance, nil-quote rows, partial fills, and short locate hold")
    func ticketSummaryLinesUntickedFooterWarningsAndOrderDescriberEdgeCases() throws {
        let account = try Self.makeAccount()
        let nvda = try Contract.stock("NVDA")
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        let q = Quote(symbol: "NVDA", last: 184.18, bid: 184.35, ask: 184.36)
        let optQ = Quote(symbol: "NVDA", last: 4.60, bid: 4.55, ask: 4.65)

        // REL fieldSummaryLine: Buy moves with the bid; Sell moves with the ask (`ORDER-WINDOW-TYPES.md` §2.2, `ticket.js:186`)
        let relBuyMetrics = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "REL", quantity: 100, offsetValue: 0.01),
            quote: q,
            account: account
        )
        #expect(relBuyMetrics.fieldSummaryLine == "Price now 184.36: the bid plus 0.01. It moves with the bid.")

        let relSellMetrics = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .sell, orderType: "REL", quantity: 100, offsetValue: 0.01),
            quote: q,
            account: account
        )
        #expect(relSellMetrics.fieldSummaryLine == "Price now 184.35: the ask less 0.01. It moves with the ask.")

        // Unticked W3, W4 (LIT), W5, W6, W8, W9 appear in TicketMetrics.warnings (form footer), without duplicating W10
        let mtlMetrics = TicketCalculator.evaluate(OrderDraft(contract: nvda, orderType: "MTL", quantity: 100), quote: q, account: account)
        #expect(mtlMetrics.warnings.contains(TicketDiagnostic(level: .warning, text: "Market to limit: the part that does not fill at once waits as a limit at its first price.")))

        let litTouchedMetrics = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "LIT", quantity: 100, limitPrice: 185.00, triggerPrice: 186.00, tradingHours: .extended),
            quote: q,
            account: account
        )
        #expect(litTouchedMetrics.warnings.contains(where: { $0.text.contains("The trigger 186.00 is already reached") }))
        #expect(litTouchedMetrics.warnings.contains(where: { $0.text.contains("The limit 185.00 is under the trigger 186.00") }))
        #expect(litTouchedMetrics.warnings.filter { $0.text.contains("No IB answer is on record") }.count == 1)

        let optStopMetrics = TicketCalculator.evaluate(
            OrderDraft(contract: nvdaCall, side: .buy, orderType: "STP", quantity: 2, stopPrice: 5.00),
            quote: optQ,
            account: account
        )
        #expect(optStopMetrics.warnings.contains(TicketDiagnostic(level: .warning, text: OrderDescriber.optionDefaultTriggerWarning)))

        // Iceberg displaySize >= order quantity blocks Review (`ticket.js:295`)
        let badIceberg = TicketCalculator.evaluate(
            OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184.00, displaySize: 100),
            quote: q,
            account: account
        )
        #expect(!badIceberg.isValid)
        #expect(badIceberg.fieldProblems.contains(OrderFieldProblem(field: "iceberg", text: "Show fewer than the 100 shares of the order.")))

        // 4-leg Iron Condor whatIf commission scales with leg count (4 legs -> $2.60..$4.40)
        let condorLegs = [
            try ComboOrderLeg(conId: 1, ratio: 1, side: .buy),
            try ComboOrderLeg(conId: 2, ratio: 1, side: .sell),
            try ComboOrderLeg(conId: 3, ratio: 1, side: .sell),
            try ComboOrderLeg(conId: 4, ratio: 1, side: .buy)
        ]
        let condorDraft = OrderDraft(contract: nvda, comboLegs: condorLegs, side: .sell, orderType: "LMT", quantity: 1, limitPrice: -1.85)
        let condorWhatIf = TicketCalculator.estimateWhatIf(condorDraft, quote: q, account: account)
        #expect(condorWhatIf.commissionMin == 2.60)
        #expect(condorWhatIf.commissionMax == 4.40)

        // STP LMT distance measures from stopPrice (`ORDER-WINDOW-TYPES.md` §12 M3), not limitPrice
        let stpLmtOrder = try Order(
            orderId: 801,
            contract: nvda,
            side: .buy,
            orderType: "STP LMT",
            totalQuantity: 100,
            limitPrice: 184.18,
            auxPrice: 186.02,
            status: .preSubmitted
        )
        let stpLmtDesc = OrderDescriber.describe(stpLmtOrder, context: OrderDescriptionContext(quote: q))
        #expect(stpLmtDesc.distancePercent == 1.0)
        #expect(stpLmtDesc.distanceText == "1.0% above the market")

        // Missing quote (`quote == nil`) never claims "at the market" or duplicates "186.02, 186.02"
        let noQuoteDesc = OrderDescriber.describe(stpLmtOrder, context: OrderDescriptionContext(quote: nil))
        #expect(noQuoteDesc.distanceText == "")
        let noQuoteRows = OrderDescriber.reviewRows(stpLmtOrder, context: OrderDescriptionContext(quote: nil))
        #expect(noQuoteRows.first == ReviewDetailRow(label: "Stop", value: "186.02"))

        // Partial fill states (working "Partial 150 / 400", cancelled "210 of 700 filled") and short-locate whyHeld
        let partialWorking = try Order(
            orderId: 802,
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 400,
            filledQuantity: 150,
            limitPrice: 180.0,
            status: .submitted
        )
        #expect(OrderDescriber.describe(partialWorking).state == "Partial 150 / 400")
        #expect(OrderDescriber.describe(partialWorking).stateNote == "Partial 150 / 400")

        let partialCancelled = try Order(
            orderId: 803,
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 700,
            filledQuantity: 210,
            limitPrice: 180.0,
            status: .cancelled
        )
        #expect(OrderDescriber.describe(partialCancelled).state == "Cancelled")
        #expect(OrderDescriber.describe(partialCancelled).stateNote == "210 of 700 filled")

        let locateHeld = try Order(
            orderId: 804,
            contract: nvda,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 100,
            limitPrice: 185.0,
            status: .preSubmitted,
            whyHeld: "locate"
        )
        #expect(OrderDescriber.describe(locateHeld).stateNote == "Held: IBKR is locating shares to borrow")
    }

    // MARK: - 11. Working TIF Locks, `EARLY` Routing, Decode Invariants, Arming Guards, and Command Safety

    @Test("Working MOC/OPG TIF locks, EARLY exchange routing, wire-hours inference, decode invariants, ReviewArmingState guards, and command parser blocks hold")
    func workingOrderTifLocksEarlyRoutingDecodeInvariantsAndCommandSafety() throws {
        let universe = try Self.makeUniverse()
        let quotes = Self.makeQuotes()
        let account = try Self.makeAccount()
        let nvda = try Contract.stock("NVDA")

        // Working MOC cannot switch TIF to GTC or IOC; working MOO cannot switch TIF to DAY/GTC/IOC/GTD
        let workingMoc = OrderValidator.check(
            OrderDraft(contract: nvda, side: .buy, orderType: "MOC", tif: .day),
            context: OrderValidationContext(isWorkingOrder: true)
        )
        #expect(workingMoc.inert.tifs[.gtc] == "Market on Close is a DAY order only.")
        #expect(workingMoc.inert.tifs[.ioc] == "Market on Close is a DAY order only.")

        let workingMoo = OrderValidator.check(
            OrderDraft(contract: nvda, side: .buy, orderType: "MKT", tif: .opg),
            context: OrderValidationContext(isWorkingOrder: true)
        )
        #expect(workingMoo.inert.tifs[.ioc] == HoursSentences.workingOrderTifChangeRule)
        #expect(workingMoo.inert.tifs[.day] == HoursSentences.workingOrderTifChangeRule)

        // `.early` draft routes Order.contract.exchange to "EARLY", and wire flags infer hours when tradingHours is default
        let earlyOrder = try OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184.0, tradingHours: .early)
            .toOrder(orderId: 901)
        #expect(earlyOrder.contract.exchange == "EARLY")

        let wireOutsideRthOrder = try Order(
            orderId: 902,
            contract: nvda,
            side: .buy,
            orderType: "MIDPRICE",
            totalQuantity: 100,
            outsideRth: true
        )
        let wireCheck = OrderValidator.check(wireOutsideRthOrder)
        #expect(!wireCheck.isValid)
        #expect(wireCheck.resolvedHours == .extended)
        #expect(OrderDescriber.describe(wireOutsideRthOrder).hoursChoice == .extended)

        // BAG combo rejects More from IB misfits and account ineligibility
        let leg1 = try ComboOrderLeg(conId: 10, ratio: 1, side: .buy)
        let leg2 = try ComboOrderLeg(conId: 11, ratio: 1, side: .sell)
        let comboWithIceberg = OrderDraft(
            contract: nvda,
            comboLegs: [leg1, leg2],
            orderType: "LMT",
            limitPrice: 1.20,
            displaySize: 10
        )
        let comboCheck = OrderValidator.check(comboWithIceberg, context: OrderValidationContext(ineligibilityReason: "Option level 2 required"))
        #expect(!comboCheck.isValid)
        #expect(comboCheck.moreFromIBSetCount == 1)
        #expect(comboCheck.moreFromIBMisfitCount == 1)
        #expect(comboCheck.problems.contains(where: { $0.field == "ineligible" }))
        #expect(comboCheck.problems.contains(where: { $0.field == "iceberg" }))

        // OrderDraft JSON decode enforces option/combo normalization invariants
        let nvdaOpt = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        let rawDraft = OrderDraft(contract: nvdaOpt, orderType: "LMT", quantity: 1, limitPrice: 4.60)
        var draftJson = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rawDraft)) as! [String: Any]
        draftJson["orderType"] = "stplmt"
        draftJson["sizeMode"] = "usd"
        draftJson["hasBracket"] = true
        draftJson["tradingHours"] = "extended"
        let decodedOptDraft = try JSONDecoder().decode(OrderDraft.self, from: JSONSerialization.data(withJSONObject: draftJson))
        #expect(decodedOptDraft.orderType == "STP LMT")
        #expect(decodedOptDraft.sizeMode == .shares)
        #expect(!decodedOptDraft.hasBracket)
        #expect(decodedOptDraft.tradingHours == .extended)
        #expect(!OrderValidator.check(decodedOptDraft).isValid)

        // ReviewArmingState guards against NaN/Infinity elapsed time and refused preview without text
        var arm = ReviewArmingState(warnings: [], elapsedSeconds: .infinity)
        #expect(!arm.hasWaitedArmingDelay)
        #expect(!arm.isArmed)
        arm.advanceTime(by: .infinity)
        #expect(!arm.isArmed)
        arm.advanceTime(by: .nan)
        #expect(!arm.isArmed)
        let refusedArm = ReviewArmingState(warnings: [], elapsedSeconds: 1.0, previewPhase: .refused, refusalText: nil)
        #expect(!refusedArm.isArmed)
        #expect(refusedArm.statusReason == "IBKR did not accept this order.")

        // Command parser safety: trail >= last, zero prices, bare stp/risk, MOO/LOO Adaptive, and huge numbers without trapping
        func parse(_ cmd: String) -> ParsedCommand {
            OrderCommandParser.parse(cmd, universe: universe, quotes: quotes, account: account)
        }

        let trailTooWide = parse("sell 100 nvda trail 250")
        #expect(!trailTooWide.isValid)
        #expect(trailTooWide.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "The trail must be smaller than the last price (184.35).")))

        for zeroCmd in ["buy 100 nvda @ 0", "sell 50 aapl stp 0", "sell 100 nvda loc 0", "buy 100 nvda @ 184 stop 0", "buy 100 nvda midprice 0"] {
            let res = parse(zeroCmd)
            #expect(!res.isValid, "Expected '\(zeroCmd)' to be blocked")
        }

        let bareStp = parse("sell 50 aapl stp")
        #expect(!bareStp.isValid)
        #expect(bareStp.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "stp needs a stop price, for example sell 50 aapl stp 215.")))

        let bareRisk = parse("buy 100 nvda risk")
        #expect(!bareRisk.isValid)
        #expect(bareRisk.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "risk needs a dollar amount, for example buy nvda @ 184 stop 180 risk 500.")))

        let mooAdaptive = parse("buy 100 nvda moo adaptive")
        #expect(!mooAdaptive.isValid)
        #expect(mooAdaptive.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: OrderValidator.adaptiveInertReason)))

        let looAdaptive = parse("buy 100 nvda loo 183 adaptive")
        #expect(!looAdaptive.isValid)
        #expect(looAdaptive.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: OrderValidator.adaptiveInertReason)))

        let hugeQty = parse("buy 99999999999999999999 nvda")
        #expect(hugeQty.isOrderCommand && !hugeQty.isValid)
        #expect(hugeQty.diagnostics.contains(ParsedCommandDiagnostic(level: .block, text: "Quantity exceeds the maximum order size.")))

        let huge310 = String(repeating: "9", count: 310)
        let hugeOverflowQty = parse("buy \(huge310) nvda")
        #expect(hugeOverflowQty.isOrderCommand && !hugeOverflowQty.isValid)
        #expect(OrderPriceGrid.parsePriceInput(huge310, quote: quotes["NVDA"], contract: nvda) == .failure(.invalidPrice(OrderPriceGrid.invalidPriceInputMessage)))
    }

    // MARK: - T22 Extended-Session vs Regular-Only Option Order Rules

    @Test("AAPL extended-session option order with Extended hours passes checks while KO regular-only option cannot choose Extended hours, and Early choices never apply to options")
    func extendedSessionVsRegularOnlyOptionOrderRules() throws {
        let account = try Self.makeAccount()
        let extOptionTrading = "20261222:0730-20261222:0925;20261222:0930-20261222:1615;20261223:0730-20261223:0925;20261223:0930-20261223:1615;20261224:0730-20261224:0925;20261224:0930-20261224:1315"
        let aaplOptionLiquid = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300"
        let koOptionHours = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300"

        let aaplOpt = try Contract.option(
            underlying: "AAPL",
            expiry: "20261231",
            strike: 225,
            right: .call,
            tradingHours: extOptionTrading,
            liquidHours: aaplOptionLiquid
        )
        let koOpt = try Contract.option(
            underlying: "KO",
            expiry: "20261231",
            strike: 65,
            right: .call,
            tradingHours: koOptionHours,
            liquidHours: koOptionHours
        )
        let aaplQuote = Quote(symbol: "AAPL", last: 4.50, bid: 4.45, ask: 4.55)
        let koQuote = Quote(symbol: "KO", last: 1.80, bid: 1.75, ask: 1.85)

        // 1. AAPL option with Extended hours passes OrderValidator & TicketCalculator, offers [.regular, .extended] only, and sets outsideRth = true:
        let aaplExtDraft = OrderDraft(
            contract: aaplOpt,
            side: .buy,
            orderType: "LMT",
            quantity: 2,
            limitPrice: 4.50,
            tif: .day,
            tradingHours: .extended
        )
        let aaplCheck = OrderValidator.check(aaplExtDraft)
        #expect(aaplCheck.isValid)
        #expect(aaplCheck.resolvedHours == .extended)
        #expect(aaplCheck.offeredHoursChoices == [.regular, .extended])
        #expect(!aaplCheck.showsStockSessionBar)
        #expect(aaplCheck.choiceTimeRanges == [
            .regular: "9:30 AM \u{2013} 4:00 PM ET",
            .extended: "7:30 AM \u{2013} 4:15 PM ET"
        ])
        #expect(aaplCheck.lockedHoursReason == nil)
        #expect(aaplCheck.extendedHoursHint == "Also before the open, 7:30 to 9:25 AM (paused from 9:25 to 9:30 AM), and until 4:15 PM ET.")

        let tueDec22 = TradeDate(year: 2026, month: 12, day: 22)
        let aaplMetrics = TicketCalculator.evaluate(
            aaplExtDraft,
            quote: aaplQuote,
            account: account,
            rule: nil,
            position: nil,
            now: tueDec22.easternDate(hour: 8, minute: 0)
        )
        #expect(aaplMetrics.isValid)
        #expect(aaplMetrics.resolvedHours == .extended)

        let aaplWireOrder = try aaplExtDraft.toOrder(orderId: 950, quote: aaplQuote)
        #expect(aaplWireOrder.outsideRth)
        #expect(!aaplWireOrder.includeEarly)
        #expect(aaplWireOrder.contract.exchange == "SMART")
        let aaplDesc = OrderDescriber.describe(
            aaplExtDraft,
            context: OrderDescriptionContext(quote: aaplQuote, now: tueDec22.easternDate(hour: 8, minute: 0))
        )
        #expect(aaplDesc.sentence.contains("extended hours (until 4:15 PM ET)"))

        // PreSubmitted extended-hours option order without `whyHeld` names the next open (7:30 AM before open, 9:30 AM during 9:25–9:30 AM pause):
        let preSubExtOptionOrder = try aaplExtDraft.toOrder(orderId: 951, quote: aaplQuote, status: .preSubmitted)
        let at700Desc = OrderDescriber.describe(
            preSubExtOptionOrder,
            context: OrderDescriptionContext(quote: aaplQuote, now: tueDec22.easternDate(hour: 7, minute: 0))
        )
        #expect(at700Desc.stateNote == "Waits for 7:30 AM ET")
        let at927Desc = OrderDescriber.describe(
            preSubExtOptionOrder,
            context: OrderDescriptionContext(quote: aaplQuote, now: tueDec22.easternDate(hour: 9, minute: 27))
        )
        #expect(at927Desc.stateNote == "Waits for 9:30 AM ET")

        // Early and Early + Day are never offered and never pass checks on an option (even with an extended session):
        for earlyChoice in [TradingHoursChoice.early, .earlyDay] {
            let badEarly = OrderDraft(contract: aaplOpt, orderType: "LMT", quantity: 1, limitPrice: 4.50, tradingHours: earlyChoice)
            let earlyCheck = OrderValidator.check(badEarly)
            #expect(!earlyCheck.isValid)
            #expect(earlyCheck.problems.contains(OrderFieldProblem(field: "hours", text: HoursSentences.earlyNotForOptions)))
        }

        // 2. KO option without extended session keeps read-only "Options trade in regular hours only." and rejects Extended hours:
        let koRegDraft = OrderDraft.fresh(contract: koOpt, quote: koQuote, defaultHours: .extended)
        #expect(koRegDraft.tradingHours == .regular)
        let koRegCheck = OrderValidator.check(koRegDraft)
        #expect(koRegCheck.isValid)
        #expect(koRegCheck.offeredHoursChoices == [.regular])
        #expect(koRegCheck.lockedHoursReason == HoursSentences.optionsRegularOnly)

        let koExtDraft = OrderDraft(
            contract: koOpt,
            side: .buy,
            orderType: "LMT",
            quantity: 1,
            limitPrice: 1.80,
            tif: .day,
            tradingHours: .extended
        )
        let koExtCheck = OrderValidator.check(koExtDraft)
        #expect(!koExtCheck.isValid)
        #expect(koExtCheck.problems.contains(OrderFieldProblem(field: "hours", text: HoursSentences.optionsRegularOnly)))
        let koExtMetrics = TicketCalculator.evaluate(koExtDraft, quote: koQuote, account: account)
        #expect(!koExtMetrics.isValid)
        #expect(koExtMetrics.problems.contains(HoursSentences.optionsRegularOnly))
    }
}
