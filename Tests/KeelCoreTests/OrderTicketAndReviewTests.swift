// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

// MARK: - Fixture

/// One quiet market for the tests of this file: Friday, Dec 4 2026, 1:52 PM ET.
enum TradingFixture {
    static let now = TestClock.canonicalNow

    static func eastern(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        TradeDate(year: year, month: month, day: day).easternDate(hour: hour, minute: minute)
    }

    static func nvda() throws -> Contract { try Contract.stock("NVDA") }
    static func spy() throws -> Contract { try Contract.etf("SPY") }

    static let disconnected = TradeActionGate(
        isAllowed: false,
        blockReason: .disconnected,
        reason: Localizer.english.string("phrase.gateDisconnected")
    )

    static func call(_ strike: Double = 185) throws -> Contract {
        try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: .call)
    }

    static func quote(
        last: Double = 184.12,
        bid: Double? = 184.10,
        ask: Double? = 184.14
    ) -> Quote {
        Quote(symbol: "NVDA", last: last, bid: bid, ask: ask, bidSize: 400, askSize: 300, previousClose: 181.01)
    }

    static func optionQuote() -> Quote {
        Quote(
            symbol: "NVDA",
            last: 4.95,
            bid: 4.90,
            ask: 5.10,
            volume: 12_400,
            openInterest: 8_120,
            greeks: OptionGreeks(impliedVolatility: 0.488, delta: 0.52, gamma: 0.03, theta: -0.21, vega: 0.10)
        )
    }

    static func account(
        netLiquidation: Double = 250_000,
        buyingPower: Double = 400_000,
        id: AccountNumber = "DU0000000",
        mode: AccountMode? = nil
    ) throws -> AccountFigures {
        try AccountFigures(
            accountId: id,
            mode: mode,
            netLiquidation: netLiquidation,
            dayPnL: 0,
            unrealizedPnL: 0,
            realizedPnL: 0,
            excessLiquidity: 150_000,
            buyingPower: buyingPower,
            initialMargin: 90_000,
            maintenanceMargin: 80_000,
            cash: 50_000,
            stockMarketValue: 200_000,
            optionMarketValue: 0,
            equityWithLoan: netLiquidation,
            availableFunds: 100_000,
            leverage: 0.8,
            dayTradesRemaining: 3
        )
    }

    static func environment(
        _ contract: Contract? = nil,
        quote: Quote? = TradingFixture.quote(),
        held: Int = 0,
        averagePrice: Double = 176.20,
        now: Date = TradingFixture.now,
        serverVersion: Int? = 228,
        settings: KeelSettings = KeelSettings(),
        gate: TradeActionGate = .allowed,
        language: SupportedLanguage = .english,
        account: AccountFigures? = nil
    ) throws -> OrderTicketEnvironment {
        let contract = try contract ?? nvda()
        let spy = try spy()
        return OrderTicketEnvironment(
            contract: contract,
            quote: quote,
            position: held == 0 ? nil : try Position(contract: contract, quantity: Decimal(held), averagePrice: averagePrice),
            account: try account ?? TradingFixture.account(),
            serverVersion: serverVersion,
            gate: gate,
            now: now,
            settings: settings,
            conditionContracts: [spy, try nvda()],
            conditionQuotes: [spy.id: Quote(symbol: "SPY", last: 612.40, bid: 612.39, ask: 612.41)],
            localizer: Localizer(language: language)
        )
    }

    static func ticket(
        _ type: OrderMenuEntryId = .limit,
        side: OrderSide = .buy,
        environment: OrderTicketEnvironment? = nil
    ) throws -> OrderTicketViewModel {
        let environment = try environment ?? self.environment()
        let draft = OrderTicketViewModel.freshDraft(side: side, menuType: type, environment: environment)
        return OrderTicketViewModel(draft: draft, environment: environment)
    }
}

/// English words left in a text of a language with another script. Names, codes and typed words are allowed.
enum EnglishLeftovers {
    static let scripts: [SupportedLanguage] = [.simplifiedChinese]
    static let allowed: Set<String> = [
        "AM", "PM", "ET", "IB", "IBKR", "IBEOS", "Keel", "Gateway", "API", "SMART", "ETF", "Nasdaq", "NASDAQ", "NYSE",
        "DAY", "GTC", "IOC", "GTD", "FOK", "OPG", "NVDA", "SPY", "AAPL", "USD", "Delta", "Read", "Only", "LIVE", "PAPER",
        "bid", "ask", "mid", "last", "App"
    ]

    static func words(in text: String) -> Set<String> {
        Set(text.matches(of: #/[A-Za-z]{2,}/#).map { String($0.0) }).subtracting(allowed)
    }
}

// MARK: - Order Window

@Suite("KeelCore T18 — order window")
struct OrderTicketTests {
    typealias Fixture = TradingFixture

    // MARK: Lifecycle

    @Test("A fresh ticket starts with the defaults of Settings and follows the quote until it is touched")
    func freshTicketFollowsTheQuote() throws {
        var ticket = try Fixture.ticket()
        #expect(ticket.draft.quantity == 100)
        #expect(ticket.draft.tif == .day)
        #expect(ticket.draft.tradingHours == .regular)
        #expect(ticket.header.title == "Buy NVDA")
        #expect(ticket.header.changeText == "+3.11 (+1.72%)")
        #expect(ticket.header.changeTone == .up)
        #expect(ticket.header.modeTag == "PAPER")
        #expect(ticket.footer.clearTitle == "Clear")
        #expect(ticket.footer.discardTitle == nil)
        let firstLimit = try #require(ticket.draft.limitPrice)

        var moved = try Fixture.environment(quote: Fixture.quote(last: 185.02, bid: 185.00, ask: 185.04))
        ticket.receive(moved)
        let secondLimit = try #require(ticket.draft.limitPrice)
        #expect(abs((secondLimit - firstLimit) - 0.90) < 1e-9)

        // Under review the prices stand still, also without a touch.
        moved.quote = Fixture.quote(last: 190, bid: 189.98, ask: 190.02)
        ticket.receive(moved, isUnderReview: true)
        #expect(ticket.draft.limitPrice == secondLimit)

        // Putting the cursor into a price ends the following.
        ticket.focus(.limitPrice)
        #expect(ticket.draft.isTouched)
        moved.quote = Fixture.quote(last: 192, bid: 191.98, ask: 192.02)
        ticket.receive(moved)
        #expect(ticket.draft.limitPrice == secondLimit)
        #expect(ticket.header.lastText == "192.00")

        // Clear gives the old draft back for Undo and starts afresh at the new quote.
        let old = ticket.clear()
        #expect(old.limitPrice == secondLimit)
        #expect(!ticket.draft.isTouched)
        #expect(ticket.draft.limitPrice != secondLimit)
        ticket.receive(draft: old)
        #expect(ticket.draft == old)
    }

    @Test("Changing the side moves an untouched limit to the other side of the market and keeps a touched one")
    func sideChange() throws {
        var ticket = try Fixture.ticket()
        ticket.chooseSide(.sell)
        #expect(ticket.draft.side == .sell)
        #expect(!ticket.draft.isTouched)
        let sellLimit = try #require(ticket.draft.limitPrice)
        #expect(sellLimit <= 184.14)
        ticket.type("180", in: .limitPrice)
        ticket.chooseSide(.buy)
        #expect(ticket.draft.limitPrice == 180)
        #expect(ticket.draft.isTouched)
        #expect(ticket.side.options.first { $0.isSelected }?.id == OrderSide.buy.rawValue)
    }

    @Test("Settings give a new ticket its stop and target, its size mode, hours and time in force")
    func settingsDefaults() throws {
        var settings = KeelSettings()
        settings.attachBracketByDefault = true
        settings.defaultTradingHours = .extended
        settings.defaultTimeInForce = .gtc
        let ticket = try Fixture.ticket(environment: Fixture.environment(settings: settings))
        let limit = try #require(ticket.draft.limitPrice)
        #expect(ticket.draft.hasBracket)
        #expect(ticket.draft.tif == .gtc)
        #expect(ticket.draft.tradingHours == .extended)
        let stop = try #require(ticket.draft.bracketStopPrice)
        let target = try #require(ticket.draft.bracketTargetPrice)
        #expect(abs(stop - limit * 0.98) < 0.0051)
        #expect(abs((target - limit) - 2 * (limit * 0.02)) < 0.0051)
        #expect(OrderTicketViewModel.distance("3R", entry: 100, risk: 2) == 6)
        #expect(OrderTicketViewModel.distance("$1.50", entry: 100, risk: 2) == 1.5)
        #expect(OrderTicketViewModel.distance("2%", entry: 100, risk: 2) == 2)
        #expect(OrderTicketViewModel.distance("abc", entry: 100, risk: 2) == 0)

        // The option ticket never carries them: IB has no bracket for it here yet.
        let option = try Fixture.ticket(environment: Fixture.environment(Fixture.call(), quote: Fixture.optionQuote(), settings: settings))
        #expect(!option.draft.hasBracket)
        #expect(option.bracket.disabledReason == "Not in the option ticket yet: place the stop as its own order.")
    }

    // MARK: Order Types

    @Test("The stock menu offers eighteen types in six groups, the option menu ten and dims eight with the reason")
    func typeMenu() throws {
        let stock = try Fixture.ticket()
        let entries = stock.type.groups.flatMap(\.entries)
        #expect(stock.type.groups.map(\.title) == ["Basic", "Stops", "Trailing", "If Touched", "Open and Close", "Pegged"])
        #expect(entries.count == 18)
        #expect(entries.allSatisfy { $0.isEnabled })
        #expect(entries.first { $0.isSelected }?.id == .limit)

        let option = try Fixture.ticket(environment: Fixture.environment(Fixture.call(), quote: Fixture.optionQuote()))
        let optionEntries = option.type.groups.flatMap(\.entries)
        #expect(optionEntries.count == 18)
        #expect(optionEntries.filter(\.isEnabled).count == 10)
        func reason(_ id: OrderMenuEntryId) -> String? { optionEntries.first { $0.id == id }?.disabledReason }
        #expect(reason(.midPrice) == "MidPrice is for stocks and ETFs only.")
        #expect(reason(.marketOnOpen)?.hasPrefix("Options cannot use Market on Open") == true)
        #expect(reason(.limitOnClose) == "Options cannot use Limit on Close.")
        #expect(optionEntries.filter { !$0.isEnabled }.allSatisfy { !($0.disabledReason ?? "").isEmpty })
    }

    @Test("A choice that does not fit leaves the draft alone and says why; typing the first letters finds a type")
    func refusedTypeAndTypeSelect() throws {
        var option = try Fixture.ticket(environment: Fixture.environment(Fixture.call(), quote: Fixture.optionQuote()))
        let before = option.draft
        option.chooseType(.midPrice)
        #expect(option.draft == before)
        #expect(option.type.message == TicketNotice("MidPrice is for stocks and ETFs only.", isRefusal: true))
        #expect(option.typeSelect(prefix: "mid") == nil)
        #expect(option.typeSelect(prefix: "st") == .stop)
        #expect(option.typeSelect(prefix: "stop l") == .stopLimit)

        let stock = try Fixture.ticket()
        #expect(stock.typeSelect(prefix: "mid") == .midPrice)
        #expect(stock.typeSelect(prefix: "SNAP TO MA") == .snapToMarket)
        #expect(stock.typeSelect(prefix: "") == nil)
        #expect(stock.typeSelect(prefix: "zz") == nil)

        // In Chinese the menu answers to its Chinese names, and still to the English ones.
        let chinese = try Fixture.ticket(environment: Fixture.environment(language: .simplifiedChinese))
        #expect(chinese.typeSelect(prefix: "\u{8DDF}\u{8E2A}\u{6B62}\u{635F}") == .trailingStop)
        #expect(chinese.typeSelect(prefix: "market") == .market)
    }

    @Test("Choosing a stop limit under the old limit moves the limit and says so")
    func switchNotice() throws {
        var ticket = try Fixture.ticket()
        ticket.type("180", in: .limitPrice)
        ticket.chooseType(.stopLimit)
        #expect(ticket.draft.menuEntryId == .stopLimit)
        let stop = try #require(ticket.draft.stopPrice)
        #expect(stop > 184.12)
        #expect(ticket.draft.limitPrice == stop)
        #expect(ticket.type.message?.isRefusal == false)
        #expect(ticket.type.message?.text.hasPrefix("Limit set to the stop") == true)
        // The next edit takes the message away.
        ticket.chooseHours(.regular)
        ticket.type("186", in: .stopPrice)
        #expect(ticket.type.message == nil)
    }

    @Test("Opening-auction types bring their time in force and give the old one back")
    func openingAuctionTif() throws {
        var ticket = try Fixture.ticket()
        ticket.chooseTimeInForce(.gtc)
        ticket.chooseType(.limitOnOpen)
        #expect(ticket.draft.tif == .opg)
        #expect(ticket.timeInForce.note == "At the open (OPG), part of Limit on Open.")
        #expect(ticket.timeInForce.options.last?.id == TimeInForce.opg.rawValue)
        #expect(ticket.type.message?.text.contains("Your GTC comes back") == true)
        ticket.chooseType(.limit)
        #expect(ticket.draft.tif == .gtc)
        #expect(ticket.type.message?.text == "Time in force back to GTC.")
    }

    // MARK: Rules R1 to R8

    @Test("Each rule of the matrix dims what does not fit and gives its reason")
    func inertReasons() throws {
        // R5: types that only work in regular hours, in Extended hours.
        var ticket = try Fixture.ticket()
        ticket.chooseHours(.extended)
        func typeReason(_ ticket: OrderTicketViewModel, _ id: OrderMenuEntryId) -> String? {
            ticket.type.groups.flatMap(\.entries).first { $0.id == id }?.disabledReason
        }
        #expect(typeReason(ticket, .marketOnClose) == "Market on Close works in regular hours only. Choose Regular hours first.")

        // R4: 24/7 takes limit orders only, with DAY or GTC, without a stop and target.
        ticket.chooseHours(.always)
        #expect(ticket.draft.tradingHours == .always)
        #expect(typeReason(ticket, .stop) == "24/7 takes limit orders only. Choose Regular or Extended hours for a stop.")
        #expect(ticket.timeInForce.options.first { $0.id == "GTC" }?.disabledReason == nil)
        let gtd = ticket.timeInForce.options.first { $0.id == "GTD" }
        #expect(gtd?.disabledReason == "24/7 takes DAY and GTC orders only. Choose Regular or Extended hours for a GTD order.")
        #expect(ticket.bracket.disabledReason?.contains("cannot be attached to a 24/7 order") == true)
        ticket.setBracket(true)
        #expect(!ticket.draft.hasBracket)
        #expect(ticket.message?.isRefusal == true)

        // R6: an auction at the close is a day order.
        var closing = try Fixture.ticket(.marketOnClose)
        closing.chooseTimeInForce(.gtc)
        #expect(closing.draft.tif == .day)
        #expect(closing.message?.text == "Market on Close is a DAY order only.")
        var goodTill = try Fixture.ticket()
        goodTill.chooseTimeInForce(.gtc)
        #expect(typeReason(goodTill, .marketOnClose) == "Market on Close is a DAY order only. Choose DAY first.")

        // R7: fill or kill, for options, takes limit and market only.
        var option = try Fixture.ticket(environment: Fixture.environment(Fixture.call(), quote: Fixture.optionQuote()))
        option.chooseTimeInForce(.fok)
        #expect(option.draft.tif == .fok)
        #expect(typeReason(option, .stop) == "Fill or kill takes Limit and Market orders only. Choose another time in force first.")

        // R8: a trailing order is an exit, so it takes no stop and target.
        var bracketed = try Fixture.ticket()
        bracketed.setBracket(true)
        #expect(typeReason(bracketed, .trailingStop) == "Turn off Stop and target first: a trailing order is already an exit.")
        let trailing = try Fixture.ticket(.trailingStop, side: .sell)
        #expect(trailing.bracket.disabledReason == "A trailing order is already an exit: attach a stop and target to an entry order.")

        // R3: a type that IB does not offer for this contract.
        var limited = try Fixture.environment()
        limited.supportedOrderTypes = ["LMT", "MKT", "STP"]
        let narrow = try Fixture.ticket(environment: limited)
        #expect(typeReason(narrow, .relative) == "Not offered by IBKR for this contract.")

        // R1: a working order keeps its type.
        let working = try Order(orderId: 1, contract: Fixture.nvda(), side: .sell, orderType: "STP", totalQuantity: 600, auxPrice: 172)
        let change = try OrderTicketViewModel(modifying: working, environment: Fixture.environment(held: 600))
        #expect(typeReason(change, .limit) == "A working order keeps its order type: cancel it and place a new order to change it.")
    }

    @Test("An older Gateway and a stock that IBKR does not trade around the clock keep 24/7 out of reach; without an answer nothing is dimmed")
    func aroundTheClockRequirements() throws {
        let old = try Fixture.ticket(environment: Fixture.environment(serverVersion: 227))
        #expect(old.hours.rows.map(\.id) == [.regular, .extended, .always])
        #expect(old.hours.rows.last?.disabledReason == "24/7 needs a newer version of IBKR\u{2019}s program. Update it, or choose Extended hours.")

        let unanswered = try Fixture.ticket()
        #expect(unanswered.hours.rows.allSatisfy { $0.disabledReason == nil })

        var environment = try Fixture.environment()
        environment.aroundTheClock = .notTraded
        let none = try Fixture.ticket(environment: environment)
        #expect(none.hours.rows.last?.disabledReason == "IBKR does not trade this stock 24/7.")
        #expect(none.hours.rows.dropLast().allSatisfy { $0.disabledReason == nil })
        environment.aroundTheClock = .unnamed
        #expect(try Fixture.ticket(environment: environment).hours.rows.last?.disabledReason == nil)
    }

    // MARK: Typed Input

    @Test("Prices accept words and distances, sizes accept k, dollars and percent", arguments: [
        ("bid+0.05", 184.15), ("ask", 184.14), ("mid", 184.12), ("last-1", 183.12), ("184", 184.0), ("+0.5%", 185.04)
    ])
    func forgivingPrices(typed: String, expected: Double) throws {
        var ticket = try Fixture.ticket()
        ticket.type(typed, in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        let price = try #require(ticket.draft.limitPrice)
        #expect(abs(price - expected) < 0.0051, "\(typed) gave \(price)")
        #expect(ticket.footer.reviewDisabledReason == nil)
    }

    @Test("A size reads 1.5k, $5000 and 25%")
    func forgivingSizes() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(held: 600))
        ticket.type("184.00", in: .limitPrice)
        ticket.type("1.5k", in: .size)
        #expect(ticket.commit(.size) == true)
        #expect(ticket.draft.quantity == 1_500)
        #expect(ticket.size.field.help == "1,500 shares")

        ticket.type("$5000", in: .size)
        #expect(ticket.commit(.size) == true)
        #expect(ticket.draft.quantity == 27)
        #expect(ticket.size.field.text == "27")
        #expect(ticket.size.field.help.contains("$5,000.00"))
        #expect(ticket.size.field.help.contains("184.00"))

        ticket.type("25%", in: .size)
        #expect(ticket.commit(.size) == true)
        #expect(ticket.draft.quantity == 150)
        #expect(ticket.size.field.help.contains("600"))

        // Without a position the percentage is one of the buying power.
        var flat = try Fixture.ticket(environment: Fixture.environment(account: Fixture.account(buyingPower: 18_400)))
        flat.type("184", in: .limitPrice)
        flat.type("50%", in: .size)
        #expect(flat.commit(.size) == true)
        #expect(flat.draft.quantity == 50)
    }

    @Test("Text that cannot be read stays in the field with its reason and blocks the review")
    func unreadableInput() throws {
        var ticket = try Fixture.ticket()
        let limit = ticket.draft.limitPrice
        ticket.type("bod+1", in: .limitPrice)
        // Not a word for a price yet: nothing happens before the field is left.
        #expect(ticket.draft.limitPrice == limit)
        #expect(ticket.prices.fields.first?.error == nil)
        #expect(ticket.commit(.limitPrice) == false)
        #expect(ticket.prices.fields.first?.text == "bod+1")
        #expect(ticket.prices.fields.first?.error == "Type a price, or bid, ask, mid, last, +0.5% or \u{2212}1.")
        #expect(ticket.footer.reviewDisabledReason == "Limit: Type a price, or bid, ask, mid, last, +0.5% or \u{2212}1.")
        #expect(ticket.handleKey(KeyInputEvent(key: .return)) == .handled)

        ticket.type("184.5", in: .limitPrice)
        #expect(ticket.draft.limitPrice == 184.5)
        #expect(ticket.handleKey(KeyInputEvent(key: .return)) == .review)

        ticket.type("0", in: .size)
        #expect(ticket.commit(.size) == false)
        #expect(ticket.footer.reviewDisabledReason != nil)

        // No bid: the word says so, and so does its button.
        var halted = try Fixture.ticket(environment: Fixture.environment(quote: Fixture.quote(bid: nil, ask: nil)))
        halted.pick("bid", in: .limitPrice)
        #expect(halted.prices.fields.first?.error == "No bid price right now.")
        #expect(halted.prices.fields.first?.quickPicks.first?.disabledReason == "No bid price right now.")
    }

    @Test("Arrow keys move prices by the price step and sizes by one or a hundred")
    func steps() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        ticket.step(.limitPrice, direction: 1)
        #expect(ticket.draft.limitPrice == 184.01)
        ticket.step(.limitPrice, direction: -1, isLarge: true)
        #expect(abs((ticket.draft.limitPrice ?? 0) - 183.91) < 1e-9)
        ticket.focus(.size)
        #expect(ticket.handleKey(KeyInputEvent(key: .arrowUp, modifiers: [.shift])) == .handled)
        #expect(ticket.draft.quantity == 200)
        #expect(ticket.handleKey(KeyInputEvent(key: .arrowDown)) == .handled)
        #expect(ticket.draft.quantity == 199)

        var trailing = try Fixture.ticket(.trailingStop, side: .sell)
        trailing.type("2.00", in: .trailing)
        trailing.chooseTrailingUnit(.percent)
        #expect(trailing.draft.trailing == .percent(1.09))
        trailing.step(.trailing, direction: 1)
        #expect(trailing.draft.trailing == .percent(1.19))
        trailing.chooseTrailingUnit(.amount)
        #expect(trailing.draft.trailing == .amount(2.19))
    }

    // MARK: Size, Stop and Target

    @Test("Dollars and dollars at risk convert the size; risk without a stop asks for one")
    func sizeModes() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        ticket.chooseSizeMode(.dollars)
        #expect(ticket.draft.dollarAmount == 18_400)
        ticket.type("5000", in: .size)
        #expect(ticket.metrics.shares == 27)
        #expect(ticket.size.line?.text == "= 27 shares. Whole shares only.")

        ticket.chooseSizeMode(.riskDollars)
        #expect(ticket.size.line?.isRefusal == true)
        #expect(ticket.size.addStopTitle != nil)
        #expect(ticket.footer.reviewDisabledReason == "Risk sizing needs a stop away from the entry.")
        ticket.addStop()
        ticket.type("180.00", in: .bracketStop)
        ticket.type("500", in: .size)
        #expect(ticket.metrics.shares == 125)
        #expect(ticket.size.addStopTitle == nil)
        #expect(ticket.footer.reviewDisabledReason == nil)
        #expect(ticket.footer.cells.first { $0.id == "loss" }?.value == "\u{2212}$500.00")
        #expect(ticket.footer.cells.first { $0.id == "loss" }?.tone == .down)
        ticket.type("192.00", in: .bracketTarget)
        #expect(ticket.footer.cells.first { $0.id == "gain" }?.detail == "2.0 R")
        #expect(ticket.bracket.outcomeText == "\u{2212}$500.00 at the stop \u{00B7} +$1,000.00 at the target (2.0 R)")
    }

    @Test("A stop on the wrong side of the entry stops the review and shows beside its field")
    func stopOnTheWrongSide() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        ticket.setBracket(true)
        ticket.type("186", in: .bracketStop)
        #expect(ticket.footer.reviewDisabledReason?.contains("The stop is on the wrong side of the entry.") == true)
        ticket.setBracket(false)
        #expect(ticket.footer.reviewDisabledReason == nil)
        ticket.setBracket(true)
        // Turning it on again brings the stop back as it was left.
        #expect(ticket.draft.bracketStopPrice == 186)
    }

    @Test("Too little buying power is IB's to judge: the ticket says it and still opens the review")
    func buyingPowerIsLeftToIB() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(account: Fixture.account(buyingPower: 10_000)))
        ticket.type("184", in: .limitPrice)
        #expect(ticket.footer.notices.contains(TicketNotice("Not enough buying power for this size.")))
        #expect(ticket.footer.reviewDisabledReason == nil)
    }

    @Test("The trade gate, then the account, then a field: the first reason counts")
    func reviewReasonOrder() throws {
        var environment = try Fixture.environment(gate: Fixture.disconnected)
        environment.ineligibilityReason = "no trading permission"
        var ticket = try Fixture.ticket(environment: environment)
        ticket.type("abc", in: .limitPrice)
        ticket.commit(.limitPrice)
        #expect(ticket.footer.reviewDisabledReason == Fixture.disconnected.reason)
        environment.gate = .allowed
        ticket.receive(environment)
        #expect(ticket.footer.reviewDisabledReason == "IB says your account cannot trade this: no trading permission.")
        environment.ineligibilityReason = nil
        ticket.receive(environment)
        #expect(ticket.footer.reviewDisabledReason?.hasPrefix("Limit: ") == true)
    }

    // MARK: Hours, Time in Force, More From IB

    @Test("The hours rows carry the trade-date bar and the status sentence of the chosen hours")
    func hoursSection() throws {
        var ticket = try Fixture.ticket()
        #expect(ticket.hours.status == "Working now. Ends at 4:00 PM ET.")
        #expect(ticket.hours.tradeDateText == "Trade date Fri, Dec 4")
        let regular = try #require(ticket.hours.bar)
        #expect(regular.segments.filter(\.isCovered).map(\.kind) == [.regular])
        ticket.chooseHours(.extended)
        let extended = try #require(ticket.hours.bar)
        #expect(extended.segments.filter(\.isCovered).count == 4)
        #expect(extended.segments.first { $0.kind == .regular }?.help == "Regular, 9:30 AM to 4:00 PM ET")
        #expect(extended.nowPosition != nil)
        ticket.chooseHours(.always)
        #expect(ticket.hours.bar?.segments.allSatisfy(\.isCovered) == true)
        #expect(ticket.hours.notices.isEmpty)

        // A weekend: the order waits for Monday.
        let saturday = try Fixture.ticket(environment: Fixture.environment(now: Fixture.eastern(2026, 12, 5, 11)))
        #expect(saturday.hours.status.contains("Monday 9:30 AM ET"))
    }

    @Test("Good till date offers ten trading days and keeps the chosen one")
    func goodTillDate() throws {
        var ticket = try Fixture.ticket()
        ticket.chooseTimeInForce(.gtd)
        #expect(ticket.draft.tif == .gtd)
        #expect(ticket.timeInForce.dates.count == 10)
        #expect(ticket.timeInForce.dates.first?.title == "Mon, Dec 7")
        #expect(ticket.goodTillDate == TradeDate(year: 2026, month: 12, day: 11))
        ticket.chooseGoodTillDate(TradeDate(year: 2026, month: 12, day: 9))
        #expect(ticket.timeInForce.dates.filter(\.isSelected).map(\.title) == ["Wed, Dec 9"])
        #expect(ticket.footer.sentence.contains("good till Wed, Dec 9"))
    }

    @Test("IB Adaptive, a condition, a start time and a display size count in the header of their group")
    func moreFromIB() throws {
        var ticket = try Fixture.ticket()
        #expect(ticket.more.header == "More from IB")
        ticket.setAdaptive(true)
        ticket.chooseAdaptivePriority(.patient)
        #expect(ticket.draft.adaptivePriority == .patient)
        #expect(ticket.more.priorities.first { $0.isSelected }?.title == "Patient")
        #expect(ticket.footer.sentence.contains("IB Adaptive (Patient)"))

        ticket.openConditionEditor()
        #expect(ticket.more.editor?.symbolText == "SPY")
        // The price is the user's: it opens empty, with the last one beside it.
        #expect(ticket.more.editor?.priceText == "")
        #expect(ticket.more.editor?.note.text == "Last 612.40")
        #expect(ticket.more.editor?.commitReason != nil)
        // Once a price stood there, an empty field is asked for.
        ticket.updateConditionEditor { $0.priceText = "6" }
        ticket.updateConditionEditor { $0.priceText = "" }
        #expect(ticket.more.editor?.note == TicketNotice("Enter a price.", isRefusal: true))
        #expect(ticket.commitConditionEditor() == false)
        ticket.updateConditionEditor { $0.symbolText = "qqqq" }
        #expect(ticket.more.editor?.note == TicketNotice("Unknown symbol.", isRefusal: true))
        ticket.updateConditionEditor {
            $0.symbolText = "spy"
            $0.priceText = "610"
            $0.operator = .below
        }
        // Return takes the condition, it does not ask for the review.
        #expect(ticket.handleKey(KeyInputEvent(key: .return)) == .handled)
        #expect(ticket.more.conditionText == "Send only when SPY is below 610.00")
        #expect(ticket.footer.sentence.hasSuffix("only if SPY is below 610.00"))

        ticket.type("3:45 pm", in: .goodAfterTime)
        #expect(ticket.commit(.goodAfterTime) == true)
        #expect(ticket.draft.goodAfterTime == "3:45 PM")
        ticket.type("nonsense", in: .goodAfterTime)
        #expect(ticket.commit(.goodAfterTime) == false)
        #expect(ticket.more.goodAfter.error == "Type a time such as 3:45 PM")
        ticket.type("", in: .goodAfterTime)
        #expect(ticket.commit(.goodAfterTime) == true)
        #expect(ticket.draft.goodAfterTime == nil)

        ticket.type("40", in: .displaySize)
        #expect(ticket.more.displaySize.help == "The book shows 40 shares at a time.")
        #expect(ticket.more.header == "More from IB (3 set)")

        // A type that takes no display size: the value stays, with the way out.
        ticket.chooseType(.market)
        #expect(ticket.more.header == "More from IB (3 set, 1 does not fit)")
        #expect(ticket.more.displaySize.error?.hasPrefix("IB takes a display size on Limit orders only.") == true)
        #expect(ticket.footer.reviewDisabledReason != nil)
        ticket.type("", in: .displaySize)
        ticket.commit(.displaySize)
        #expect(ticket.footer.reviewDisabledReason == nil)
        ticket.removeCondition()
        #expect(ticket.more.conditionText == "None: the order works as soon as it is sent.")
    }

    @Test("A stop can be moved once by IB, and only a stop")
    func stopAdjustment() throws {
        var ticket = try Fixture.ticket(.stop, side: .sell, environment: Fixture.environment(held: 600))
        #expect(ticket.more.triggerText == "Triggers on: Last (IBKR default for stocks)")
        ticket.type("190", in: .adjustTrigger)
        ticket.type("184.50", in: .adjustStop)
        #expect(ticket.more.adjustmentNote == "At 190.00, IBKR moves this stop to 184.50 (once).")
        #expect(ticket.draft.adjustableStop == OneTimeStopAdjustment(triggerPrice: 190, adjustedStopPrice: 184.5))
        let limit = try Fixture.ticket()
        #expect(limit.more.adjustment.first?.lockedReason == "One-time stop adjustment: for stop orders only.")
        #expect(limit.more.triggerText == nil)
    }

    // MARK: Changing a Working Order

    @Test("A working order opens with its prices, and the review waits for a change")
    func modify() throws {
        let order = try Order(
            orderId: 4_021,
            contract: Fixture.nvda(),
            side: .sell,
            orderType: "STP",
            totalQuantity: 600,
            filledQuantity: 100,
            auxPrice: 172,
            tif: .gtc
        )
        var ticket = try OrderTicketViewModel(modifying: order, environment: Fixture.environment(held: 600))
        #expect(ticket.header.title == "Modify: Sell stop 172.00")
        #expect(ticket.draft.stopPrice == 172)
        #expect(ticket.footer.changes.isEmpty)
        #expect(ticket.footer.reviewTitle == "Review Change\u{2026}")
        #expect(ticket.footer.reviewDisabledReason == ticket.footer.emptyText)
        // A change has one button for giving it up, as in the prototype.
        #expect(ticket.footer.clearTitle == nil)
        #expect(ticket.footer.discardTitle == "Discard Change")

        // Side, type and hours stay; what IB ignores on a working order is locked.
        ticket.chooseSide(.buy)
        #expect(ticket.draft.side == .sell)
        #expect(ticket.side.options.first { $0.id == OrderSide.buy.rawValue }?.disabledReason != nil)
        ticket.chooseType(.limit)
        #expect(ticket.draft.menuEntryId == .stop)
        #expect(ticket.hours.rows.map(\.id) == [.regular])
        #expect(ticket.more.goodAfter.lockedReason == "IBKR ignores changes to these on a working order.")
        #expect(ticket.size.modes.map(\.title) == ["Shares", "$", "Risk $"])

        ticket.type("175.50", in: .stopPrice)
        ticket.type("400", in: .size)
        #expect(ticket.patch.stopPrice == 175.5)
        #expect(ticket.patch.quantity == 400)
        #expect(ticket.patch.limitPrice == nil)
        #expect(ticket.footer.changes == [
            OrderChangeRow(id: "stopPrice", label: "Stop price", before: "172.00", after: "175.50"),
            OrderChangeRow(id: "quantity", label: "Quantity", before: "600", after: "400")
        ])
        #expect(ticket.footer.reviewDisabledReason == nil)

        ticket.type("100", in: .size)
        #expect(ticket.footer.reviewDisabledReason == "The quantity must be more than the 100 already filled.")
        ticket.chooseTimeInForce(.ioc)
        #expect(ticket.draft.tif == .ioc)
        _ = ticket.clear()
        #expect(ticket.patch.isEmpty)
        #expect(ticket.draft.stopPrice == 172)
    }

    @Test("Each kind of working order comes back into the ticket with the prices of its type")
    func modifyKeepsEveryPrice() throws {
        let quote = Fixture.quote()
        for entry in OrderMenu.entries {
            for side in [OrderSide.buy, .sell] {
                let fresh = OrderDraft.fresh(contract: try Fixture.nvda(), side: side, menuType: entry.id, quote: quote)
                let order = try fresh.toOrder(orderId: 7, resolvedUnits: 100, quote: quote)
                let back = OrderTicketViewModel.draft(for: order)
                #expect(back.menuEntryId == entry.id, "\(entry.label)")
                #expect(back.side == side)
                #expect(back.limitPrice == order.relevantLimitPrice, "\(entry.label)")
                #expect(back.tif == order.tif, "\(entry.label)")
                let ticket = try OrderTicketViewModel(modifying: order, environment: Fixture.environment(held: 600))
                #expect(ticket.patch.isEmpty, "\(entry.label)")
            }
        }
    }

    // MARK: Chart Lines

    @Test("Dragging a line writes its field, and the field moves the line back")
    func dragLimitLine() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        #expect(ticket.chart.line(.entry)?.label == "Buy limit 184.00 \u{00B7} 100")
        #expect(ticket.drag(.entry, to: 182.537) == true)
        #expect(ticket.draft.limitPrice == 182.54)
        #expect(ticket.prices.fields.first?.text == "182.54")
        #expect(ticket.chart.line(.entry)?.price == 182.54)
        ticket.type("181.25", in: .limitPrice)
        #expect(ticket.chart.line(.entry)?.price == 181.25)
        #expect(ticket.drag(.entry, to: .nan) == false)
        #expect(ticket.drag(.entry, to: -4) == false)
        #expect(ticket.drag(.bracketStop, to: 170) == false)
        #expect(ticket.draft.limitPrice == 181.25)
    }

    @Test("A line put at a height of the chart comes back to that height, to half a price step")
    func dragThroughTheChart() throws {
        let bars = (0..<60).map { index in
            Bar(
                timestamp: Fixture.now.addingTimeInterval(Double(index - 60) * 300),
                open: 183 + Double(index % 7) * 0.3,
                high: 185.5,
                low: 181.5,
                close: 183.2 + Double(index % 5) * 0.3,
                volume: 1_000 + index
            )
        }
        let frame = ChartGeometry.frame(bars: bars, box: ChartBox(width: 420, height: 300))
        var ticket = try Fixture.ticket()
        ticket.setBracket(true)
        for fraction in stride(from: 0.1, through: 0.9, by: 0.1) {
            let y = frame.plot.minY + frame.plot.height * fraction
            #expect(ticket.drag(.entry, to: frame.price(atY: y)) == true)
            let line = try #require(ticket.chart.line(.entry))
            let step = abs(frame.y(forPrice: line.price) - frame.y(forPrice: line.price + 0.01))
            #expect(abs(frame.y(forPrice: line.price) - y) <= step / 2 + 0.01)
        }
    }

    @Test("Every type draws its own lines, and each line that can be dragged leads to a field and back")
    func dragEveryLine() throws {
        for entry in OrderMenu.entries {
            for side in [OrderSide.buy, .sell] {
                let start = try Fixture.ticket(entry.id, side: side, environment: Fixture.environment(held: 600))
                for line in start.chart.lines where line.isDraggable {
                    var ticket = start
                    let away = line.price > 184.12 ? 1.0 : -1.0
                    let target = ((line.price + away * 0.75) * 100).rounded() / 100
                    #expect(ticket.drag(line.id, to: target) == true, "\(entry.label) \(line.id)")
                    let moved = try #require(ticket.chart.line(line.id))
                    #expect(abs(moved.price - target) < 0.0101, "\(entry.label) \(side) \(line.id): \(moved.price) for \(target)")
                    #expect(ticket.draft.isTouched)
                }
            }
        }
        let limitOnClose = try Fixture.ticket(.limitOnClose)
        #expect(limitOnClose.chart.line(.entry)?.isDraggable == true)
        let market = try Fixture.ticket(.market)
        #expect(market.chart.line(.marker)?.isDraggable == false)
        #expect(market.chart.line(.marker)?.label == "Market \u{2248} 184.14")
        let open = try Fixture.ticket(.marketOnOpen)
        #expect(open.chart.lines.isEmpty)
        #expect(open.chart.cornerNote == "No price line: it takes the auction price.")
    }

    @Test("The trailing line keeps its unit: dollars stay dollars, percent stays percent")
    func dragTrailingLine() throws {
        var ticket = try Fixture.ticket(.trailingStop, side: .sell, environment: Fixture.environment(held: 600))
        ticket.type("2.00", in: .trailing)
        #expect(ticket.chart.line(.trailing)?.price == 182.12)
        #expect(ticket.drag(.trailing, to: 180.12) == true)
        #expect(ticket.draft.trailing == .amount(4))
        #expect(ticket.chart.line(.trailing)?.price == 180.12)
        #expect(ticket.chart.zones.first?.kind == .trail)
        ticket.chooseTrailingUnit(.percent)
        #expect(ticket.drag(.trailing, to: 184.12 * 0.97) == true)
        #expect(ticket.draft.trailing == .percent(3))
        #expect(ticket.prices.fields.first { $0.id == .trailing }?.label == "Trailing %")
        // On top of the last price there is no trail.
        #expect(ticket.drag(.trailing, to: 184.12) == false)

        // A trailing stop limit: the second line sets the offset of its limit.
        var limited = try Fixture.ticket(.trailingStopLimit, side: .sell, environment: Fixture.environment(held: 600))
        limited.type("2.00", in: .trailing)
        #expect(limited.drag(.limit, to: 181.62) == true)
        #expect(limited.draft.limitOffset == 0.5)
        #expect(limited.chart.line(.limit)?.price == 181.62)
    }

    @Test("The stop and target lines move their fields and their zones say what is at stake")
    func dragBracket() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        ticket.setBracket(true)
        #expect(ticket.drag(.bracketStop, to: 181.996) == true)
        #expect(ticket.draft.bracketStopPrice == 182)
        #expect(ticket.drag(.bracketTarget, to: 189) == true)
        #expect(ticket.draft.bracketTargetPrice == 189)
        #expect(ticket.chart.line(.bracketStop)?.label == "Stop 182.00 \u{00B7} \u{2212}$200")
        #expect(ticket.chart.line(.bracketTarget)?.label == "Target 189.00 \u{00B7} +2.5 R")
        #expect(ticket.chart.zones.map(\.kind) == [.loss, .gain])
        #expect(ticket.bracket.fields.map(\.text) == ["182.00", "189.00"])
        #expect(ticket.chart.lines.allSatisfy { $0.priceLevel.price == $0.price })
    }

    @Test("A76: while the price is empty or no number the chart says what the field says, and counts nothing with the last good price")
    func chartWithoutAPrice() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        ticket.setBracket(true)
        _ = ticket.drag(.bracketStop, to: 182)
        _ = ticket.drag(.bracketTarget, to: 189)
        #expect(ticket.chart.cornerNote == nil && ticket.chart.zones.count == 2)
        for text in ["", "abc"] {
            ticket.type(text, in: .limitPrice)
            ticket.commit(.limitPrice)
            let field = try #require(ticket.prices.fields.first { $0.id == .limitPrice })
            #expect(field.error != nil && ticket.chart.cornerNote == field.error, "\(text)")
            #expect(ticket.chart.line(.entry) == nil && ticket.chart.zones.isEmpty, "\(text)")
            #expect(!ticket.chart.lines.contains { $0.label.contains("$") || $0.label.contains(" R") }, "\(ticket.chart.lines.map(\.label))")
        }
        ticket.type("184.00", in: .limitPrice)
        ticket.commit(.limitPrice)
        #expect(ticket.chart.cornerNote == nil && ticket.chart.line(.bracketStop)?.label == "Stop 182.00 \u{00B7} \u{2212}$200")

        // A stop limit names the one of its two prices that is missing; the other line stays.
        var stopLimit = try Fixture.ticket(.stopLimit)
        stopLimit.type("186", in: .stopPrice)
        stopLimit.type("", in: .limitPrice)
        stopLimit.commit(.limitPrice)
        #expect(stopLimit.chart.cornerNote == "Enter a limit price." && stopLimit.chart.lines.map(\.id) == [.trigger])
        // A price on the wrong side of the market is a price: its line stands there and needs no other word.
        stopLimit.type("170", in: .stopPrice)
        stopLimit.type("171", in: .limitPrice)
        #expect(stopLimit.chart.cornerNote == nil && stopLimit.chart.lines.count == 2)
    }

    // MARK: Options

    @Test("An option ticket counts whole contracts and shows IB's figures instead of a book")
    func optionTicket() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(Fixture.call(), quote: Fixture.optionQuote()))
        #expect(ticket.header.title == "Buy NVDA Dec 11 185 Call")
        #expect(ticket.header.optionFigures == "IV 48.8% \u{00B7} Delta 0.52 \u{00B7} 7 days left")
        #expect(ticket.size.field.label == "Contracts")
        #expect(ticket.size.modes.isEmpty)
        #expect(ticket.draft.quantity == 1)
        ticket.type("5.00", in: .limitPrice)
        ticket.type("3", in: .size)
        #expect(ticket.size.line?.text == "= $1,500.00 (5.00 \u{00D7} 100 \u{00D7} 3)")
        #expect(ticket.footer.cells.first { $0.id == "position" }?.value == "3 contracts")
        ticket.type("1.5", in: .size)
        #expect(ticket.commit(.size) == false)
        ticket.type("$500", in: .size)
        #expect(ticket.commit(.size) == false)
        ticket.type("2", in: .size)
        #expect(ticket.commit(.size) == true)
        let quote = try #require(ticket.optionQuote)
        #expect(quote.rows.map(\.value) == ["4.90", "5.10", "5.00", "4.95", "12,400", "8,120", "48.8%", "0.52"])
        #expect(ticket.chart.cornerNote == "Option prices are not drawn on the stock chart.")
        #expect(ticket.hours.rows.isEmpty)
        #expect(ticket.hours.notices.contains { $0.text == "Options trade in regular hours only." })

        // Writing a call: the margin is IB's to say.
        ticket.chooseSide(.sell)
        #expect(ticket.footer.cells.first { $0.id == "margin" }?.value == "In the review")
    }

    // MARK: Words

    @Test("The English sentence is the domain's own, for every type, side, time in force and hours")
    func sentenceParity() throws {
        let quote = Fixture.quote()
        let phrases = TradingPhrases(now: Fixture.now)
        var count = 0
        for entry in OrderMenu.entries {
            for side in [OrderSide.buy, .sell] {
                for hours in TradingHoursChoice.allCases {
                    for tif in entry.allowedStockTifs {
                        var draft = OrderDraft.fresh(contract: try Fixture.nvda(), side: side, menuType: entry.id, quote: quote)
                        draft.tif = tif
                        draft.tradingHours = hours
                        draft.goodTillDate = tif == .gtd ? "Wed, Dec 9" : nil
                        for (moment, algorithm) in [(Fixture.now, nil), (Fixture.eastern(2026, 12, 5, 11), "Adaptive")] {
                            draft.algoStrategy = algorithm
                            let schedule = SessionSchedule.usEquities
                            let expected = OrderDescriber.sentence(
                                draft,
                                context: OrderDescriptionContext(quote: quote, now: moment, schedule: schedule)
                            )
                            let written = phrases.sentence(for: draft, quantity: 100, quote: quote, schedule: schedule, now: moment)
                            #expect(written == expected)
                            count += 1
                        }
                    }
                }
            }
        }
        #expect(count > 500)
    }

    @Test("How an order ended is said in the language of the app", arguments: [
        "Cancelled by Trader", CompletedOrder.expiredWithItsDay, CompletedOrder.expiredOnItsDate, "Expired",
        "Cancelled by IBKR: the other side of the bracket filled", "Cancelled by IBKR: order condition met",
        "Cancelled by IBKR: Early session ended at 9:00 PM ET", "Cancelled by IBKR: opening auction ended without a fill",
        "Cancelled by IBKR: Fill or Kill could not fill in full at once", "Cancelled by IBKR: Immediate or Cancel could not fill at once",
        "Cancelled by IBKR: Immediate or Cancel remainder"
    ])
    func endsAreTranslated(words: String) {
        let shown = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now).line(words)
        #expect(shown != words && !shown.contains("Cancelled") && !shown.contains("Expired"), "\(shown)")
    }

    @Test("N49, N50: every notification of every kind of order is written in one language", arguments: OrderMenuEntryId.allCases)
    func noticesOfOrders(type: OrderMenuEntryId) throws {
        for isOption in [false, true] {
            let contract = try isOption ? Fixture.call() : Fixture.nvda(), quote = isOption ? Fixture.optionQuote() : Fixture.quote()
            for side in [OrderSide.buy, .sell] {
                let draft = OrderDraft.fresh(contract: contract, side: side, menuType: type, quote: quote)
                for news in [OrderNotice.News.placed, .changed, .cancelled, .expired, .changeRefused, .rejected, .notArrived] {
                    let notice = OrderNotice(news, draft, quote: quote, detail: "Expired at the end of the day (DAY order).", cancelledBefore: [draft])
                    let english = TradingPhrases(localizer: .english, now: Fixture.now)
                    let title = english.title(of: notice), body = english.body(of: notice, at: Fixture.now)
                    let isNamed = news != .notArrived
                    #expect(!isNamed || title.contains("NVDA"), "\(title)")
                    let item = NotificationItem(
                        id: "n", timestamp: Fixture.now, kind: news == .rejected ? .reject : .order, title: title, body: body, order: notice
                    )
                    let reader = EngineText(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now)
                    let shown = [reader.title(of: item), reader.body(of: item)]
                    #expect(shown.allSatisfy { !$0.isEmpty && EnglishLeftovers.words(in: $0).isEmpty }, "\(shown)")
                    #expect(!isNamed || shown[0].contains("NVDA") && shown[0].contains(KeelFormat.integer(draft.quantity)), "\(shown[0])")
                    let kept = try JSONDecoder().decode(NotificationItem.self, from: JSONEncoder().encode(item))
                    #expect(kept.order == notice)
                    let same = EngineText(localizer: .english, now: Fixture.now)
                    #expect(same.title(of: item) == title && same.body(of: item) == body)
                }
            }
        }
    }

    @Test("No explanation of the rules is left in English in the other languages")
    func explanationsAreTranslated() throws {
        let phrases = TradingPhrases(now: Fixture.now)
        var missing: Set<String> = []
        var seen: Set<String> = []
        func check(_ text: String?) {
            guard let text, !text.isEmpty, seen.insert(text).inserted else { return }
            missing.formUnion(phrases.untranslated(in: text))
        }
        let moments = [
            Fixture.now,
            Fixture.eastern(2026, 12, 3, 20, 30),
            Fixture.eastern(2026, 12, 3, 22),
            Fixture.eastern(2026, 12, 4, 5),
            Fixture.eastern(2026, 12, 4, 17),
            Fixture.eastern(2026, 12, 5, 11),
            Fixture.eastern(2026, 12, 6, 18, 30),
            Fixture.eastern(2026, 11, 27, 12, 30)
        ]
        let quote = Fixture.quote()
        let optionQuote = Fixture.optionQuote()
        let contracts = [
            try Fixture.nvda(),
            try Fixture.call(),
            try Contract.option(underlying: "SPY", expiry: "20261211", strike: 610, right: .put)
        ]
        for moment in moments {
            for contract in contracts {
                let schedule = contract.sessionSchedule()
                for choice in TradingHoursChoice.allCases + [.earlyVenueOnly] {
                    check(schedule.hint(for: choice, on: schedule.tradeDate(at: moment)))
                    TimeInForce.allCases.forEach { check(schedule.statusSentence(choice: choice, tif: $0, now: moment)) }
                }
            }
        }
        #expect(seen.count > 40)
        for moment in [moments[0], moments[1], moments[5]] {
            for contract in contracts.prefix(2) {
                let isOption = contract.kind == .option
                let price = isOption ? optionQuote : quote
                for held in [0, 600] {
                    var environment = try Fixture.environment(contract, quote: price, held: held, now: moment)
                    environment.serverVersion = moment == Fixture.now ? 214 : 228
                    for entry in OrderMenu.entries {
                        for side in [OrderSide.buy, .sell] {
                            let fresh = OrderDraft.fresh(contract: contract, side: side, menuType: entry.id, quote: price)
                            for choice in TradingHoursChoice.allCases {
                                for tif in TimeInForce.allCases {
                                    var draft = fresh
                                    draft.tradingHours = choice
                                    draft.tif = tif
                                    draft.hasBracket = !isOption && choice != .regular
                                    draft.displaySize = 500
                                    draft.algoStrategy = "Adaptive"
                                    draft.goodAfterTime = "3:45 PM"
                                    draft.quantity = 900
                                    draft.conditions = tif == .gtc ? [OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 610)] : []
                                    draft.cancelCondition = tif == .ioc ? OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 610) : nil
                                    draft.adjustableStop = tif == .day ? OneTimeStopAdjustment(triggerPrice: 190, adjustedStopPrice: 185) : nil
                                    let ticket = OrderTicketViewModel(draft: draft, environment: environment)
                                    let metrics = ticket.metrics
                                    metrics.problems.forEach(check)
                                    metrics.fieldProblems.forEach { check($0.text) }
                                    metrics.warnings.forEach { check($0.text) }
                                    check(metrics.fieldSummaryLine)
                                    let inert = metrics.validation.inert
                                    inert.types.values.forEach(check)
                                    inert.hours.values.forEach(check)
                                    inert.tifs.values.forEach(check)
                                    [inert.bracket, inert.algo, inert.sendCondition, inert.cancelCondition, inert.iceberg, inert.adjustableStop, inert.goodAfterTime].forEach(check)
                                    metrics.validation.warnings.forEach { check($0.text) }
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(missing.isEmpty, "\(missing.sorted().prefix(20).joined(separator: "\n"))")

        // Filled in, no English word is left either: days, times, order types and directions are written anew.
        for language in EnglishLeftovers.scripts {
            let reader = TradingPhrases(localizer: Localizer(language: language), now: Fixture.now)
            let leftovers = seen.filter { !EnglishLeftovers.words(in: reader.text($0)).isEmpty }
            #expect(leftovers.isEmpty, "\(language): \(leftovers.sorted().prefix(12).map { "\($0) -> \(reader.text($0))" }.joined(separator: "\n"))")
        }
    }

    @Test("In Chinese the whole window speaks Chinese, with the figures untouched")
    func chineseWindow() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(held: 600, language: .simplifiedChinese))
        ticket.type("184.00", in: .limitPrice)
        #expect(ticket.header.title == "\u{4E70}\u{5165} NVDA")
        #expect(ticket.footer.sentence == "\u{4E70}\u{5165} 100 \u{80A1} NVDA\u{FF0C}\u{9650}\u{4EF7} 184.00\u{FF0C}\u{5F53}\u{65E5}\u{6709}\u{6548}\u{FF0C}\u{5E38}\u{89C4}\u{65F6}\u{6BB5}\u{FF08}\u{81F3}\u{7F8E}\u{4E1C} 4:00 PM\u{FF09}")
        #expect(ticket.hours.status == "\u{73B0}\u{5728}\u{6709}\u{6548}\u{3002}\u{7F8E}\u{4E1C} 4:00 PM \u{7ED3}\u{675F}\u{3002}")
        #expect(ticket.footer.reviewTitle == "\u{590D}\u{6838}…")
        ticket.chooseHours(.always)
        #expect(ticket.type.groups.flatMap(\.entries).first { $0.id == .stop }?.disabledReason?.contains("24/7 \u{53EA}\u{63A5}\u{53D7}\u{9650}\u{4EF7}\u{5355}") == true)
        #expect(ticket.chart.line(.entry)?.label == "\u{4E70}\u{5165}\u{9650}\u{4EF7} 184.00 \u{00B7} 100")
        ticket.type("bid+0.05", in: .limitPrice)
        ticket.commit(.limitPrice)
        #expect(ticket.prices.fields.first?.help == "+0.05\u{FF0C}\u{76F8}\u{5BF9} \u{4E70}\u{4EF7} 184.10")
    }

    @Test("A14: the strip under the ticket shows the commission as the range that the review shows")
    func commissionRange() throws {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        let cell = try #require(ticket.footer.cells.first { $0.id == "commission" })
        #expect(cell.value.hasPrefix("Est. $"))
        #expect(cell.value.contains(" \u{2013} $"))

        let estimate = TicketCalculator.estimateWhatIf(ticket.draft, quote: ticket.environment.quote, account: ticket.environment.account)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [])
        review.receive(preview: OrderWhatIfPreview(commissionMin: estimate.commissionMin, commissionMax: estimate.commissionMax))
        #expect(review.preview.lines.first { $0.id == "commission" }?.value == cell.value)
    }

    @Test("B and S choose the side outside a text field; Esc closes the editor before the window")
    func keys() throws {
        var ticket = try Fixture.ticket()
        #expect(ticket.handleKey(KeyInputEvent(key: .character("S"))) == .handled)
        #expect(ticket.draft.side == .sell)
        #expect(ticket.handleKey(KeyInputEvent(key: .character("B"), isEditingText: true)) == .ignored)
        #expect(ticket.draft.side == .sell)
        #expect(ticket.handleKey(KeyInputEvent(key: .character("B"))) == .handled)
        #expect(ticket.draft.side == .buy)
        ticket.openConditionEditor()
        #expect(ticket.handleKey(KeyInputEvent(key: .escape)) == .handled)
        #expect(ticket.conditionEditor == nil)
        #expect(ticket.handleKey(KeyInputEvent(key: .escape)) == .close)
        #expect(ticket.handleKey(KeyInputEvent(key: .return, modifiers: [.command])) == .ignored)
        #expect(ticket.handleKey(KeyInputEvent(key: .return)) == .review)
    }
}

// MARK: - Review

extension TradingFixture {
    /// What a Gateway answers for a stock order in regular hours.
    static func preview(
        suggestedSize: Double? = nil,
        warning: String? = nil,
        rejectReason: String? = nil,
        outsideInitial: Double? = nil
    ) -> OrderWhatIfPreview {
        OrderWhatIfPreview(
            initMarginBefore: 90_000,
            initMarginChange: 4_603,
            initMarginAfter: 94_603,
            maintMarginBefore: 80_000,
            maintMarginChange: 4_142.7,
            maintMarginAfter: 84_142.7,
            equityWithLoanBefore: 250_000,
            equityWithLoanChange: -1,
            equityWithLoanAfter: 249_999,
            initMarginAfterOutsideRth: outsideInitial,
            commissionMin: 1,
            commissionMax: 1.3,
            suggestedSize: suggestedSize,
            warningText: warning,
            rejectReason: rejectReason
        )
    }

    static func workingOrder(
        id: Int = 4_021,
        side: OrderSide = .sell,
        type: String = "STP",
        quantity: Int = 600,
        filled: Int = 0,
        aux: Double? = 172,
        limit: Double? = nil,
        clientId: Int = 0,
        parentId: Int? = nil,
        reference: String? = nil,
        status: IBOrderStatus = .submitted,
        contract: Contract? = nil
    ) throws -> Order {
        try Order(
            orderId: id,
            clientId: clientId,
            parentId: parentId,
            contract: try contract ?? nvda(),
            side: side,
            orderType: type,
            totalQuantity: Decimal(quantity),
            filledQuantity: Decimal(filled),
            limitPrice: limit,
            auxPrice: aux,
            tif: .gtc,
            orderRef: reference,
            status: status
        )
    }

    /// A review whose preview has come and whose 0.6 seconds are over.
    static func ready(_ review: OrderReviewViewModel) -> OrderReviewViewModel {
        var review = review
        review.receive(preview: preview())
        review.advanceTime(by: 0.6)
        return review
    }
}

@Suite("KeelCore T18 — in-window review")
struct OrderReviewTests {
    typealias Fixture = TradingFixture

    private func review(
        _ type: OrderMenuEntryId = .limit,
        side: OrderSide = .buy,
        held: Int = 0,
        workingOrders: [Order] = [],
        account: AccountFigures? = nil,
        language: SupportedLanguage = .english,
        edit: (inout OrderTicketViewModel) -> Void = { _ in }
    ) throws -> OrderReviewViewModel {
        let environment = try Fixture.environment(held: held, language: language, account: account)
        var ticket = try Fixture.ticket(type, side: side, environment: environment)
        edit(&ticket)
        return OrderReviewViewModel.order(in: ticket, workingOrders: workingOrders)
    }

    // MARK: Arming

    @Test("Confirm needs the preview and 0.6 seconds, in either order, and hands the order over once")
    func arming() throws {
        var review = try review()
        #expect(review.kind == .place)
        #expect(review.title == "Review Order")
        #expect(review.modeTag == "PAPER")
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.footer.statusText == "Waiting for the IB preview\u{2026}")
        #expect(review.preview.askingText == "Asking IBKR\u{2026}")
        #expect(review.confirm() == nil)

        review.receive(preview: Fixture.preview())
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.footer.statusText == "Confirm arms in a moment\u{2026}")
        review.advanceTime(by: 0.59)
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.handleKey(KeyInputEvent(key: .return)) == .ignored)
        review.advanceTime(by: 0.01)
        #expect(review.footer.isConfirmEnabled)
        #expect(review.footer.statusText.isEmpty)
        #expect(review.footer.confirmHelp == "Send to IBKR (Return)")
        #expect(review.handleKey(KeyInputEvent(key: .return)) == .confirm)
        #expect(review.handleKey(KeyInputEvent(key: .return, modifiers: [.command])) == .ignored)

        guard case .place(let request)? = review.confirm() else {
            Issue.record("An armed review hands over its order")
            return
        }
        #expect(request.contract.symbol == "NVDA")
        #expect(request.side == .buy)
        #expect(request.quantity == 100)
        #expect(request.limitPrice == 184.14)
        #expect(request.accountId == "DU0000000")
        #expect(review.footer.confirmTitle == "Sending\u{2026}")
        #expect(!review.footer.isCancelEnabled)
        #expect(review.handleKey(KeyInputEvent(key: .escape)) == .ignored)
        #expect(review.confirm() == nil)
    }

    @Test("The review runs on the clock: it arms 600 ms after it opened and sends only then")
    @MainActor
    func sessionOnTheTestClock() async throws {
        let clock = TestClock()
        var sent: [OrderReviewSubmission] = []
        let session = OrderReviewSession(review: try review(), clock: clock, actions: .init(
            preview: { _ in Fixture.preview() },
            send: { sent.append($0) }
        ))
        session.start()
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleepers(atLeast: 1)
        try await settle { session.review.preview.askingText == nil }
        clock.advance(by: .milliseconds(599))
        await session.confirm()
        #expect(sent.isEmpty)
        #expect(!session.review.footer.isConfirmEnabled)
        clock.advance(by: .milliseconds(1))
        try await settle { session.review.footer.isConfirmEnabled }
        await session.confirm()
        #expect(sent.count == 1)
        #expect(session.outcome == .sent(
            text: "Sent to IBKR: Buy 100 NVDA, limit 184.14, day order, regular hours (until 4:00 PM ET)."
        ))
        await session.confirm()
        #expect(sent.count == 1)
        #expect(clock.pendingSleeperCount == 0)
    }

    @Test("A review that was cancelled sends nothing and drops the answers that come later")
    @MainActor
    func cancelledSession() async throws {
        let clock = TestClock()
        var sent = 0
        let session = OrderReviewSession(review: try review(), clock: clock, actions: .init(
            preview: { _ in Fixture.preview() },
            send: { _ in sent += 1 }
        ))
        session.start()
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleepers(atLeast: 1)
        session.cancel()
        #expect(session.outcome == .cancelled)
        clock.advance(by: .seconds(2))
        try await settle { clock.pendingSleeperCount == 0 }
        #expect(!session.review.footer.isConfirmEnabled)
        await session.confirm()
        #expect(sent == 0)
    }

    @Test("A refusal while sending keeps the sheet open with IBKR's own reason")
    @MainActor
    func refusedWhileSending() async throws {
        let clock = TestClock()
        let session = OrderReviewSession(review: try review(), clock: clock, actions: .init(
            preview: { _ in Fixture.preview() },
            send: { _ in throw BrokerError.orderRejected(code: 201, reason: "The contract is not available for short sale.") }
        ))
        session.start()
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(by: .milliseconds(600))
        try await settle { session.review.footer.isConfirmEnabled }
        await session.confirm()
        #expect(session.outcome == nil)
        #expect(session.review.preview.refusalText == "Rejected by IBKR: The contract is not available for short sale.")
        // It was sent, and IBKR refused it: no preview that says it cannot be sent (REH-O8).
        #expect(session.review.preview.caption == "IBKR refused the order")
        #expect(session.review.preview.cannotSendText == nil)
        #expect(!session.review.footer.isConfirmEnabled)
        #expect(session.review.footer.isCancelEnabled)
    }

    @MainActor
    private func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<2_000 {
            if condition() { return }
            await Task.yield()
        }
        #expect(condition())
    }

    @Test("The trade gate holds Confirm back with its own reason, and lets it go again")
    func gate() throws {
        var review = Fixture.ready(try review())
        #expect(review.footer.isConfirmEnabled)
        var environment = try Fixture.environment()
        environment.gate = Fixture.disconnected
        review.receive(environment)
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.footer.statusText == Fixture.disconnected.reason)
        #expect(review.confirm() == nil)
        environment.gate = .allowed
        review.receive(environment)
        #expect(review.footer.isConfirmEnabled)
    }

    // MARK: Warnings

    @Test("Warnings that must be ticked hold Confirm back until each one is ticked", arguments: [
        (OrderMenuEntryId.market, "W1", "Market order: it fills at whatever price is there."),
        (.marketOnOpen, "W2", "Market on Open: it fills at the opening price, whatever it is."),
        (.marketOnClose, "W2", "Market on Close: it fills at the closing price, whatever it is.")
    ])
    func mustTick(type: OrderMenuEntryId, id: String, text: String) throws {
        var review = Fixture.ready(try review(type))
        let warning = try #require(review.warnings.first { $0.id == id })
        #expect(warning.text == text)
        #expect(warning.mustTick)
        #expect(!warning.isTicked)
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.footer.statusText == "Tick each warning to confirm.")
        review.toggleWarning(id)
        #expect(review.warnings.first { $0.id == id }?.isTicked == true)
        #expect(review.footer.isConfirmEnabled)
        review.toggleWarning(id)
        #expect(!review.footer.isConfirmEnabled)
    }

    @Test("Each warning of the matrix appears where it belongs, and only the dangerous ones ask for a tick")
    func warningMatrix() throws {
        func warning(_ id: String, in review: OrderReviewViewModel) -> OrderReviewWarningRow? {
            review.warnings.first { $0.id == id }
        }
        // W4: the trigger is reached already.
        let touched = try review(.marketIfTouched, side: .sell, held: 600) { $0.type("184.00", in: .triggerPrice) }
        #expect(warning("W4", in: touched)?.text
            == "The trigger 184.00 is already reached (last 184.12): this becomes a market order at once.")
        #expect(warning("W4", in: touched)?.mustTick == true)
        let touchedLimit = try review(.limitIfTouched, side: .sell, held: 600) {
            $0.type("184.00", in: .triggerPrice)
            $0.type("183.90", in: .limitPrice)
        }
        #expect(warning("W4", in: touchedLimit)?.text.hasSuffix("this becomes a limit order at once.") == true)
        #expect(warning("W4", in: touchedLimit)?.mustTick == false)
        // W5: the limit lies on the wrong side of the stop.
        let stopLimit = try review(.stopLimit, side: .buy) {
            $0.type("188.00", in: .stopPrice)
            $0.type("187.50", in: .limitPrice)
        }
        #expect(warning("W5", in: stopLimit)?.text == "The limit 187.50 is under the stop 188.00: "
            + "after the trigger it fills only if the price comes back to 187.50.")
        #expect(warning("W5", in: stopLimit)?.mustTick == false)
        // W6: closing auctions have a cut-off.
        #expect(warning("W6", in: try review(.limitOnClose))?.mustTick == false)
        // W8: a cap under the market waits.
        let capped = try review(.relative) { $0.type("183.00", in: .priceCap) }
        #expect(warning("W8", in: capped)?.text == "The price cap 183.00 is under the bid (184.10): it waits until the bid falls to it.")
        // Hours.
        let extended = try review { $0.chooseHours(.extended) }
        #expect(warning("hours", in: extended)?.mustTick == false)
        #expect(Fixture.ready(extended).footer.isConfirmEnabled)
        // Short sales, large orders and a live account.
        let short = try review(side: .sell, held: 60)
        #expect(warning("short", in: short)?.text == "Sells 40 more than you hold: that part is a short sale.")
        #expect(warning("short", in: short)?.mustTick == true)
        let large = try review { $0.type("400", in: .size) }
        #expect(warning("size", in: large)?.text == "Large order: 29.5% of net liquidation.")
        #expect(warning("size", in: large)?.mustTick == true)
        let live = try review(account: Fixture.account(id: "U0000000", mode: .live))
        #expect(warning("live", in: live)?.text == "LIVE account: this order trades real money.")
        #expect(live.modeTag == "LIVE")
        #expect(live.footer.confirmTitle == "Confirm on LIVE")
        #expect(!Fixture.ready(live).footer.isConfirmEnabled)
    }

    @Test("An index can never be confirmed, whatever is ticked")
    func indexIsBlocked() throws {
        let index = try Contract.index("SPX")
        let environment = try Fixture.environment(index)
        let draft = OrderDraft.fresh(contract: index, side: .buy, menuType: .limit, quote: Fixture.quote())
        let review = Fixture.ready(OrderReviewViewModel.order(in: OrderTicketViewModel(draft: draft, environment: environment)))
        #expect(review.warnings.map(\.isBlocking) == [true])
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.footer.statusText == review.warnings.first?.text)
    }

    @Test("Orders that fit one by one but not together warn before more is sold than held")
    func workingOrdersTogether() throws {
        let stop = try Fixture.workingOrder(quantity: 600)
        let review = try review(side: .sell, held: 600, workingOrders: [stop])
        let warning = try #require(review.warnings.first { $0.id == "working" })
        #expect(warning.mustTick)
        #expect(warning.text == "With your working orders (Sell stop 172.00 \u{00D7} 600) this sells 100 more than you hold: "
            + "that part would be a short sale.")
        let filled = try Fixture.workingOrder(quantity: 600, filled: 600, status: .filled)
        #expect(try self.review(side: .sell, held: 600, workingOrders: [filled]).warnings.isEmpty)
    }

    @Test("A stop and its target cancel each other: together they are one order, and children wait for their entry")
    func linkedOrders() throws {
        func linked(_ id: Int, _ quantity: Int, group: String?, parentId: Int? = nil) throws -> Order {
            try Order(
                orderId: id, parentId: parentId, contract: Fixture.nvda(), side: .sell, orderType: "LMT",
                totalQuantity: Decimal(quantity), limitPrice: 200, tif: .gtc, ocaGroup: group
            )
        }
        func working(_ orders: [Order], held: Int = 600) throws -> String? {
            try review(side: .sell, held: held, workingOrders: orders).warnings.first { $0.id == "working" }?.text
        }
        #expect(try working([linked(1, 500, group: "a"), linked(2, 500, group: "a")]) == nil)
        #expect(try working([linked(1, 500, group: "a"), linked(2, 500, group: "b")])?.contains("sells 500 more") == true)
        let entry = try Fixture.workingOrder(id: 9, side: .buy, type: "LMT", quantity: 600, aux: nil, limit: 180)
        #expect(try working([entry, linked(1, 600, group: "a", parentId: 9), linked(2, 600, group: "a", parentId: 9)]) == nil)

        // Changing the stop of a pair does not count its target, and what was filled already is not sold again.
        let account = try Fixture.account(netLiquidation: 1_000_000)
        let stop = try Order(
            orderId: 1, contract: Fixture.nvda(), side: .sell, orderType: "STP",
            totalQuantity: 600, filledQuantity: 100, auxPrice: 172, tif: .gtc, ocaGroup: "a"
        )
        var ticket = try OrderTicketViewModel(modifying: stop, environment: Fixture.environment(held: 500, account: account))
        ticket.type("175.50", in: .stopPrice)
        let change = OrderReviewViewModel.order(in: ticket, workingOrders: [stop, try linked(2, 500, group: "a")])
        #expect(change.warnings.isEmpty)
    }

    @Test("IBKR's own warning comes into the sheet as a line to tick, and a second preview without it takes it away")
    func previewWarning() throws {
        var review = try review()
        review.advanceTime(by: 1)
        review.receive(preview: Fixture.preview(warning: "This order will be held until the open."))
        let warning = try #require(review.warnings.first { $0.id == "preview" })
        #expect(warning.text == "IB preview: This order will be held until the open.")
        #expect(!review.footer.isConfirmEnabled)
        review.toggleWarning("preview")
        #expect(review.footer.isConfirmEnabled)
        review.receive(preview: Fixture.preview())
        #expect(review.warnings.isEmpty)
        #expect(review.footer.isConfirmEnabled)
    }

    // MARK: Preview

    @Test("The preview shows each margin before, its change and after, and the commission")
    func previewFigures() throws {
        let review = Fixture.ready(try review())
        let preview = review.preview
        #expect(preview.caption == "IB preview")
        #expect(preview.marginHeads == ["Before", "Change", "After"])
        #expect(preview.marginRows.map(\.label) == ["Initial margin", "Maintenance margin", "Equity with loan"])
        #expect(preview.marginRows.first == OrderReviewMarginRow(
            id: "initial", label: "Initial margin", before: "90,000.00", change: "+4,603.00", after: "94,603.00"
        ))
        #expect(preview.marginRows.last?.change == "\u{2212}1.00")
        #expect(preview.lines == [OrderReviewRow(id: "commission", label: "Commission", value: "Est. $1.00 \u{2013} $1.30")])
        #expect(preview.outsideHoursText == nil)
        #expect(preview.refusalText == nil)

        // A first answer without margins says so instead of showing zeros.
        var bare = try self.review()
        bare.receive(preview: OrderWhatIfPreview(commission: 1))
        #expect(bare.preview.marginRows.isEmpty)
        #expect(bare.preview.lines.map(\.value) == ["Est. $1.00", "IBKR sent no margin change for this order"])
    }

    @Test("Outside regular hours the sheet shows the margin IBKR sent for them, and no line when it sent none")
    func outsideHoursMargin() throws {
        var review = try review { $0.chooseHours(.extended) }
        review.receive(preview: Fixture.preview(outsideInitial: 96_904.5))
        #expect(review.preview.outsideHoursText == "Margin outside regular hours (IBKR estimate): $96,904.50 initial")
        review.receive(preview: Fixture.preview())
        #expect(review.preview.outsideHoursText == nil)
    }

    @Test("24/7 is refused with 10378; Extended hours repair it, and the preview is asked again")
    @MainActor
    func hoursFix() async throws {
        let clock = TestClock()
        var asked: [TradingHoursChoice] = []
        let session = OrderReviewSession(
            review: try review { $0.chooseHours(.always) },
            clock: clock,
            actions: .init(
                preview: { request in
                    asked.append(request.tradingHours)
                    if request.tradingHours == .always { throw BrokerError.notTradedAroundTheClock() }
                    return Fixture.preview()
                },
                send: { _ in }
            )
        )
        session.start()
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(by: .seconds(1))
        try await settle { session.review.preview.refusalText != nil }
        let refused = session.review
        #expect(refused.preview.refusalText == HoursSentences.alwaysRefused10378)
        #expect(refused.preview.fixes.map(\.id) == [.extended])
        #expect(refused.preview.fixes.map(\.title) == ["Use Extended hours"])
        #expect(refused.preview.cannotSendText == nil)
        #expect(!refused.footer.isConfirmEnabled)
        #expect(refused.footer.statusText.isEmpty)

        session.useHours(.regular)
        #expect(session.review == refused)
        session.useHours(.extended)
        #expect(session.review.preview.askingText != nil)
        #expect(!session.review.footer.isConfirmEnabled)
        #expect(session.review.ticket?.draft.tradingHours == .extended)
        #expect(session.review.sentence.contains("extended hours"))
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleepers(atLeast: 1)
        try await settle { session.review.preview.askingText == nil }
        #expect(!session.review.footer.isConfirmEnabled)
        clock.advance(by: .milliseconds(600))
        try await settle { session.review.footer.isConfirmEnabled }
        #expect(asked == [.always, .extended])
    }

    @Test("A smaller size suggested by IBKR can be taken, and the order is reviewed again with it")
    func suggestedSize() throws {
        var review = try review { $0.type("400", in: .size) }
        review.receive(preview: Fixture.preview(suggestedSize: 250))
        review.advanceTime(by: 0.6)
        #expect(review.preview.suggestionText == "IBKR suggests at most 250 shares")
        #expect(review.preview.useSuggestionTitle == "Use This Size")
        #expect(review.useSuggestedSize() == true)
        #expect(review.previewRequest?.quantity == 250)
        #expect(review.preview.askingText != nil)
        #expect(!review.footer.isConfirmEnabled)
        // A suggestion that is not smaller is no suggestion.
        review.receive(preview: Fixture.preview(suggestedSize: 250))
        #expect(review.preview.suggestionText == nil)
        #expect(review.useSuggestedSize() == false)
    }

    // MARK: Contents

    @Test("The sheet says the whole order, what is sent with it and what is at stake")
    func bracketNotes() throws {
        let review = try review { ticket in
            ticket.type("184.00", in: .limitPrice)
            ticket.setBracket(true)
            ticket.type("180.32", in: .bracketStop)
            ticket.type("191.36", in: .bracketTarget)
        }
        #expect(review.sentence.hasPrefix("Buy 100 NVDA, limit 184.00"))
        #expect(review.notes == [
            "Sent with it as attached orders, good till cancelled: Sell stop 180.32, then limit 180.32 and Sell limit 191.36. "
                + "When one fills, the other is cancelled. Once reached, the stop sells at 180.32 or higher only. "
                + "If the price falls through it, the order may stay unfilled.",
            "At the stop: \u{2212}$368.00 \u{00B7} At the target: +$736.00 (Keel estimate from the limit price)"
        ])
        let bracket = try #require(review.previewRequest?.bracket)
        #expect(bracket.stopPrice == 180.32)
        #expect(bracket.stopOrderType == "STP LMT")
        #expect(bracket.stopLimitPrice == 180.32)
        #expect(bracket.targetPrice == 191.36)
    }

    @Test("The rows of a stop say what triggers it and what follows")
    func detailRows() throws {
        let stop = try review(.stop, side: .sell, held: 600) { $0.type("180.00", in: .stopPrice) }
        #expect(stop.details.map(\.label) == ["Stop", "Then", "Triggers on"])
        #expect(stop.details.map(\.value) == [
            "180.00, 2.2 % below the last price (184.12)", "a market order", "Last (IBKR default for stocks)"
        ])
        #expect(try review().details.isEmpty)
    }

    @Test("The hours line keeps the trade-date bar for stocks and the plain sentence for options")
    func hoursSection() throws {
        let stock = try review()
        #expect(stock.hours?.bar != nil)
        #expect(stock.hours?.status == "Working now. Ends at 4:00 PM ET.")
        #expect(stock.hours?.isWaiting == false)
        var saturday = try Fixture.ticket(environment: Fixture.environment(now: Fixture.eastern(2026, 12, 5, 11)))
        saturday.chooseHours(.extended)
        #expect(OrderReviewViewModel.order(in: saturday).hours?.isWaiting == true)

        let environment = try Fixture.environment(Fixture.call(), quote: Fixture.optionQuote(), held: 2)
        let option = OrderReviewViewModel.order(in: try Fixture.ticket(environment: environment))
        #expect(option.hours?.bar == nil)
        #expect(option.hours?.status.isEmpty == false)
        #expect(option.sentence.hasPrefix("Buy 1 NVDA Dec 11 185 Call"))
    }

    // MARK: Changing a Working Order

    @Test("A change shows before and after, sends only what changed, and keeps the hours")
    func modify() throws {
        let order = try Fixture.workingOrder(filled: 100)
        let child = try Fixture.workingOrder(id: 4_022, type: "LMT", aux: nil, limit: 200, parentId: 4_021)
        let account = try Fixture.account(netLiquidation: 1_000_000)
        var ticket = try OrderTicketViewModel(modifying: order, environment: Fixture.environment(held: 600, account: account))
        ticket.type("175.50", in: .stopPrice)
        ticket.type("400", in: .size)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [order, child])
        #expect(review.kind == .modify)
        #expect(review.title == "Review Change")
        #expect(review.changes.map(\.after) == ["175.50", "400"])
        #expect(review.notes == [
            "IBKR should change its attached stop and target to \u{00D7} 400 too: look at them after the change.",
            HoursSentences.workingOrderKeepsHours
        ])
        review.receive(preview: Fixture.preview())
        review.advanceTime(by: 0.6)
        guard case .modify(let id, let patch)? = review.confirm() else {
            Issue.record("A change is sent as a change")
            return
        }
        #expect(id == order.id)
        #expect(patch.stopPrice == 175.5)
        #expect(patch.quantity == 400)
        #expect(patch.limitPrice == nil)
        #expect(patch.tradingHours == nil)
    }

    @Test("A change waits when the order was filled or cancelled in the meantime")
    func modifyOfAnOrderThatIsGone() throws {
        let order = try Fixture.workingOrder()
        let account = try Fixture.account(netLiquidation: 1_000_000)
        var ticket = try OrderTicketViewModel(modifying: order, environment: Fixture.environment(held: 600, account: account))
        ticket.type("175.50", in: .stopPrice)
        var review = Fixture.ready(OrderReviewViewModel.order(in: ticket, workingOrders: [order]))
        #expect(review.footer.isConfirmEnabled)
        review.receive(try Fixture.environment(held: 600), workingOrders: [])
        #expect(!review.footer.isConfirmEnabled)
        #expect(review.footer.statusText == "Not changed: the order is no longer working.")
        // Without a change there is nothing to send.
        let unchanged = try OrderTicketViewModel(modifying: order, environment: Fixture.environment(held: 600))
        var empty = Fixture.ready(OrderReviewViewModel.order(in: unchanged, workingOrders: [order]))
        #expect(empty.confirm() == nil)
    }

    // MARK: Closing a Position

    @Test("Closing sells all of it at the bid, cancels Keel's own orders on it and says what it realizes")
    func close() throws {
        let stop = try Fixture.workingOrder()
        let foreign = try Fixture.workingOrder(id: 0, type: "LMT", aux: nil, limit: 200, clientId: 7)
        let result = OrderReviewViewModel.close(
            environment: try Fixture.environment(held: 600),
            workingOrders: [stop, foreign]
        )
        var review = try result.get()
        #expect(review.kind == .close)
        #expect(review.title == "Close Position")
        #expect(review.sentence.hasPrefix("Sell 600 NVDA, limit 184.10"))
        // What it cancels stands in the line to tick, and only there (A87, REH-O33).
        #expect(review.notes == [
            "Realizes about +$4,740.00 at this price (Keel estimate)."
        ])
        // The cancel must be ticked; closing is no short sale.
        let ids = review.warnings.map(\.id)
        #expect(ids.contains(OrderReviewViewModel.cancelledOrdersId))
        #expect(!ids.contains("short"))
        #expect(review.warnings.first?.text == "Closing cancels your Sell stop 172.00 \u{00D7} 600 on NVDA.")
        let request = try #require(review.previewRequest)
        #expect(request.closesPosition)
        #expect(request.cancelsWorkingOrderIds == [stop.id])
        #expect(request.side == .sell)
        #expect(request.quantity == 600)

        // The position changed while the sheet was open.
        review.receive(try Fixture.environment(held: 500))
        #expect(review.footer.statusText
            == "Not sent: your NVDA position changed while the sheet was open. Review it again.")
    }

    @Test("A part of a position can be closed and leaves the other orders alone")
    func closePart() throws {
        let stop = try Fixture.workingOrder()
        let environment = try Fixture.environment(held: 600)
        let part = try OrderReviewViewModel.close(
            quantity: 200, limitPrice: 185, environment: environment, workingOrders: [stop]
        ).get()
        #expect(part.previewRequest?.quantity == 200)
        #expect(part.previewRequest?.limitPrice == 185)
        #expect(part.previewRequest?.cancelsWorkingOrderIds == [])
        #expect(part.notes == ["Realizes about +$1,760.00 at this price (Keel estimate)."])

        // A short position is bought back at the ask; a rise costs.
        let short = try OrderReviewViewModel.close(environment: Fixture.environment(held: -100)).get()
        #expect(short.previewRequest?.side == .buy)
        #expect(short.previewRequest?.limitPrice == 184.14)
        #expect(short.notes == ["Realizes about \u{2212}$794.00 at this price (Keel estimate)."])
    }

    @Test("Closing refuses what is not held, a size beyond it, and a second closing order")
    func closeRefusals() throws {
        func reason(_ quantity: Int?, held: Int, orders: [Order] = []) throws -> String? {
            let environment = try Fixture.environment(held: held)
            guard case .failure(let refusal) = OrderReviewViewModel.close(
                quantity: quantity, environment: environment, workingOrders: orders
            ) else { return nil }
            return refusal.text
        }
        #expect(try reason(nil, held: 0) == "You hold no NVDA.")
        #expect(try reason(601, held: 600) == "The quantity must be a whole number from 1 to 600.")
        #expect(try reason(0, held: 600) == "The quantity must be a whole number from 1 to 600.")
        let closing = try Fixture.workingOrder(type: "LMT", aux: nil, limit: 184, reference: OrderReviewViewModel.closingReference)
        #expect(try reason(nil, held: 600, orders: [closing]) == "A closing order for NVDA is already working.")
        #expect(try reason(nil, held: 600) == nil)
    }

    // MARK: Combinations

    private func spread(limit: Double? = nil) throws -> ComboReviewSubject {
        let long = StrategyLeg.option(
            right: .call, strike: 185, quantity: 1, price: 5, bid: 4.9, ask: 5.1,
            impliedVolatility: 0.488, dte: 7, expiryId: "20261211", symbol: "NVDA"
        )
        let short = StrategyLeg.option(
            right: .call, strike: 195, quantity: -1, price: 1.5, bid: 1.4, ask: 1.6,
            impliedVolatility: 0.46, dte: 7, expiryId: "20261211", symbol: "NVDA"
        )
        let legs = [long, short]
        let summary = StrategyCalculator.evaluate(legs: legs, spot: 184.12, iv: 0.488, dte: 7)
        var draft = OrderDraft.fresh(contract: try Fixture.nvda(), side: .buy, menuType: .limit, quote: Fixture.quote())
        draft.comboLegs = [
            try ComboOrderLeg(conId: 1, ratio: 1, side: .buy, contract: Fixture.call(185)),
            try ComboOrderLeg(conId: 2, ratio: 1, side: .sell, contract: Fixture.call(195))
        ]
        draft.quantity = 1
        draft.limitPrice = limit ?? 3.5
        draft.comboName = "Bull call spread"
        return ComboReviewSubject(draft: draft, legs: legs, summary: summary)
    }

    @Test("A combination shows its legs and its worst and best case; without a Gateway preview Keel estimates")
    func combo() throws {
        var review = OrderReviewViewModel.combination(try spread(), environment: try Fixture.environment())
        #expect(review.title == "Review Combo")
        #expect(review.legs.map(\.sideText) == ["Buy", "Sell"])
        #expect(review.legs.map(\.instrumentText) == ["NVDA Dec 11 185 Call", "NVDA Dec 11 195 Call"])
        #expect(review.legs.map(\.priceText) == ["5.00", "1.50"])
        #expect(review.comboFigures == [
            OrderReviewRow(id: "net", label: "Net debit", value: "$350.00"),
            OrderReviewRow(id: "loss", label: "Largest loss", value: "\u{2212}$350.00"),
            OrderReviewRow(id: "gain", label: "Largest gain", value: "+$650.00")
        ])
        #expect(review.hours == nil)
        review.receive(previewFailure: BrokerError.comboWhatIfUnsupported(message: "Couldn't request what-if margin information for combo orders."))
        review.advanceTime(by: 0.6)
        #expect(review.preview.caption == "IB preview (Keel estimate of the combination)")
        #expect(review.preview.lines.first?.value == "$350.00")
        #expect(review.preview.lines.last?.value == "Est. $1.30 \u{2013} $2.20")
        #expect(review.footer.isConfirmEnabled)
        guard case .place(let request)? = review.confirm() else {
            Issue.record("A combination is placed as one order")
            return
        }
        #expect(request.comboLegs.count == 2)
        #expect(request.limitPrice == 3.5)
    }

    @Test("A net price far from the market must be ticked only when it costs the user")
    func comboNetWarning() throws {
        let environment = try Fixture.environment()
        func warning(_ limit: Double) throws -> OrderReviewWarningRow? {
            OrderReviewViewModel.combination(try spread(limit: limit), environment: environment).warnings.first { $0.id == "net" }
        }
        #expect(try warning(3.6) == nil)
        let dear = try #require(try warning(4.2))
        #expect(dear.text.hasPrefix("The net debit 4.20 is 20"))
        #expect(dear.text.hasSuffix("above the market (3.50)."))
        #expect(dear.mustTick)
        #expect(try warning(2.8)?.mustTick == false)
    }

    // MARK: Exercise

    @Test("An exercise is an instruction with its effect on shares and cash, and needs no preview")
    func exercise() throws {
        let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .put)
        var environment = try Fixture.environment(put, quote: Fixture.optionQuote(), held: 2)
        // Supply a live in-the-money stock price (165 < 170 strike, worth $500 > $490 bid) so no price/loss/sale tick is required (A180).
        environment.conditionQuotes[try Fixture.nvda().id] = Fixture.quote(last: 165)
        environment.sharesBesideExercise = SharesBesideExercise(held: 100)
        var review = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: environment).get()
        #expect(review.title == "Exercise Option")
        #expect(review.sentence == "Exercise 1 NVDA Dec 11 170 P: sells 100 NVDA at 170.00")
        #expect(review.exerciseRows.first?.value
            == "Sent to IB as an instruction.\nYou sell 100 NVDA at 170.00: cash rises by $17,000.00.")
        #expect(review.previewRequest == nil)
        #expect(!review.footer.isConfirmEnabled)
        review.advanceTime(by: 0.6)
        #expect(review.footer.isConfirmEnabled)
        #expect(review.confirm() == .exercise(OptionExerciseRequest(
            accountId: "DU0000000", contract: put, action: .exercise, quantity: 1
        )))

        let lapse = try OrderReviewViewModel.exercise(.lapse, environment: environment).get()
        #expect(lapse.sentence == "Let lapse 2 NVDA Dec 11 170 P")
        #expect(lapse.preview.lines.map(\.value) == ["None"])
        #expect(lapse.exerciseRows.first?.label == "Do not exercise (lapse)")
    }

    @Test("N63: exercising against the market and letting money lapse are warned of with the loss in dollars", arguments: [
        (170.0, OptionRight.put, OptionExerciseAction.exercise, "brings $1,412.00 less"),
        (185.0, .call, .exercise, "pays $88.00 more"), (170.0, .call, .lapse, "gives away $1,412.00"),
        (170.0, .call, .exercise, nil), (185.0, .call, .lapse, nil)
    ] as [(Double, OptionRight, OptionExerciseAction, String?)])
    func exerciseWarnings(strike: Double, right: OptionRight, action: OptionExerciseAction, loss: String?) throws {
        let option = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: right)
        var environment = try Fixture.environment(option, quote: Fixture.optionQuote(), held: 1)
        environment.conditionQuotes[try Fixture.nvda().id] = Fixture.quote()
        let review = try OrderReviewViewModel.exercise(action, quantity: 1, environment: environment).get()
        let warning = review.warnings.first { $0.id == "exerciseLoss" }
        #expect((warning != nil) == (loss != nil))
        if let loss { #expect(warning?.text.contains(loss) == true && warning?.mustTick == true, "\(warning?.text ?? "none")") }
    }

    @Test("Only a held long option can be exercised")
    func exerciseRefusals() throws {
        func reason(_ contract: Contract, held: Int) throws -> String? {
            let environment = try Fixture.environment(contract, quote: Fixture.optionQuote(), held: held)
            guard case .failure(let refusal) = OrderReviewViewModel.exercise(.exercise, environment: environment) else { return nil }
            return refusal.text
        }
        #expect(try reason(Fixture.call(), held: -1) == "Only a long option can be exercised: you are short this contract.")
        #expect(try reason(Fixture.call(), held: 0) == "You hold none of this contract.")
        #expect(try reason(Fixture.nvda(), held: 100) == "Only an option contract can be exercised.")
        #expect(try reason(Fixture.call(), held: 1) == nil)
    }

    // MARK: Cancelling an Order

    @Test("The cancel alert names the order in one sentence and can rest for the day")
    func cancelAlert() throws {
        let order = try Fixture.workingOrder()
        let alert = CancelOrderAlerts.single(
            order, quote: Fixture.quote(), schedule: .usEquities, now: Fixture.now, localizer: .english
        )
        #expect(alert.kind == .cancelSingleOrder(orderId: order.id))
        #expect(alert.title == "Cancel this order?")
        #expect(alert.message.hasPrefix("Sell 600 NVDA, stop 172.00"))
        #expect(alert.message.hasSuffix(". It may still fill until IBKR confirms the cancel."))
        #expect(alert.buttons.map(\.title) == ["Keep Order", "Cancel Order"])
        #expect(alert.buttons.map(\.role) == [.cancel, .destructive])
        #expect(alert.suppressionLabel == "Do not ask again today")
        #expect(!alert.isSuppressionChecked)
        let all = CancelOrderAlerts.all(count: 4, localizer: .english)
        #expect(all.title == "Cancel all 4 working orders?")
        #expect(all.suppressionLabel == nil)
        #expect(CancelOrderAlerts.all(count: 1, localizer: .english).buttons.first?.title == "Keep Order")
    }

    // MARK: Languages

    @Test("No row, warning or reason of the review is left in English in the other languages")
    func translations() throws {
        var missing: Set<String> = []
        var seen: Set<String> = []
        let phrases = TradingPhrases(localizer: .english, now: Fixture.now)
        func check(_ text: String?) {
            guard let text, text.contains(where: \.isLetter), seen.insert(text).inserted else { return }
            missing.formUnion(phrases.untranslated(in: text))
        }
        let quote = Fixture.quote()
        let optionQuote = Fixture.optionQuote()
        let stock = try Fixture.nvda()
        let option = try Fixture.call()
        let moments = [Fixture.now, Fixture.eastern(2026, 12, 4, 15, 57), Fixture.eastern(2026, 12, 5, 11), Fixture.eastern(2026, 11, 27, 11)]
        for contract in [stock, option] {
            let price = contract.kind == .option ? optionQuote : quote
            let schedule = contract.sessionSchedule()
            for held in [0, 60, 600] {
                let position = held == 0 ? nil : try Position(contract: contract, quantity: Decimal(held), averagePrice: 100)
                for entry in OrderMenu.entries.map(\.id) {
                    for side in [OrderSide.buy, .sell] {
                        for shift in [-2.0, 0, 2] {
                            for hours in [TradingHoursChoice.regular, .extended] {
                                var draft = OrderDraft.fresh(contract: contract, side: side, menuType: entry, quote: price)
                                draft.quantity = 700
                                draft.tradingHours = hours
                                draft.limitPrice = draft.limitPrice.map { $0 + shift }
                                draft.triggerPrice = draft.triggerPrice.map { $0 + shift * 3 }
                                draft.priceCap = shift == 0 ? nil : price.last.map { $0 + shift }
                                if entry == .relative { draft.offsetValue = shift == 0 ? 0.02 : 0.05 }
                                for moment in moments {
                                    let context = OrderDescriptionContext(quote: price, now: moment, schedule: schedule)
                                    for row in OrderDescriber.reviewRows(draft, context: context) {
                                        check(row.label)
                                        check(row.value)
                                    }
                                }
                                for mode in AccountMode.allCases {
                                    OrderDescriber.warnings(
                                        draft,
                                        quoteAtReview: price,
                                        position: position,
                                        context: ReviewWarningContext(accountNetLiquidation: 250_000, accountMode: mode)
                                    ).forEach { check($0.text) }
                                }
                            }
                        }
                    }
                }
            }
        }
        // Every state of the arming line.
        let tick = ReviewWarning(id: "x", text: "", mustTick: true)
        for state in [
            ReviewArmingState(warnings: [], isSending: true),
            ReviewArmingState(warnings: [], previewPhase: .asking),
            ReviewArmingState(warnings: [], previewPhase: .refused),
            ReviewArmingState(warnings: []),
            ReviewArmingState(warnings: [tick], elapsedSeconds: 1),
            ReviewArmingState(warnings: [], elapsedSeconds: 1)
        ] { check(state.statusReason) }
        #expect(seen.count > 80)
        #expect(missing.isEmpty, "\(missing.sorted().prefix(30).joined(separator: "\n"))")
        for language in EnglishLeftovers.scripts {
            let reader = TradingPhrases(localizer: Localizer(language: language), now: Fixture.now)
            let leftovers = seen.filter { !EnglishLeftovers.words(in: reader.text($0)).isEmpty }
            #expect(leftovers.isEmpty, "\(language): \(leftovers.sorted().prefix(12).map { "\($0) -> \(reader.text($0))" }.joined(separator: "\n"))")
        }
    }

    @Test("In Chinese the review speaks Chinese, with IBKR's own words untouched")
    func chineseReview() throws {
        var review = try review(.market, language: .simplifiedChinese)
        #expect(review.title == "\u{590D}\u{6838}\u{8BA2}\u{5355}")
        #expect(review.sentence.hasPrefix("\u{4E70}\u{5165} 100 \u{80A1} NVDA"))
        #expect(review.footer.statusText == "\u{6B63}\u{5728}\u{7B49}\u{5F85} IB \u{9884}\u{89C8}…")
        review.receive(preview: Fixture.preview(rejectReason: "No security definition found."))
        #expect(review.preview.refusalText == "\u{88AB} IBKR \u{62D2}\u{7EDD}\u{FF1A}No security definition found\u{3002}")
        let closing = try OrderReviewViewModel.close(
            environment: Fixture.environment(held: 600, language: .simplifiedChinese),
            workingOrders: [Fixture.workingOrder()]
        ).get()
        #expect(closing.warnings.first?.text.contains("\u{5E73}\u{4ED3}\u{4F1A}\u{64A4}\u{9500}\u{4F60}\u{7684}") == true)
        #expect(closing.warnings.allSatisfy { EnglishLeftovers.words(in: $0.text).isEmpty })
        #expect(closing.notes.allSatisfy { EnglishLeftovers.words(in: $0).isEmpty })
    }
}

// MARK: - The Store's Side

/// A started store on the canonical afternoon, with the simulated broker behind it.
@MainActor
enum TradingStoreFixture {
    static func run(
        likeGateway: Bool = false, login: [AccountNumber] = [], _ body: (KeelStore, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, gatewayRun: likeGateway ? .likeGateway : GatewayRun(), isLikeGateway: likeGateway
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        if !login.isEmpty { await store.gatewaySignsIn(to: login) }
        do {
            try await body(store, clock)
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    static func settle(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<4_000 {
            if condition() { return }
            await Task.yield()
        }
    }

    /// Waits for the preview, lets the 0.6 seconds pass, ticks the warnings: what a user does before Confirm.
    static func arm(_ session: OrderReviewSession, _ clock: TestClock) async {
        await settle { session.review.arming.previewPhase != .asking }
        for _ in 0..<5 where session.review.arming.elapsedSeconds < 0.6 {
            session.noteDrawn(version: session.contentVersion, isVisible: true)
            // The session's own timer has to be asleep before the clock moves.
            for _ in 0..<20 { await Task.yield() }
            clock.advance(seconds: 0.6)
            await settle { session.review.arming.elapsedSeconds >= 0.6 }
        }
        for warning in session.review.warnings where warning.mustTick && !warning.isTicked { session.toggleWarning(warning.id) }
    }
}

@Suite("KeelCore T18 — orders through the store")
@MainActor
struct OrderStoreTests {
    typealias Fixture = TradingStoreFixture

    private func note(_ store: KeelStore, _ area: UndoArea) -> InlineNote? { store.undoSnapshot.note(for: area) }

    // MARK: Drafts

    @Test("A draft belongs to its contract: another one parks it, coming back resumes it, an untouched one is not kept")
    func draftLifecycle() async throws {
        try await Fixture.run { store, _ in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            #expect(!ticket.draft.isTouched)
            #expect(ticket.draft.limitPrice != nil)
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            #expect(note(store, KeelStore.draftNotes) == nil)

            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            ticket = try #require(store.orderTicket())
            ticket.type("250", in: .size)
            #expect(ticket.commit(.size) == true)
            store.updateOrderDraft(ticket.draft)
            #expect(store.isActiveOrderDraftTouched)

            let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
            #expect(await store.openOrderTicket(for: aapl, side: .sell))
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.parkedOrderDraftsByKey.values.map(\.quantity) == [250])

            let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
            #expect(await store.openOrderTicket(for: nvda, side: .buy))
            #expect(store.activeOrderDraft?.quantity == 250)
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            await store.closeOrderWindow()
            #expect(store.overlays.sheet == nil)
            #expect(note(store, KeelStore.draftNotes)?.text == "Draft kept: NVDA")
            #expect(note(store, KeelStore.draftNotes)?.detail == "Open its order window to continue")
        }
    }

    @Test("A45: the state of an auction order has no English day in Chinese")
    func auctionStateInChinese() {
        let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: TradingFixture.now)
        let state = phrases.text("Waits for the opening auction (Monday 9:30 AM ET).")
        #expect(!state.contains("Monday") && state.contains("9:30 AM"), "\(state)")
    }

    @Test("N57: an order good till a date works until the end of that day")
    func goodTillDateEnds() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        var ticket = try TradingFixture.ticket()
        ticket.type("120", in: .limitPrice)
        _ = ticket.commit(.limitPrice)
        ticket.chooseTimeInForce(.gtd)
        ticket.chooseGoodTillDate(TradeDate(year: 2026, month: 12, day: 7))
        let order = try await broker.placeOrder(BrokerOrderRequest(draft: ticket.draft))
        #expect(order.goodTillDate == "20261207")
        for (day, hour, works) in [(4, 16, true), (7, 15, true), (7, 16, false)] {
            clock.setNow(TradeDate(year: 2026, month: 12, day: day).easternDate(hour: hour, minute: 5))
            await broker.stepTick()
            #expect(await broker.openOrders().contains { $0.id == order.id } == works, "Dec \(day), \(hour):05")
        }
        #expect(await broker.completedOrders().contains { $0.id == order.id && $0.outcome == .expired })
        await broker.disconnect()
    }

    @Test("Discard and Clear can be undone")
    func discardAndClear() async throws {
        try await Fixture.run { store, _ in
            let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.chooseType(.stop)
            store.updateOrderDraft(ticket.draft)
            await store.clearOrderDraft()
            #expect(store.activeOrderDraft?.orderType == "LMT")
            #expect(note(store, KeelStore.draftNotes)?.text == "Cleared the NVDA ticket.")
            #expect(await store.performUndo())
            #expect(store.activeOrderDraft?.orderType == "STP")

            await store.closeOrderWindow()
            await store.discardOrderDraft(contractId: nvda.id)
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            #expect(note(store, KeelStore.draftNotes)?.text == "Discarded the NVDA draft.")
            #expect(note(store, KeelStore.draftNotes)?.undoLabel == "Discard Draft")
            #expect(await store.performUndo())
            #expect(store.parkedOrderDraftsByKey[nvda.id]?.orderType == "STP")
            #expect(await store.performRedo())
            #expect(store.parkedOrderDraftsByKey.isEmpty)
        }
    }

    @Test("The ticket takes hours, size and bracket from Settings, and IBKR's price steps and order types")
    func ticketDefaults() async throws {
        try await Fixture.run { store, _ in
            let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
            #expect(await store.openOrderTicket(for: nvda, side: .buy))
            let ticket = try #require(store.orderTicket())
            #expect(ticket.draft.tradingHours == store.settings.defaultTradingHours)
            #expect(ticket.draft.hasBracket == store.settings.attachBracketByDefault)
            #expect(ticket.environment.priceIncrementRule != nil)
            #expect(ticket.environment.supportedOrderTypes?.contains("LMT") == true)
            #expect(ticket.environment.serverVersion == 228)
            #expect(ticket.environment.heldQuantity == 600)
            #expect(ticket.environment.conditionContracts.contains { $0.symbol == "SPY" })
        }
    }

    // MARK: Review

    @Test("An order goes from the window over an armed review to IBKR, and the window closes")
    func placing() async throws {
        try await Fixture.run { store, clock in
            let before = store.liveOpenOrders.count
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            store.updateOrderDraft(ticket.draft)
            #expect(store.openedReview() == nil)
            #expect(store.openOrderReview())
            let session = try #require(store.openedReview())
            #expect(store.openedReview() === session)
            #expect(!session.review.footer.isConfirmEnabled)

            await Fixture.settle { session.review.arming.previewPhase != .asking }
            #expect(!session.review.footer.isConfirmEnabled)
            await store.confirmReview(shown: session.shownIdentity)
            #expect(store.liveOpenOrders.count == before)

            await Fixture.arm(session, clock)
            #expect(session.review.footer.isConfirmEnabled)
            await store.confirmReview(shown: session.shownIdentity)
            #expect(session.outcome == .sent(text: session.review.sentText))
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.count == before + 1)
            #expect(store.liveOpenOrders.contains { $0.limitPrice == 170 && $0.totalQuantity == 100 && $0.side == .buy })
            #expect(store.overlays.sheet == nil)
            #expect(store.activeOrderDraft == nil)
            #expect(!store.isOrderReviewOpen)
            #expect(store.trading.review == nil)
            #expect(note(store, KeelStore.orderNotes)?.text == session.review.sentText)
        }
    }

    @Test("An edit closes the review with a note, Esc and Cancel go back to the window with the draft")
    func leavingTheReview() async throws {
        try await Fixture.run { store, _ in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            #expect(store.openOrderReview())
            let first = try #require(store.openedReview())
            var ticket = try #require(store.orderTicket())
            ticket.chooseSide(.sell)
            store.updateOrderDraft(ticket.draft)
            #expect(!store.isOrderReviewOpen)
            #expect(first.outcome == .cancelled)
            await Fixture.settle { note(store, KeelStore.draftNotes) != nil }
            #expect(note(store, KeelStore.draftNotes)?.text == "The draft changed: review it again.")

            #expect(store.openOrderReview())
            let second = try #require(store.openedReview())
            #expect(second !== first)
            #expect(await store.handleEscape() == .cancelledOrderReview)
            #expect(second.outcome == .cancelled)
            #expect(store.trading.review == nil)

            #expect(store.openOrderReview())
            _ = store.openedReview()
            store.cancelReview()
            #expect(!store.isOrderReviewOpen)
            #expect(store.activeOrderDraft?.side == .sell)
            #expect(store.overlays.sheet?.id == "orderWindow")
        }
    }

    @Test("Leaving the sheet while the order is on its way leaves no draft that could be sent twice")
    func leavingWhileSending() async throws {
        try await Fixture.run { store, clock in
            let before = store.liveOpenOrders.count
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            let sending = Task { await store.confirmReview(shown: session.shownIdentity) }
            await Fixture.settle { session.review.arming.isSending || session.outcome != nil }
            _ = await store.handleEscape()
            await store.closeOrderWindow()
            await sending.value
            await store.flushBrokerEvents()
            #expect(session.outcome == .sent(text: session.review.sentText))
            #expect(store.liveOpenOrders.count == before + 1)
            #expect(store.activeOrderDraft == nil)
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            #expect(store.overlays.sheet == nil)
            #expect(store.trading.review == nil)
            #expect(note(store, KeelStore.orderNotes)?.text == session.review.sentText)
        }
    }

    @Test("Closing a position keeps the draft of an order that was being written")
    func closingKeepsDraft() async throws {
        try await Fixture.run { store, clock in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            var ticket = try #require(store.orderTicket())
            ticket.type("250", in: .size)
            #expect(ticket.commit(.size) == true)
            #expect(store.openReview(of: ticket))
            let first = try #require(store.openedReview())

            // The menu command puts the closing review in the place of the window.
            #expect(await store.openClosingReview(contractId: "stock:NVDA"))
            let session = try #require(store.openedReview())
            #expect(session !== first)
            #expect(session.review.kind == .close)
            await Fixture.arm(session, clock)
            await store.confirmReview(shown: session.shownIdentity)
            #expect(session.outcome != nil)
            #expect(store.overlays.sheet == nil)
            #expect(store.parkedOrderDraftsByKey.values.map(\.quantity) == [250])
        }
    }

    @Test("A lost connection holds Confirm back while the sheet is open")
    func gateUnderReview() async throws {
        try await Fixture.run { store, clock in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            #expect(store.openOrderReview())
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            #expect(session.review.footer.isConfirmEnabled)
            await store.setSimulatedConnection(up: false)
            #expect(!session.review.footer.isConfirmEnabled)
            #expect(session.review.footer.statusText == store.tradeGate.reason)
            let orders = store.liveOpenOrders.count
            await store.confirmReview(shown: session.shownIdentity)
            #expect(store.liveOpenOrders.count == orders)
        }
    }

    @Test("Refusal 10378 offers the hours that work; one click repairs the order and the draft")
    func refusedHours() async throws {
        try await Fixture.run { store, clock in
            #expect(store.openOrderTicket(symbol: "BRK B", side: .buy))
            // The price Keel proposes comes with the first quote.
            await Fixture.settle { store.orderTicket()?.draft.limitPrice != nil }
            var ticket = try #require(store.orderTicket())
            ticket.chooseHours(.always)
            store.updateOrderDraft(ticket.draft)
            #expect(store.openOrderReview())
            let session = try #require(store.openedReview())
            await Fixture.settle { session.review.arming.previewPhase != .asking }
            #expect(session.review.preview.fixes.map(\.id) == [.extended], "\(session.review.preview)")
            #expect(!session.review.footer.isConfirmEnabled)
            store.useHoursInReview(.extended)
            #expect(store.activeOrderDraft?.tradingHours == .extended)
            #expect(store.isOrderReviewOpen)
            await Fixture.arm(session, clock)
            #expect(session.review.preview.refusalText == nil)
            #expect(session.review.footer.isConfirmEnabled)
            await store.confirmReview(shown: session.shownIdentity)
            await store.flushBrokerEvents()
            #expect(session.outcome != nil)
        }
    }

    @Test("Modify changes a working order of Keel through its review; the kept draft is untouched")
    func modifying() async throws {
        try await Fixture.run { store, clock in
            let order = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
            #expect(await store.openOrderChange(id: order.id))
            #expect(store.orderInChange?.id == order.id)
            var ticket = try #require(store.orderTicket())
            #expect(ticket.isModifying)
            #expect(ticket.reviewDisabledReason != nil)
            ticket.type("173", in: .stopPrice)
            #expect(ticket.commit(.stopPrice) == true)
            #expect(ticket.reviewDisabledReason == nil)
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            #expect(session.review.title == "Review Change")
            #expect(session.review.changes.map(\.after) == ["173.00"])
            await Fixture.arm(session, clock)
            await store.confirmReview(shown: session.shownIdentity)
            await store.flushBrokerEvents()
            #expect(session.outcome != nil)
            #expect(store.liveOpenOrders.first { $0.id == order.id }?.auxPrice == 173)
            #expect(store.overlays.sheet == nil)
            #expect(await store.openOrderChange(id: "nothing") == false)
        }
    }

    @Test("The change of an order that is cancelled meanwhile closes and says so")
    func modifyingWithoutOrder() async throws {
        try await Fixture.run { store, _ in
            let order = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
            #expect(await store.openOrderChange(id: order.id))
            var ticket = try #require(store.orderTicket())
            ticket.type("173", in: .stopPrice)
            #expect(ticket.commit(.stopPrice) == true)
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            _ = try await store.cancelOrder(id: order.id)
            await store.stepSimulatedTick(count: 3)
            #expect(store.liveOpenOrders.contains { $0.id == order.id } == false)
            #expect(store.overlays.sheet == nil)
            #expect(store.orderTicket() == nil)
            #expect(session.outcome == .cancelled)
            await Fixture.settle { note(store, KeelStore.orderNotes)?.kind == .warning }
            #expect(note(store, KeelStore.orderNotes)?.text == "Not changed: the order is no longer working.")
        }
    }

    @Test("Closing a position replaces its other orders, and is offered once")
    func closing() async throws {
        try await Fixture.run { store, clock in
            let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
            #expect(store.liveOpenOrders.contains { $0.contract.id == nvda.id })
            #expect(await store.openClosingReview(contractId: nvda.id))
            let session = try #require(store.openedReview())
            #expect(session.review.kind == .close)
            await Fixture.arm(session, clock)
            await store.confirmReview(shown: session.shownIdentity)
            await store.flushBrokerEvents()
            #expect(session.outcome != nil)
            let working = store.liveOpenOrders.filter { $0.contract.id == nvda.id && $0.status.isWorking }
            // Those it replaces are on their way out, and the closing order alone is left.
            let kept = working.filter { $0.status != .pendingCancel }
            #expect(kept.map(\.orderRef) == [OrderReviewViewModel.closingReference])
            #expect(kept.map(\.totalQuantity) == [600])
            #expect(store.overlays.sheet == nil)

            #expect(await store.openClosingReview(contractId: "stock:NVDA"))
            #expect(store.openedReview() == nil)
            await Fixture.settle { note(store, KeelStore.orderNotes)?.kind == .warning }
            #expect(note(store, KeelStore.orderNotes)?.text == "A closing order for NVDA is already working.")
            #expect(store.overlays.sheet == nil)
        }
    }

    // MARK: Cancel

    @Test("Do not ask again today holds until the trade date ends")
    func cancelAlerts() async throws {
        try await Fixture.run { store, clock in
            // Of a plain order: where the question warns of something there is no box (A171).
            let own = store.liveOpenOrders.filter {
                $0.clientId == (store.gatewayInfo?.clientId ?? 0) && $0.status.isWorking && store.warningBeforeCancel(of: $0) == .none
            }
            try #require(own.count >= 2)
            #expect(store.askCancelOrder(id: own[0].id))
            let alert = try #require(store.overlays.confirmationAlert)
            #expect(alert.title == "Cancel this order?")
            #expect(alert.message.contains(own[0].contract.symbol))
            #expect(alert.suppressionLabel == "Do not ask again today")
            store.setConfirmationAlertSuppression(true)
            #expect(store.overlays.confirmationAlert?.isSuppressionChecked == true)
            let cancel = try #require(alert.buttons.firstIndex { $0.role == .destructive })
            await store.answerConfirmationAlert(id: alert.id, buttonIndex: cancel)
            #expect(store.isCancelAlertResting)

            #expect(store.askCancelOrder(id: own[1].id, mayRest: true))
            #expect(store.overlays.confirmationAlert == nil)
            // Eight in the evening starts the next trade date.
            clock.advance(by: .seconds(7 * 3_600))
            #expect(!store.isCancelAlertResting)
        }
    }

    @Test("Alerts speak the language of the app")
    func alertsInChinese() async throws {
        try await Fixture.run { store, _ in
            try await store.setLanguage(.simplifiedChinese)
            let own = try #require(store.liveOpenOrders.first { $0.clientId == (store.gatewayInfo?.clientId ?? 0) })
            #expect(store.askCancelOrder(id: own.id))
            let alert = try #require(store.overlays.confirmationAlert)
            let texts = [alert.title, alert.message, alert.suppressionLabel ?? ""] + alert.buttons.map(\.title)
            for text in texts {
                #expect(EnglishLeftovers.words(in: text).subtracting(["META", "TSLA", "AMD", "MSFT"]).isEmpty, "\(text)")
            }
            await store.answerConfirmationAlert(id: alert.id, buttonIndex: 0)
            await store.setSimulatedConnection(up: false)
            #expect(!store.openOrderTicket(symbol: "NVDA", side: .buy))
            #expect(store.overlays.confirmationAlert?.title == "\u{73B0}\u{5728}\u{65E0}\u{6CD5}\u{53D1}\u{9001}\u{8BA2}\u{5355}")
        }
    }
}
