import Foundation
import KeelDomain
import KeelWire

/// What IBKR sends beside the prices (`A92`): the exchanges of bid, ask and last, and what is asked for only while the facts of a
/// listing are open.
extension IBBroker {
    /// The letters of ticks 32, 33 and 84 for one code of exchanges (`bboExchange`). IBKR answers only while the exchange is open, so a
    /// map stays for as long as the app runs.
    struct VenueLetters {
        var names: [String: String] = [:]
        /// When it was asked for last.
        var askedAt: Date?
        /// How often in a row it did not come.
        var trials = 0
    }

    /// A map that did not come is asked for again with a tick that needs it, at most once in this many seconds.
    private static let letterPause: TimeInterval = 60

    // MARK: - Exchanges of bid, ask and last

    /// The first word of a line that is open: its smallest price step and the code of its exchanges.
    func noteVenueCode(_ target: IBSubscriptionTarget, _ code: String) {
        // The map of an option is refused: its bid and its ask come without letters.
        guard !code.isEmpty, target.wireContract.secType != "OPT" else { return }
        for id in quoteIds(of: target) { quoteLines[id]?.venueCode = code }
        askForLetters(code)
    }

    private func askForLetters(_ code: String) {
        let known = venueLetters[code]
        guard known?.names.isEmpty != false, connection.isConnected else { return }
        if let asked = known?.askedAt, clock.now.timeIntervalSince(asked) < Self.letterPause * Double(min(5, max(1, known?.trials ?? 1))) { return }
        venueLetters[code] = VenueLetters(askedAt: clock.now, trials: (known?.trials ?? 0) + 1)
        Task { [weak self] in await self?.fetchLetters(code) }
    }

    private func fetchLetters(_ code: String) async {
        let reqId = await client.allocateRequestId()
        let answer = try? await ask(.reqSmartComponents(IBSmartComponentsRequest(reqId: reqId, bboExchange: code)), reqId: reqId) { event in
            if case .smartComponents(let map) = event, map.reqId == reqId { .takeLast } else { .pass }
        }
        guard case .smartComponents(let map)? = answer?.first else { return }
        for part in map.components where !part.exchangeLetter.isEmpty { venueLetters[code]?.names[part.exchangeLetter] = part.exchange }
        for id in quoteLines.keys where quoteLines[id]?.venueCode == code { publishQuote(id) }
    }

    /// The exchanges in full, or nothing: a letter without its name is not shown.
    func venues(of line: QuoteLine) -> QuoteVenues? {
        guard let code = line.venueCode else { return nil }
        guard let names = venueLetters[code]?.names, !names.isEmpty else {
            if line.snapshot.bidExchange != nil { askForLetters(code) }
            return nil
        }
        func spelled(_ letters: String?) -> [String] { (letters ?? "").compactMap { names[String($0)] } }
        // Where there is no price there is no exchange that has it.
        let venues = QuoteVenues(
            bid: line.snapshot.bid == nil ? [] : spelled(line.snapshot.bidExchange),
            ask: line.snapshot.ask == nil ? [] : spelled(line.snapshot.askExchange), last: spelled(line.snapshot.lastExchange)
        )
        return venues.isEmpty ? nil : venues
    }

    func extras(of line: QuoteLine) -> QuoteExtras {
        // With "no shares matched" the auction is over: the price that came before it is of no auction any more.
        let auction = AuctionFigures(
            matchedShares: line.auctionShares, price: line.auctionShares == 0 ? nil : line.auctionPrice, imbalance: line.auctionImbalance,
            regulatoryImbalance: line.regulatoryImbalance
        )
        return QuoteExtras(venues: venues(of: line), auction: auction.hasFigure ? auction : nil, dividend: line.dividend, statistics: statistics(of: line))
    }

    private func statistics(of line: QuoteLine) -> QuoteStatistics? {
        var figures = line.statistics
        (figures.callVolume, figures.putVolume) = (line.callOptionVolume, line.putOptionVolume)
        return figures == QuoteStatistics() ? nil : figures
    }

    // MARK: - While the facts are open

    /// The figures of an auction (225), and of a fund the indicative value (577, and 623 for funds listed at NASDAQ).
    private static let auctionTicks = "225"
    private static let fundTicks = "225,577,623"

    /// The listings whose facts are open now. Their lines ask for more; a line that has it keeps it until it closes.
    public func followFigures(of contracts: [Contract]) async {
        let wanted = Set(contracts.filter { $0.kind == .stock || $0.kind == .etf }.map(\.symbol))
        guard wanted != symbolsWithOpenFacts else { return }
        symbolsWithOpenFacts = wanted
        await settle(quoteLines.filter { wanted.contains($0.value.contract.symbol) && $0.value.contract.kind != .option }.map { .quote($0.key) })
    }

    /// What the columns of the positions show of these listings (`A123`). Each kind is asked for once, over the line the position has
    /// anyway: when the first column that needs it is shown. Hiding a column asks for nothing.
    public func followColumns(_ figures: Set<LineFigures>, of contracts: [Contract]) async {
        columnFigures = [:]
        guard !figures.isEmpty else { return }
        for contract in contracts where contract.kind == .stock || contract.kind == .etf { columnFigures[contract.symbol] = figures }
        let wanted = columnFigures
        await settle(quoteLines.filter { wanted[$0.value.contract.symbol] != nil && $0.value.contract.kind != .option }.map { .quote($0.key) })
    }

    /// Asks for the figures over a line that is open. The Gateway gets a new request for it: the price stands until the next tick.
    func widenQuote(_ id: String) async {
        guard let line = quoteLines[id], let target = line.target, line.hasLine, target.isStockOrETF, !hasRefusedFigures,
              target.wireContract.exchange != Self.earlyVenue else { return }
        let isFund = line.contract.kind == .etf || book.listing(line.contract.symbol)?.kind == .etf
        let opensFacts = !line.hasFigures && symbolsWithOpenFacts.contains(line.contract.symbol)
        // Until IBKR has said that a listing is a fund it is asked for nothing that only funds have.
        let shown = (columnFigures[line.contract.symbol] ?? []).filter { isFund || $0 != .fund }
        guard opensFacts || !shown.isSubset(of: line.columnFigures) else { return }
        let figures = line.columnFigures.union(shown), hasFacts = line.hasFigures || opensFacts
        for other in quoteIds(of: target) {
            quoteLines[other]?.hasFigures = hasFacts
            quoteLines[other]?.columnFigures = figures
        }
        try? await client.setTicks(Self.ticks(ofFacts: hasFacts, isFund: isFund, columns: figures), of: target)
    }

    private static func ticks(ofFacts hasFacts: Bool, isFund: Bool, columns: Set<LineFigures>) -> String {
        var ticks = [stockTicks]
        if hasFacts { ticks.append(isFund ? fundTicks : auctionTicks) }
        // Open interest by side (101), trades (293), trades and volume a minute (294, 295), volume of the last minutes (595).
        if columns.contains(.activity) { ticks.append("101,293,294,295,595") }
        if columns.contains(.auction) { ticks.append(auctionTicks) }
        // 614: high and low of the fund's value.
        if columns.contains(.fund) { ticks.append("577,614,623") }
        // The facts and the columns may want the same ones.
        var named: [Substring] = []
        for tick in ticks.joined(separator: ",").split(separator: ",") where !named.contains(tick) { named.append(tick) }
        return named.joined(separator: ",")
    }

    /// A Gateway that does not know one of these numbers refuses the whole line (321): the price is worth more than they are.
    /// Returns whether that was it.
    func figuresRefused(_ target: IBSubscriptionTarget, _ error: IBClassifiedError) -> Bool {
        guard error.code == 321, quoteIds(of: target).contains(where: { quoteLines[$0]?.hasFigures == true || quoteLines[$0]?.columnFigures.isEmpty == false }) else { return false }
        hasRefusedFigures = true
        log.write(.line, "without-figures", ["symbol": target.symbol, "code": error.code, "why": error.message])
        for id in quoteIds(of: target) {
            quoteLines[id]?.hasFigures = false
            quoteLines[id]?.columnFigures = []
        }
        let client = self.client
        Task { try? await client.setTicks(Self.stockTicks, of: target) }
        return true
    }

    // MARK: - Dividends

    /// `"0.83,0.92,20270219,0.23"`: the last twelve months, the next twelve, the next ex-date and its amount. The last two are empty
    /// when IBKR expects none; the first two can stand alone.
    static func dividendReport(_ text: String) -> DividendReport? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 4 else { return nil }
        let (past, coming) = (Double(parts[0]), Double(parts[1]))
        if parts[2].isEmpty {
            return DividendReport(trailingTwelveMonths: past, nextTwelveMonths: coming)
        }
        guard let day = TradeDate(yyyymmdd: parts[2]), let amount = Double(parts[3]) else { return nil }
        return DividendReport(trailingTwelveMonths: past, nextTwelveMonths: coming, next: DividendInfo(
            trailingTwelveMonths: past ?? 0, nextTwelveMonths: coming ?? 0, nextExDate: day.fullLabel, nextExTradeDate: day, nextAmount: amount
        ))
    }
}
