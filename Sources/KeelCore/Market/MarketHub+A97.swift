import Foundation
import KeelDomain

// Who gets a line (`PLAN.md` `A97`): the place of every quote, the strikes that fit, and the turns of those that do not.

extension MarketSurface {
    /// The place of a quote that this surface reads. It follows `rank`: what is in front comes before what is only in sight.
    var quoteTier: QuotePlace.Tier {
        switch self {
        case .orderWindow, .strategyBuilder: .order
        case .positions, .orders, .alerts: .held
        case .marketStrip: .strip
        // Every tile is a page of its own, and a grid has sixteen of them.
        case .chartsGrid: .rows
        // All symbols of the set that Charts shows, fifty for a scan. The grid reads its tiles itself.
        case .chartsSet: .outOfSight
        default:
            if rawValue.hasPrefix("charts.window.") || rawValue.hasPrefix("charts.popout.") { .rows } else { rank == .inFront ? .page : .rows }
        }
    }
}

/// What the hub remembers to give every quote its place.
struct LinePlan {
    /// The quotes of a surface by their importance, as it handed them over.
    var order: [MarketSurface: [String: Int]] = [:]
    /// The rows of a list that nobody can see at the moment, by symbol.
    var symbolsOutOfSight: [MarketSurface: Set<String>] = [:]
    /// When a surface asked for a quote: the higher number asked later.
    var opened: [MarketSurface: [String: Int]] = [:]
    var lastNumber = 0
    /// The quotes that a line was asked for.
    var lined: Set<String> = []
    /// The strikes in sight for which no line is left, nearest to the money first.
    var strikesWithoutLine: [Contract] = []
    var places: [String: QuotePlace] = [:]

    /// When a strike without a line was asked for last.
    var askedOnce: [String: Date] = [:]
    var turns: Task<Void, Never>?
    var chainsOfTurns: Set<MarketHub.OptionChainKey> = []

    /// The lines come first: what they bring needs no question.
    static let pauseBeforeTurns: TimeInterval = 1
    static let pauseBetweenTurns: TimeInterval = 3
    /// A one-time quote takes up to eleven seconds, and its line is the login's for that long.
    static let strikesInTurn = 30
    static let secondsUntilAskedAgain: TimeInterval = 15
    /// Strikes on each side of the price that have a figure even while they are out of sight.
    static let strikesNearTheMoney = 15
    /// The strike from which the strikes of a chain are counted, by symbol.
    var money: [String: Double] = [:]
    /// How long a chain is shown again without a new question for its contracts.
    static let chainIsKept: TimeInterval = 5 * 60
}

/// The quotes that wait until lines are free ask in the order they came. Tasks that wait for the value of the same task go on in the
/// opposite one: the strikes at the money, the first of all, would ask last.
@MainActor
final class QueueForLines {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// The lines that wait here, the highest place first: the broker hears of all of them before the first one asks (`A118`).
    var coming: [String] = []

    init(after lines: [Task<Void, Never>], announce: @escaping @MainActor ([String]) async -> Void) {
        Task {
            for line in lines { await line.value }
            if !coming.isEmpty { await announce(coming) }
            isOpen = true
            let next = waiting
            waiting = []
            for one in next { one.resume() }
        }
    }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}

/// How many of the options in sight have a price that moves.
public struct StrikeLines: Sendable, Hashable {
    public let live: Int
    public let wanted: Int
    /// The ceiling Keel keeps to at the moment.
    public let ceiling: Int
    /// Why IBKR gives no price of them, when it is the subscription.
    public var refusal: BrokerError?
}

extension MarketHub {
    /// The same as with a set, and the order says which quote matters most: the first keeps its line longest.
    public func setNeeds(_ needs: [MarketNeed], for surface: MarketSurface) {
        var order: [String: Int] = [:]
        for need in needs {
            if let id = need.quoted?.contract.id, order[id] == nil { order[id] = order.count }
        }
        let isNewOrder = linePlan.order[surface] != order
        linePlan.order[surface] = order
        let all = Set(needs)
        let isSame = needsBySurface[surface] == all
        setNeeds(all, for: surface)
        if isSame, isNewOrder { reconcileLines() }
    }

    /// A list keeps the quotes of all its rows; those that cannot be seen give way first.
    func setOutOfSight(_ symbols: Set<String>, for surface: MarketSurface) {
        guard linePlan.symbolsOutOfSight[surface, default: []] != symbols else { return }
        linePlan.symbolsOutOfSight[surface] = symbols
        if needsBySurface[surface] != nil { reconcileLines() }
    }

    /// Options in the order in which they get lines: the strike at the price first, then outwards. A price that swings between two
    /// strikes changes nothing: the middle moves once the price has left it by more than the half way to the next.
    func fromTheMoney(_ options: [Contract], spot: Double?) -> [Contract] {
        let strikes = Set(options.compactMap { $0.option?.strike }).sorted()
        guard let symbol = options.first?.symbol, let first = strikes.first else { return options }
        let spot = spot ?? linePlan.money[symbol] ?? strikes[strikes.count / 2]
        let step = zip(strikes.dropFirst(), strikes).map { $0 - $1 }.min() ?? 1
        var money = linePlan.money[symbol] ?? .infinity
        if abs(spot - money) > 0.75 * step {
            money = strikes.min { abs($0 - spot) < abs($1 - spot) } ?? first
            // Out of sight on one side: the distance to the price itself says the same.
            if abs(money - spot) > step { money = spot }
            linePlan.money[symbol] = money
        }
        func rank(_ contract: Contract) -> (Double, Double, Int) {
            guard let option = contract.option else { return (.infinity, 0, 0) }
            return (abs(option.strike - money), option.strike, option.right == .call ? 0 : 1)
        }
        return options.sorted { rank($0) < rank($1) }
    }

    func reconcileLines() {
        guard isStarted else { return }
        reconcileQuotes()
    }

    /// Every quote that is read, the role it is read in, and its place, the highest first. Strikes beyond the ceiling are left out.
    func planQuotes() -> (desired: [(contract: Contract, role: MarketQuoteRole)], places: [String: QuotePlace]) {
        var wanted: [String: (contract: Contract, role: MarketQuoteRole, place: QuotePlace)] = [:]
        linePlan.opened = linePlan.opened.filter { needsBySurface[$0.key] != nil }
        for (surface, needs) in needsBySurface.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let told = linePlan.order[surface] ?? [:]
            let quotes = needs.compactMap(\.quoted).sorted {
                (told[$0.contract.id] ?? .max, $0.contract.id) < (told[$1.contract.id] ?? .max, $1.contract.id)
            }
            let ids = Set(quotes.map(\.contract.id))
            var numbers = (linePlan.opened[surface] ?? [:]).filter { ids.contains($0.key) }
            for quote in quotes.reversed() where numbers[quote.contract.id] == nil {
                linePlan.lastNumber += 1
                numbers[quote.contract.id] = linePlan.lastNumber
            }
            linePlan.opened[surface] = numbers
            let outOfSight = linePlan.symbolsOutOfSight[surface] ?? []
            for (index, quote) in quotes.enumerated() {
                let id = quote.contract.id
                let place = if surface == .optionChain, quote.contract.kind == .option {
                    QuotePlace(.strikes, order: -index)
                } else {
                    QuotePlace(outOfSight.contains(quote.contract.symbol) ? .outOfSight : surface.quoteTier, order: numbers[id] ?? 0)
                }
                let role: MarketQuoteRole = surface == .orderWindow ? .order : quote.isAlert ? .alert : .foreground
                let known = wanted[id]
                wanted[id] = (
                    symbolDirectory.knownContract(id: id) ?? quote.contract,
                    known.map { $0.role == .order || role == .alert ? $0.role : role } ?? role,
                    known.map { min($0.place, place) } ?? place
                )
            }
        }

        let sorted = wanted.sorted { ($0.value.place, $0.key) < ($1.value.place, $1.key) }
        let strikes = sorted.filter { $0.value.place.tier == .strikes }
        // Rows that cannot be seen come after the strikes: they do not make the room smaller.
        let before = sorted.count { $0.value.place.tier < .strikes }
        let room = max(0, marketDataLinesLimit - (linesOfCandles - linesOfKeptSeries) - before)
        let without = strikes.dropFirst(room)
        linePlan.strikesWithoutLine = without.map(\.value.contract)
        let left = Set(without.map(\.key))
        let lined = sorted.filter { !left.contains($0.key) }
        linePlan.lined = Set(lined.map(\.key))
        return (
            lined.map { ($0.value.contract, $0.value.role) },
            Dictionary(uniqueKeysWithValues: lined.map { ($0.key, $0.value.place) })
        )
    }

    /// Running candles have begun or ended: more strikes fit, or fewer. Nothing else says it while the page stands still.
    func roomForStrikesChanged() {
        guard needsBySurface[.optionChain] != nil else { return }
        reconcileLines()
    }

    /// The lines of the login that running candles take.
    var linesOfCandles: Int {
        var running = Set(barLeasesByKey.values.filter(\.isLiveSubscribed).map(\.key))
        for case .bars(let key, _) in needsBySurface.values.joined() where key.isLive { running.insert(key) }
        return running.count + linesOfAlertBars
    }

    private static let placesOperation = "*places*"

    func tellPlaces(_ wanted: [String: QuotePlace]) {
        var places = wanted
        // A line that nobody reads is kept for a moment; the one that was left last keeps it longest.
        for (id, slot) in quoteSlotsByContractId where places[id] == nil {
            places[id] = QuotePlace(.left, order: Int((slot.releaseAt ?? clock.now).timeIntervalSince1970 * 1_000))
        }
        guard places != linePlan.places else { return }
        linePlan.places = places
        launchLineOperation(.quote, of: Self.placesOperation) { [broker] in await broker.rankQuotes(places) }
    }

    /// The broker hears the places before it is asked for a line.
    var placesOnTheirWay: Task<Void, Never>? { lineOperation(.quote, of: Self.placesOperation) }

    /// How many of the options that the chain shows have a line; `nil` while it shows none.
    public var strikeLines: StrikeLines? {
        let shown = Set(needs(for: .optionChain).compactMap { need in need.quoted?.contract }.filter { $0.kind == .option }.map(\.id))
        guard !shown.isEmpty else { return nil }
        let without = contractIdsWithoutLine[.quote] ?? []
        return StrikeLines(
            live: shown.filter { id in
                guard linePlan.lined.contains(id), !without.contains(id), let quote = quote(contractId: id).value else { return false }
                return !quote.awaitsPrices && !quote.feedKind.isDelayed && !quote.feedKind.isFrozen && quote.standstill == nil
            }.count, wanted: shown.count,
            ceiling: marketDataLinesLimit, refusal: shown.lazy.compactMap { self.quoteRefusal(contractId: $0) }.first { error in
                if case .gatewayError(let code, _) = error { PriceReason.subscriptionCodes.contains(code) } else { false }
            }
        )
    }
}

// MARK: - Strikes without a line

extension MarketHub {
    private var chainsInUse: Set<OptionChainKey> {
        Set(needsBySurface.values.joined().compactMap { need in
            if case .chain(let symbol, let expiry) = need {
                OptionChainKey(symbol: SymbolDirectory.normalizeSymbol(symbol), expiry: MarketNeed.cleanExpiry(expiry))
            } else { nil }
        })
    }

    /// Strikes for which no line is left are asked for once in turn, as long as they are in sight, and those near the money that have
    /// no figure at all one time.
    func takeTurns() {
        let chains = chainsInUse
        if chains != linePlan.chainsOfTurns {
            // The questions for an expiry that was left go back.
            linePlan.turns?.cancel()
            linePlan.turns = nil
            linePlan.chainsOfTurns = chains
        }
        guard linePlan.turns == nil, isStarted, connectionState.isConnected, !chains.isEmpty,
              !linePlan.strikesWithoutLine.isEmpty || !strikesInTurn().isEmpty else { return }
        let clock = self.clock
        linePlan.turns = Task { [weak self] in
            var pause = LinePlan.pauseBeforeTurns
            while (try? await clock.sleep(seconds: pause)) != nil, !Task.isCancelled {
                guard await self?.takeOneTurn() == true else { break }
                pause = LinePlan.pauseBetweenTurns
            }
            // Whoever cancelled it has put another one, or none, in its place.
            if !Task.isCancelled { self?.linePlan.turns = nil }
        }
    }

    func endTurns() {
        linePlan.turns?.cancel()
        linePlan.turns = nil
        linePlan.askedOnce = [:]
    }

    /// Returns whether there is anything left to renew.
    private func takeOneTurn() async -> Bool {
        guard isStarted, connectionState.isConnected else { return false }
        let broker = self.broker
        await withTaskGroup(of: (Contract, Quote?).self) { group in
            for contract in strikesInTurn() { group.addTask { (contract, await broker.quoteOnce(of: contract)) } }
            for await (contract, quote) in group where !Task.isCancelled {
                linePlan.askedOnce[contract.id] = clock.now
                // It may have got a line meanwhile.
                guard let quote, !linePlan.lined.contains(contract.id) else { continue }
                fillChain(contractId: contract.id, once: quote, asOf: clock.now)
                notifyChanged()
            }
        }
        return !linePlan.strikesWithoutLine.isEmpty || !strikesInTurn().isEmpty
    }

    private func strikesInTurn() -> [Contract] {
        let now = clock.now
        let new = linePlan.strikesWithoutLine.filter { linePlan.askedOnce[$0.id] == nil && !isBeingLookedUp($0) }
        let old = linePlan.strikesWithoutLine
            .filter { linePlan.askedOnce[$0.id].map { now.timeIntervalSince($0) >= LinePlan.secondsUntilAskedAgain } ?? false }
            .sorted { (linePlan.askedOnce[$0.id] ?? now) < (linePlan.askedOnce[$1.id] ?? now) }
        var seen: Set<String> = []
        return Array((new + strikesNearTheMoney() + old).filter { seen.insert($0.id).inserted }.prefix(LinePlan.strikesInTurn))
    }

    /// The expiry may not have this strike: a one-time quote for it would only be refused (`A113`).
    private func isBeingLookedUp(_ contract: Contract) -> Bool {
        guard let option = contract.option,
              let rows = chainReadings[OptionChainKey(symbol: contract.symbol, expiry: option.expiry)]?.value?.chain.rows else { return false }
        return rows.contains { $0.isBeingLookedUp && $0.strike == option.strike }
    }

    /// The options around the price that have no figure and that nobody has asked for yet, nearest first.
    private func strikesNearTheMoney() -> [Contract] {
        chainsInUse.sorted { $0.expiry < $1.expiry }.flatMap { key -> [Contract] in
            guard case .ready(let snapshot, _)? = chainReadings[key], !snapshot.rows.isEmpty else { return [] }
            let spot = quote(symbol: key.symbol).value?.last ?? snapshot.spot
            let near = snapshot.rows.filter { !$0.isAdjustedNonStandard && !$0.isBeingLookedUp }.sorted { abs($0.strike - spot) < abs($1.strike - spot) }
            return near.prefix(2 * LinePlan.strikesNearTheMoney + 1).flatMap { row -> [Contract] in
                [(row.call, OptionRight.call), (row.put, .put)].compactMap { quote, right in
                    guard !quote.hasFigures,
                          let made = try? Contract.option(underlying: key.symbol, expiry: key.expiry, strike: row.strike, right: right),
                          !linePlan.lined.contains(made.id), linePlan.askedOnce[made.id] == nil else { return nil }
                    return symbolDirectory.knownContract(id: made.id) ?? made
                }
            }
        }
    }
}

extension MarketNeed {
    /// The contract whose quote is needed, and whether only an alert reads it.
    var quoted: (contract: Contract, isAlert: Bool)? {
        switch self {
        case .quote(let contract): (contract, false)
        case .alertQuote(let contract): (contract, true)
        default: nil
        }
    }
}
