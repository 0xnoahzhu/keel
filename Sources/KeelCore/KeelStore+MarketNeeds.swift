import Foundation
import KeelDomain
import KeelStorage

/// What the store itself asks of `MarketHub`: the quotes of the positions, the working orders and the alerts at any time, and
/// what the market strip, the list on screen and the Portfolio page show while they can be seen (`PLAN.md` `A18`).
///
/// A surface is on screen here by the same conditions by which it is refreshed (`addObserver(isVisible:)`, `A15`).
extension MarketSurface {
    /// The symbol the Trade page stands on, and the contract of an open order draft.
    static let activeSymbol = MarketSurface("store.active")
    /// One question that no surface has asked yet: the quote for a new alert or a symbol just added.
    static let question = MarketSurface("store.question")
    /// The set on the Charts page: the sets are the lists of the sidebar.
    static let chartsSet = MarketSurface("store.chartsSet")
    /// The symbols that the condition of an order watches.
    static let condition = MarketSurface("store.condition")
    /// While a past moment is on screen: the bars of that day for everything that has a quote on screen.
    static let past = MarketSurface("store.past")
}

extension KeelStore {
    // MARK: - Names, Kinds and Days

    /// The calendar of the exchange on the store's clock.
    public var exchangeCalendar: TradingCalendar {
        TradingCalendar(schedule: .usEquities, clock: clock)
    }

    /// The stock, ETF or index behind a symbol, as far as IB, the positions or the orders have named it.
    public func knownContract(forSymbol rawSymbol: String) -> Contract? {
        let symbol = SymbolDirectory.normalizeSymbol(rawSymbol)
        if let contract = market.knownContract(symbol) { return contract }
        return equityAndIndexContractIdsBySymbol[symbol].flatMap { contractsById[$0] }
    }

    /// IB's name of a symbol; the symbol itself until IB has said it.
    public func companyName(forSymbol symbol: String) -> String {
        guard let name = knownContract(forSymbol: symbol)?.name, !name.isEmpty else { return symbol }
        return name
    }

    /// The word for a scanner kind: the Gateway's own name for it, or Keel's where the interface is Chinese or the
    /// Gateway has not answered.
    public func scannerName(code: String) -> String {
        let preset = WatchlistScannerPreset.preset(forScannerCode: code)
        if localizer.language != .english, let preset { return preset.localizedDisplayName(using: localizer) }
        if let named = market.scannerDescriptors().value?.first(where: { $0.code == code })?.displayName { return named }
        return preset?.localizedDisplayName(using: localizer) ?? code
    }

    // MARK: - What Is on Screen

    private var isListOnScreen: Bool {
        guard !isLocked else { return false }
        if isSidebarVisible { return true }
        return !isSidebarCrowdedOut && navigation.page == .trade && navigation.tradeSubView == .chart && navigation.tradeDisplayMode == .list
    }

    private var isStripOnScreen: Bool { !isLocked && settings.showMarketStrip }

    private var isPortfolioOnScreen: Bool { !isLocked && navigation.page == .portfolio }

    /// The list on screen with the members its rows show.
    var listOnScreen: WatchlistSet? {
        let snapshot = WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        let shown = snapshot.resolvedLists(
            heldSymbols: currentHeldUnderlyingSymbols(),
            activeAlertSymbols: currentActiveAlertSymbols()
        ).filter { !$0.isHidden }
        return shown.first { $0.id == selectedWatchlistId } ?? shown.first
    }

    // MARK: - Needs

    /// Tells the hub what every surface of the store needs now. It asks for what is new and gives back what is gone.
    func updateMarketNeeds() {
        guard isStarted, !isUpdatingMarketNeeds else { return }
        isUpdatingMarketNeeds = true
        defer { isUpdatingMarketNeeds = false }
        var plan = MarketNeedPlan(store: self)

        for position in livePositions {
            plan.add(position.contract, to: .positions)
        }
        for order in liveOpenOrders where order.status.isWorking {
            plan.add(order.contract, to: .orders)
        }
        for rule in alertEngineState.rules where rule.isEnabled {
            if rule.condition.kind == .newHeadline { plan.add(.newsProviders, to: .alerts) }
            if let contract = rule.subject.contract {
                plan.add(contract, to: .alerts, isAlert: true)
            } else if let symbol = rule.subject.underlyingSymbol {
                plan.add(symbol: symbol, to: .alerts, isAlert: true)
            }
        }
        if !isLocked {
            plan.add(symbol: navigation.activeSymbol, to: .activeSymbol)
            if let draft = activeOrderDraft { plan.add(draft.contract, to: .activeSymbol) }
        }
        if !isLocked {
            // The symbols of conditions: the one being written, and those of the draft.
            let conditions = activeOrderDraft.map { $0.allConditions.conditions } ?? []
            for symbol in Set(conditions.compactMap(\.symbol) + [trading.askedConditionSymbol].compactMap(\.self)) {
                plan.add(symbol: symbol, to: .condition)
            }
        }
        if isStripOnScreen { addStrip(to: &plan) }
        if isListOnScreen { addList(to: &plan) }
        if isPortfolioOnScreen { addPortfolio(to: &plan) }
        if !isLocked, navigation.page == .charts { addChartsSet(to: &plan) }

        if !isLocked, watchlistUIState.isAddFieldActive {
            // The names of all symbols of the lists, so that typing finds them at once.
            for symbol in Set(watchlists.flatMap(\.symbols)) { plan.add(.facts(symbol), to: .addSymbol) }
        }

        for surface in MarketNeedPlan.surfaces {
            if let needs = plan.needs[surface] {
                market.setNeeds(needs, for: surface)
            } else {
                market.release(surface)
            }
        }
        rankRowsInSight()
        symbolsWithoutContract = plan.unresolved
        updatePastNeeds()
    }

    /// The rows of the list that can be seen: the list says so whenever it is scrolled, sorted or resized.
    public func setListRowsInSight(_ symbols: [String]) {
        guard symbols != listRowsInSight else { return }
        listRowsInSight = symbols
        rankRowsInSight()
        guard isStarted, replayEngine.isReplaying else { return }
        updatePastNeeds()
        refreshReplayNeeds()
    }

    /// The rows that cannot be seen give their lines up before those that can. While the list has not said which it shows, all count.
    private func rankRowsInSight() {
        let shown = Set(listRowsInSight)
        let rows = Set(listOnScreen?.symbols ?? [])
        market.setOutOfSight(shown.isDisjoint(with: rows) ? [] : rows.subtracting(shown), for: .watchlist)
    }

    /// The contracts with a price in sight. A list and a set keep the quotes of all their members; the past of a member costs
    /// two questions for bars, of which IB Gateway answers only so many, so it waits until the row or the tile is in sight.
    private var contractsInSight: Set<Contract> {
        var contracts: Set<Contract> = []
        for surface in market.activeSurfaces where surface != .watchlist && surface != .chartsSet {
            if surface == .alerts, navigation.page != .notifications { continue }
            let showsTiles = surface.rawValue.hasPrefix("charts.")
            for need in market.needs(for: surface) {
                switch need {
                case .quote(let contract) where !showsTiles, .alertQuote(let contract): contracts.insert(contract)
                case .bars(let key, _) where showsTiles: contracts.insert(key.contract)
                default: break
                }
            }
        }
        if isListOnScreen { contracts.formUnion(listRowsInSight.compactMap(knownContract(forSymbol:))) }
        return contracts.filter { $0.kind != .option }
    }

    /// A replay reads the quotes of its moment out of bars (`pastQuote(for:)`), so it asks for those of the contracts in sight.
    private func updatePastNeeds() {
        guard replayEngine.isReplaying, !isLocked else {
            market.replayStands(at: nil)
            return market.release(.past)
        }
        let day = replayEngine.moment.tradeDate
        market.replayStands(at: day == replayEngine.liveTradeDate ? replayEngine.moment.timestamp : nil)
        var needs: Set<MarketNeed> = []
        for contract in contractsInSight {
            needs.insert(.replayDay(contract, tradeDate: day))
            needs.insert(.dailyHistory(contract))
        }
        market.setNeeds(needs, for: .past)
    }

    private func addChartsSet(to plan: inout MarketNeedPlan) {
        let snapshot = WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        let sets = snapshot.resolvedLists(
            heldSymbols: currentHeldUnderlyingSymbols(),
            activeAlertSymbols: currentActiveAlertSymbols()
        ).filter { !$0.isHidden }
        guard let set = chartsSet(among: sets) ?? sets.first else { return }
        // The tiles ask for the facts of those in sight; the others of a scan are only rows of it, as in the side bar.
        for symbol in set.symbols { plan.add(symbol: symbol, to: .chartsSet, withFacts: !set.isScanner) }
    }

    private func addStrip(to plan: inout MarketNeedPlan) {
        for symbol in settings.marketStripSymbols.prefix(KeelSettings.maxMarketStripSymbols) {
            // Outside regular hours the ETF stands in for its index.
            let proxy = knownContract(forSymbol: symbol)?.proxyETFSymbol
            for shown in [symbol] + (proxy.map { [$0] } ?? []) {
                plan.add(symbol: shown, to: .marketStrip)
                guard let contract = knownContract(forSymbol: shown) else { continue }
                if settings.showMarketStripMiniChart, !replayEngine.isReplaying {
                    plan.add(.smallChart(contract, extendedHours: true), to: .marketStrip)
                }
            }
        }
    }

    private func addList(to plan: inout MarketNeedPlan) {
        guard let list = listOnScreen else { return }
        if let code = list.scannerCode {
            plan.add(.scan(code), to: .watchlist)
        }
        if list.isScanner || overlays.popover?.id == WatchlistPickerPopoverViewModel.popoverId {
            plan.add(.scannerDescriptors, to: .watchlist)
        }
        // A scan names the contracts of its rows, and a row shows nothing else of them. Their details are asked for when a row is opened: fifty
        // questions at once took IBKR 83 seconds on the paper Gateway, and whatever else wanted a contract waited behind them.
        for symbol in list.symbols {
            plan.add(symbol: symbol, to: .watchlist, withFacts: !list.isScanner)
        }
    }

    /// What the columns of the table of positions need beside the quotes, and only for the positions they can say something of (`A123`).
    private func addColumns(to plan: inout MarketNeedPlan) {
        guard navigation.portfolioDisplayMode == .list, portfolioState.activeTab == .positions else { return }
        let columns = portfolioState.columnLayout.visibleColumns
        let figures = Set(columns.compactMap(\.figures)), needsOwnDetails = columns.contains(where: \.needsOwnDetails)
        for contract in Set(livePositions.map(\.contract)) {
            if contract.kind == .option {
                if needsOwnDetails { plan.add(.contractFacts(contract), to: .portfolio) }
                continue
            }
            let known = market.facts(contract.symbol).value?.contract ?? contract
            let applying = figures.filter { $0 != .fund || known.kind == .etf }
            if !applying.isEmpty { plan.add(.columns(known, applying), to: .portfolio) }
            if columns.contains(.earnings), known.kind == .stock { plan.add(.earnings(contract.symbol), to: .portfolio) }
            if columns.contains(.borrowFee) { plan.add(.borrowFee(contract.symbol), to: .portfolio) }
        }
    }

    private func addPortfolio(to plan: inout MarketNeedPlan) {
        // The column of beta-weighted delta and the stress test count in shares of the benchmark.
        plan.add(symbol: PortfolioCalculator.benchmarkSymbol, to: .portfolio)
        let benchmark = knownContract(forSymbol: PortfolioCalculator.benchmarkSymbol)
        let underlyings = Set(effectivePositions.map(\.contract.symbol))
        for symbol in underlyings {
            guard let contract = knownContract(forSymbol: symbol) else { continue }
            if let facts = market.facts(contract).value, facts.beta == nil, let benchmark {
                plan.add(.dailyHistory(contract), to: .portfolio)
                plan.add(.dailyHistory(benchmark), to: .portfolio)
            }
        }

        addColumns(to: &plan)

        guard navigation.portfolioDisplayMode == .gallery else { return }
        let charted: Set<String>
        switch portfolioState.activeTab {
        case .positions: charted = underlyings
        case .orders: charted = Set(effectiveOpenOrders.map(\.contract.symbol))
        case .filled, .cancelled: charted = []
        }
        for symbol in charted where !replayEngine.isReplaying {
            if let contract = knownContract(forSymbol: symbol) {
                plan.add(.smallChart(contract, extendedHours: true), to: .portfolioGallery)
            }
        }
    }

    // MARK: - What Has Arrived

    /// What IB has said about the symbols of the market strip and the ETFs that stand in for its indices.
    func marketStripInstruments() -> [String: MarketStripInstrument] {
        var instruments: [String: MarketStripInstrument] = [:]
        let symbols = settings.marketStripSymbols.prefix(KeelSettings.maxMarketStripSymbols).map(SymbolDirectory.normalizeSymbol)
        for symbol in symbols + symbols.compactMap({ knownContract(forSymbol: $0)?.proxyETFSymbol }) {
            let contract = knownContract(forSymbol: symbol), why = priceReason(for: contract)
            instruments[symbol] = MarketStripInstrument(
                contract: contract,
                quote: contract.flatMap(quote(for:)),
                chart: settings.showMarketStripMiniChart
                    ? contract.map { smallChart(for: $0, count: MarketStripViewModel.miniChartSampleCount, extendedHours: true) } ?? []
                    : [],
                refusal: refusal(ofSymbol: symbol) ?? why.map { localizer.sentence($0, now: clock.now) },
                why: why
            )
        }
        return instruments
    }

    /// The points of a small chart of today, or of the replayed day up to its moment.
    func smallChart(for contract: Contract, count: Int, extendedHours: Bool = false) -> [Double] {
        guard replayEngine.isReplaying else {
            return market.smallChartPoints(for: contract, count: count, extendedHours: extendedHours)
        }
        let moment = replayEngine.moment
        return market.smallChartPoints(
            for: contract, count: count, extendedHours: extendedHours, tradeDate: moment.tradeDate, upTo: moment.timestamp
        )
    }

    /// One sentence when IB Gateway refuses a symbol or its quotes; `nil` while it gives them or has not answered.
    public func refusal(ofSymbol symbol: String) -> String? {
        if let contract = knownContract(forSymbol: symbol) {
            guard quote(for: contract) == nil, !replayEngine.isReplaying else { return nil }
            if case .refused(let error) = market.quote(contract) { return refusalSentence(error) }
            return nil
        }
        if case .refused(let error) = market.contract(symbol) { return refusalSentence(error) }
        return nil
    }

    /// What IB Gateway does not give, in one sentence.
    public func refusalSentence(_ error: BrokerError) -> String {
        localizer.refusalSentence(error, now: clock.now, areServersAway: isOnlyIBKRAway)
    }

    // MARK: - What the Hub Has Changed

    /// A symbol whose contract IB has named meanwhile can be asked for now, and a scan names the members of its list.
    func marketHubDidChange() {
        if symbolsWithoutContract.contains(where: { market.knownContract($0) != nil }) || !symbolsWaitingForBeta.isEmpty {
            updateMarketNeeds()
        }
        if replayEngine.isReplaying, !isUpdatingMarketNeeds { updatePastNeeds() }
        takeScannerRows()
        heldReturn.look()
        waitingAdds.look()
    }

    /// Positions whose beta IB has not given and whose daily bars nobody has asked for.
    private var symbolsWaitingForBeta: [String] {
        guard isPortfolioOnScreen else { return [] }
        let asked = market.needs(for: .portfolio)
        return Set(livePositions.map(\.contract.symbol)).filter { symbol in
            guard let contract = knownContract(forSymbol: symbol), let facts = market.facts(contract).value else { return false }
            return facts.beta == nil && !asked.contains(.dailyHistory(contract))
                && market.knownContract(PortfolioCalculator.benchmarkSymbol) != nil
        }
    }

    // MARK: - The Quote of a Past Moment

    /// The quote at the moment of the replay; `nil` until the bars of that day are there. Options have no past quotes.
    func pastQuote(for contract: Contract) -> Quote? {
        let moment = replayEngine.moment
        if let kept = pastQuotes[contract.id], kept.version == stateVersion, kept.moment == moment { return kept.quote }
        let quote = market.pastQuote(for: contract, at: moment.timestamp)
        pastQuotes[contract.id] = (stateVersion, moment, quote)
        return quote
    }
}

extension Localizer {
    /// What IB Gateway does not give, in one sentence: the same in the lists, the strip and the preview panel.
    func refusalSentence(_ error: BrokerError, now: Date, areServersAway: Bool = false) -> String {
        switch error {
        case .unknownSymbol(let symbol) where !symbol.isEmpty:
            return format("market.unknownSymbol", symbol)
        case .notConnected:
            return string(areServersAway ? "market.serversAway" : "market.notConnected")
        case .gatewayError(-1, _):
            // No refusal of IBKR: the question what the symbol is has had no answer so far.
            return string("market.askedAgain")
        case .gatewayError(MarketHub.quoteLimitErrorCode, _):
            return string("market.noFreeLine")
        case _ where MarketHub.isTakenElsewhere(error):
            return string("market.elsewhere")
        case .gatewayError(let code, let message):
            return format("market.refusedWithCode", "\(code)", message)
        default:
            let reason = error.description
            return format("market.refused", language == .english ? reason : TradingPhrases(localizer: self, now: now).line(reason))
        }
    }
}

/// Collects the needs of the store's surfaces and the symbols whose contract is not known yet.
@MainActor
struct MarketNeedPlan {
    static let surfaces: [MarketSurface] = [
        .positions, .orders, .alerts, .activeSymbol, .marketStrip, .watchlist, .portfolio, .portfolioGallery,
        .chartsSet, .addSymbol, .condition
    ]

    private let store: KeelStore
    /// The first quote of a surface keeps its line longest (`A97`).
    private(set) var needs: [MarketSurface: [MarketNeed]] = [:]
    private(set) var unresolved: Set<String> = []

    init(store: KeelStore) {
        self.store = store
    }

    mutating func add(_ need: MarketNeed, to surface: MarketSurface) {
        needs[surface, default: []].append(need)
    }

    /// The facts and the quote of a symbol; only the facts while nobody knows whether it is a stock, an ETF or an index.
    /// - Parameter withFacts: `false` leaves the facts of a known contract to whoever shows them.
    mutating func add(symbol: String, to surface: MarketSurface, isAlert: Bool = false, withFacts: Bool = true) {
        guard !symbol.isEmpty else { return }
        let known = store.market.knownContract(symbol)
        if withFacts || known == nil { add(.facts(symbol), to: surface) }
        guard let contract = known else {
            unresolved.insert(SymbolDirectory.normalizeSymbol(symbol))
            return
        }
        store.takeOver(contract)
        add(isAlert ? .alertQuote(contract) : .quote(contract), to: surface)
    }

    /// The quote of a contract, and for an option that of the shares behind it.
    mutating func add(_ contract: Contract, to surface: MarketSurface, isAlert: Bool = false) {
        guard contract.kind == .option else {
            add(symbol: contract.symbol, to: surface, isAlert: isAlert)
            return
        }
        add(isAlert ? .alertQuote(contract) : .quote(contract), to: surface)
        add(symbol: contract.symbol, to: surface, isAlert: isAlert)
    }
}
