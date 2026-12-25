import Foundation
import KeelDomain
import KeelStorage

// What IBKR sends beside the prices, and only when it is asked or when it likes (`PLAN.md` `A92`).

extension MarketHub {
    /// A listing has to stay open for so long before the search for its earnings begins: whoever steps through a list asks for none.
    static let earningsDelay: TimeInterval = 2
    /// After a search that failed. The second pause is twice as long, and so on.
    static let earningsPause: TimeInterval = 60
    /// What came late is written after a moment, together with what comes with it: the file is written whole each time.
    private static let lateFactsPause: TimeInterval = 3

    /// Brings the figures beside the prices and the searches for earnings in step with what is open.
    func reconcileOpenListings() {
        var figures: [String: Contract] = [:]
        var earnings: Set<String> = []
        var columns: [String: (contract: Contract, figures: Set<LineFigures>)] = [:]
        for need in needsBySurface.values.joined() {
            switch need {
            case .figures(let contract): figures[contract.id] = contract
            case .earnings(let symbol): earnings.insert(SymbolDirectory.normalizeSymbol(symbol))
            case .columns(let contract, let wanted): columns[contract.id] = (contract, (columns[contract.id]?.figures ?? []).union(wanted))
            default: break
            }
        }
        if Set(figures.keys) != followedFigures {
            followedFigures = Set(figures.keys)
            let contracts = figures.values.sorted { $0.id < $1.id }
            track { [broker] in await broker.followFigures(of: contracts) }
        }
        let shown = columns.mapValues(\.figures)
        if shown != followedColumns {
            followedColumns = shown
            // The columns are the same for every position: what does not apply to one, the broker leaves out.
            let figures = shown.values.reduce(into: Set<LineFigures>()) { $0.formUnion($1) }
            let contracts = columns.values.map(\.contract).sorted { $0.id < $1.id }
            track { [broker] in await broker.followColumns(figures, of: contracts) }
        }
        for (symbol, search) in earningsSearches where !earnings.contains(symbol) {
            search.cancel()
            earningsSearches[symbol] = nil
        }
        guard connectionState.isConnected else { return }
        for symbol in earnings where earningsSearches[symbol] == nil && needsEarnings(symbol) { searchEarnings(symbol) }
    }

    /// Once a trade date, for a stock whose facts are there and name no date of their own.
    private func needsEarnings(_ symbol: String) -> Bool {
        guard let facts = symbolDirectory.facts(forSymbol: symbol).value, facts.contract.kind == .stock else { return false }
        guard let search = facts.earningsSearch else { return facts.earnings == nil }
        return search.searchedOn < SessionSchedule.usEquities.tradeDate(at: clock.now)
    }

    private func searchEarnings(_ symbol: String) {
        earningsSearches[symbol] = Task { @MainActor [weak self, clock, broker] in
            var pause = Self.earningsDelay
            var failures = 0.0
            while (try? await clock.sleep(seconds: pause)) != nil {
                guard let self, !Task.isCancelled, let contract = self.symbolDirectory.knownContract(forSymbol: symbol) else { return }
                do {
                    let found = try await BrokerAsker.$name.withValue("earnings") {
                        try await BrokerAsker.$attention.withValue(BrokerAttention(.outOfSight)) { try await broker.nextEarnings(of: contract) }
                    }
                    // Given back meanwhile: another one may have begun.
                    guard !Task.isCancelled else { return }
                    // A broker that knows no such search is not asked again: the task stays in its place.
                    guard let found else { return }
                    self.earningsSearches[symbol] = nil
                    self.take(found, of: symbol)
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    guard self.connectionState.isConnected else {
                        self.earningsSearches[symbol] = nil
                        return
                    }
                    failures += 1
                    pause = Self.earningsPause * failures
                }
            }
        }
    }

    private func take(_ search: EarningsSearch, of symbol: String) {
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        guard let record = symbolDirectory.take({ $0.with(search, on: today) }, of: symbol) else { return }
        keepLate(record)
        notifyChanged()
    }

    /// IBKR says what it knows of the dividends once per line, whenever it likes: the last word counts.
    func takeDividend(of quote: Quote) {
        guard let report = quote.extras.dividend, let facts = symbolDirectory.facts(forSymbol: quote.symbol).value,
              facts.contract.kind != .option, facts.dividendReport != report,
              let record = symbolDirectory.take({ $0.with(report) }, of: quote.symbol) else { return }
        keepLate(record)
    }

    private func keepLate(_ record: CachedContractRecord) {
        addFactsToKeep(record)
        guard lateFactsTask == nil else { return }
        lateFactsTask = Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: Self.lateFactsPause)) != nil else { return }
            self?.lateFactsTask = nil
            await self?.keepFacts()
        }
    }

    /// The stocks whose facts are open in front of the person, and those whose borrow fee stands in a column. It is shown nowhere else.
    var symbolsShowingFee: Set<String> {
        Set(needsBySurface.values.joined().compactMap { need -> String? in
            switch need {
            case .figures(let contract): contract.symbol
            case .borrowFee(let symbol): SymbolDirectory.normalizeSymbol(symbol)
            default: nil
            }
        })
    }

    /// The borrow fee was put off: the facts are asked for again after a while, as long as somebody reads them. One timer serves all
    /// listings: those that came later than the first one start it again when it is over.
    func askLaterForOpenFacts() {
        guard openFactsTask == nil else { return }
        // One minute, two, then every five; and never while the history that would answer is silent (`JN4-L-X1`).
        let pause = SymbolDirectory.openFactsPause * (openFactsTrials == 0 ? 1 : openFactsTrials == 1 ? 2 : 5)
        openFactsTask = Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: pause)) != nil, let self else { return }
            openFactsTask = nil
            guard historySilence == nil else { return askLaterForOpenFacts() }
            openFactsTrials += 1
            reconcileFactsAgain()
            if openFactsTask == nil, inFlightFactsKeys.isEmpty { openFactsTrials = 0 }
        }
    }

    func stopOpenListings() {
        earningsSearches.values.forEach { $0.cancel() }
        earningsSearches = [:]
        followedFigures = []
        followedColumns = [:]
        lateFactsTask?.cancel()
        lateFactsTask = nil
        openFactsTask?.cancel()
        openFactsTask = nil
        openFactsTrials = 0
        feesAsked = [:]
    }
}

// MARK: - What the facts say

extension ContractMetadata {
    /// What stands behind "Next dividend": the date, the word that none is expected, or nothing as long as nobody knows.
    enum NextDividend: Equatable {
        case expected(DividendInfo)
        case none
        case unknown
    }

    func nextDividend(on today: TradeDate?) -> NextDividend {
        if let dividendReport {
            if let today, dividendReport.isOver(on: today) { return .unknown }
            return dividendReport.next.map { .expected($0) } ?? .none
        }
        return dividend.map { .expected($0) } ?? .unknown
    }
}

extension WatchlistScannerPreset {
    /// The scanner's own figure of a row, out of its quote: IBKR sends none with the ranks. `fallback` is the figure of the scan.
    public func figure(of quote: Quote?, fallback: Double?) -> Double? {
        let own: Double? = switch self {
        case .mostActive: quote?.volume.map(Double.init)
        case .hotByVolume:
            if let volume = quote?.volume, let usual = quote?.averageVolume, usual > 0 { Double(volume) / Double(usual) } else { nil }
        case .gapUpAtOpen:
            if let open = quote?.open, let close = quote?.previousClose, open > 0, close > 0 { (open / close - 1) * 100 } else { nil }
        case .highestOptionIV: quote?.optionImpliedVolatility
        case .topPercentGainers, .topPercentLosers: nil
        }
        return own ?? fallback
    }
}
