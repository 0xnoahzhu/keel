import Foundation
import KeelDomain
import KeelStorage

// One search for a symbol, wherever one is added (`PLAN.md` A120): the market strip, the lock screen's stocks and the price condition of an
// order offer the same matches, taken with the same keys. What differs between them stands in `SymbolSearchPlace`.

/// One symbol that the search offers.
public struct SymbolSearchRow: Sendable, Hashable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    /// Index, ETF, or the exchange; for one that is there already, where it is.
    public let trailingText: String
    public let tooltip: String?
    public let canAdd: Bool
    public let isHighlighted: Bool
}

public enum SymbolSearchState: Sendable, Hashable {
    /// Nothing is typed: what the field takes.
    case hint(String)
    case searching(String)
    /// Nothing found, or IB cannot be asked.
    case message(String)
    case results([SymbolSearchRow])
    /// Nothing is typed: what people put there, and what this person holds.
    case suggested(String, [SymbolSearchRow])

    public var rows: [SymbolSearchRow] {
        switch self {
        case .results(let rows), .suggested(_, let rows): rows
        case .hint, .searching, .message: []
        }
    }
}

/// A symbol that was found or is suggested.
struct FoundSymbol: Sendable, Hashable {
    let symbol: String
    var name = ""
    var kind: AssetKind = .stock
    /// Empty for a suggestion that Keel has not met yet.
    var exchange = ""
    var conId: Int?
    var contract: Contract?

    init(symbol: String, name: String = "", kind: AssetKind = .stock, exchange: String = "", conId: Int? = nil) {
        (self.symbol, self.name, self.kind, self.exchange, self.conId) = (symbol, name, kind, exchange, conId)
    }

    init(_ contract: Contract, name: String? = nil) {
        symbol = contract.symbol
        self.name = name ?? contract.name ?? ""
        kind = contract.kind
        exchange = contract.primaryExchange ?? contract.exchange
        conId = contract.conId
        self.contract = contract
    }

    /// A symbol of the person that Keel has not met in this run: its name, where Keel's own list of well-known ones has it.
    init(unmet symbol: String) {
        let known = LockSymbolList.canonicalSearchCatalog.first { $0.symbol == symbol }
        self.init(symbol: symbol, name: known?.name ?? "", kind: known?.kind ?? .stock, exchange: known?.primaryExchange ?? "", conId: known?.conId)
    }

    /// True when Keel has not yet met this symbol's name or exchange (so the broker layer should be asked once).
    var needsLookup: Bool {
        kind != .index && (name.isEmpty || exchange.isEmpty)
    }

    /// Nil while nobody has said what it is.
    var lockEntry: LockSymbolEntry? {
        get throws(StorageError) {
            guard !exchange.isEmpty else { return nil }
            return try LockSymbolEntry(symbol: symbol, name: name, primaryExchange: exchange, kind: kind, conId: conId, isBuiltIn: false)
        }
    }

    /// The four indexes of Keel and the four funds that follow them, as the strip suggests them.
    static let forStrip: [FoundSymbol] = Contract.builtInIndices.map { FoundSymbol($0) } + ["SPY", "QQQ", "IWM", "DIA"].map { FoundSymbol(unmet: $0) }
}

/// Per-store memory of unmet suggested symbols already asked of the broker layer, so each is looked up once.
struct SuggestedSymbolCache: Sendable {
    var resolved: [String: FoundSymbol?] = [:]
    var inFlight: Set<String> = []
}

/// What one of the places that search for a symbol does its own way.
@MainActor
struct SymbolSearchPlace {
    let field: HeldReturn.Field
    /// Beginning of the keys of its words: `title`, `there`, `there.tip`, `none`.
    let words: String
    /// Why nothing can be added now.
    var offReason: () -> String?
    var isThere: (String) -> Bool = { _ in false }
    var suggested: () -> [FoundSymbol] = { [] }
    /// What Keel knows already under exactly this symbol: Return takes it without waiting for IBKR.
    var known: (String) -> FoundSymbol? = { _ in nil }
    /// Asks IBKR.
    var find: (String) async throws -> [FoundSymbol]
    /// Returns whether it is there now.
    var add: (FoundSymbol) async -> Bool
    /// The popover stays for the next one.
    var staysOpen = false
}

@MainActor
public final class SymbolSearchViewModel {
    public static let width: Double = 360
    public static let rowHeight: Double = 28
    public static let headHeight: Double = 22
    public static let visibleRows = 10
    static let mostSuggested = 8

    public let store: KeelStore
    public var onChange: (@MainActor () -> Void)?
    /// The search has closed because a symbol was added; the argument is false when it closed because the person was done.
    public var onClosed: (@MainActor (_ hasAdded: Bool) -> Void)?

    public private(set) var isOpen = false
    public private(set) var typedText = ""
    private var answeredQuery = ""
    private var matches: [FoundSymbol] = []
    private var refusal: String?
    /// The symbol that was chosen and could not be added: said until something else is done.
    private var notAdded: String?
    /// The row to which an arrow key or the pointer has moved the highlight since the last letter.
    private var pointedAt: String?
    private var isAdding = false
    private let search = DelayedSearch()
    private var suggestionTask: Task<Void, Never>?
    private let place: SymbolSearchPlace

    init(store: KeelStore, place: SymbolSearchPlace) {
        self.store = store
        self.place = place
    }

    private var localizer: Localizer { store.localizer }

    private func text(_ key: String, _ values: [String: String] = [:]) -> String {
        localizer.slotted("\(place.words).\(key)", values)
    }

    /// Why the button that opens the search is dimmed.
    public var offReason: String? { place.offReason() }
    public var title: String { text("title") }
    public var placeholder: String { localizer.string("settings.lock.search.placeholder") }

    public func open() {
        guard place.offReason() == nil, !isOpen else { return }
        reset()
        isOpen = true
        onChange?()
        lookUpSuggestedIfNeeded()
    }

    public func close() { close(hasAdded: false) }

    private func close(hasAdded: Bool) {
        guard isOpen else { return }
        store.heldReturn.end()
        reset()
        isOpen = false
        onChange?()
        onClosed?(hasAdded)
    }

    private func reset() {
        search.cancel()
        suggestionTask?.cancel()
        suggestionTask = nil
        typedText = ""
        answeredQuery = ""
        matches = []
        refusal = nil
        notAdded = nil
        pointedAt = nil
    }

    /// Asks IBKR 400 ms after the last change, so typing a name costs one request.
    public func type(_ text: String) {
        guard isOpen else { return }
        typedText = text
        notAdded = nil
        pointedAt = nil
        store.heldReturn.end()
        let query = query
        if query.isEmpty {
            search.cancel()
            answeredQuery = ""
            matches = []
            lookUpSuggestedIfNeeded()
        } else if query == answeredQuery {
            search.cancel()
            suggestionTask?.cancel()
            suggestionTask = nil
        } else {
            suggestionTask?.cancel()
            suggestionTask = nil
            search.start(after: SettingsViewModel.searchDelay, clock: store.clock) { [weak self] in await self?.run(query) }
        }
        onChange?()
    }

    /// Asks the broker layer once for each suggested symbol that has no name or exchange yet, the same way typed search does.
    private func lookUpSuggestedIfNeeded() {
        guard isOpen, query.isEmpty, store.connectionState.isConnected else { return }
        let pending = offered
            .filter(\.needsLookup)
            .map(\.symbol)
            .filter { store.suggestedSymbolCache.resolved.index(forKey: $0) == nil && !store.suggestedSymbolCache.inFlight.contains($0) }
        guard !pending.isEmpty else { return }
        suggestionTask?.cancel()
        suggestionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for symbol in pending {
                guard !Task.isCancelled, self.isOpen, self.query.isEmpty, self.store.connectionState.isConnected else { break }
                guard self.store.suggestedSymbolCache.resolved.index(forKey: symbol) == nil,
                      self.store.suggestedSymbolCache.inFlight.insert(symbol).inserted else { continue }
                defer { self.store.suggestedSymbolCache.inFlight.remove(symbol) }
                let answer = await self.store.log.attempt("look up suggested symbol", ["symbol": symbol]) {
                    try await self.place.find(symbol)
                }
                if let answer {
                    let exact = answer.first { $0.symbol.caseInsensitiveCompare(symbol) == .orderedSame }
                    self.store.suggestedSymbolCache.resolved[symbol] = .some(exact)
                    if let contract = exact?.contract, self.store.knownContract(forSymbol: symbol) == nil {
                        self.store.rememberContract(contract)
                    }
                    if self.isOpen, self.query.isEmpty {
                        self.onChange?()
                    }
                } else if self.store.connectionState.isConnected, !Task.isCancelled {
                    // Broker failed while connected: remember so Keel does not ask in a loop.
                    self.store.suggestedSymbolCache.resolved[symbol] = .some(nil)
                }
            }
        }
    }

    private var query: String { LockSymbolList.normalizeSearchQuery(typedText) }

    private func run(_ asked: String) async {
        let answer = await store.log.attempt("search for a symbol") { try await place.find(asked) }
        // Something else was typed while IBKR answered.
        guard isOpen, query == asked else { return }
        answeredQuery = asked
        matches = answer ?? []
        refusal = answer != nil ? nil : store.connectionState.isConnected
            ? localizer.string("symbolSearch.noAnswer") : localizer.string("settings.lock.offline")
        onChange?()
        store.heldReturn.look()
    }

    // MARK: Rows

    private var offered: [FoundSymbol] {
        guard query.isEmpty else { return query == answeredQuery ? matches : [] }
        var seen = Set<String>()
        return Array(place.suggested().filter { !place.isThere($0.symbol) && seen.insert($0.symbol).inserted }.prefix(Self.mostSuggested))
            .map(enriched)
    }

    private func enriched(_ found: FoundSymbol) -> FoundSymbol {
        guard found.needsLookup, let cached = store.suggestedSymbolCache.resolved[found.symbol], let resolved = cached else { return found }
        return resolved
    }

    private var returnRows: [ReturnInField.Row] {
        offered.map { .init(id: $0.symbol, symbol: $0.symbol, canBeTaken: !place.isThere($0.symbol)) }
    }

    /// The highlight stands only on a symbol that can be added: the last one pointed at, or else the one that was typed. Of the suggestions
    /// none is chosen before an arrow key or the pointer.
    private var highlighted: String? {
        query.isEmpty ? pointedAt : ReturnInField.highlight(typed: typedText, rows: returnRows, pointedAt: pointedAt)
    }

    public var state: SymbolSearchState {
        // The connection went while the rows stood here: none of them can be taken.
        if let offReason { return .message(offReason) }
        if let notAdded { return .message(localizer.slotted("symbolSearch.notAdded", ["sym": notAdded])) }
        let offered = offered
        if query.isEmpty {
            return offered.isEmpty ? .hint(localizer.string("settings.lock.search.hint")) : .suggested(localizer.string("symbolSearch.suggested"), rows(offered))
        }
        if query != answeredQuery { return .searching(localizer.string("settings.search.searching")) }
        if let refusal { return .message(refusal) }
        guard !offered.isEmpty else { return .message(text("none", ["text": typedText.trimmingCharacters(in: .whitespaces)])) }
        return .results(rows(offered))
    }

    private func rows(_ found: [FoundSymbol]) -> [SymbolSearchRow] {
        let highlighted = highlighted
        return found.map { found in
            let isThere = place.isThere(found.symbol)
            return SymbolSearchRow(
                symbol: found.symbol, name: found.name, trailingText: isThere ? text("there") : whatItIs(found),
                tooltip: isThere ? text("there.tip", ["sym": found.symbol]) : nil, canAdd: !isThere, isHighlighted: found.symbol == highlighted
            )
        }
    }

    private func whatItIs(_ found: FoundSymbol) -> String {
        switch found.kind {
        case .index: localizer.string("palette.kind.index")
        case .etf: localizer.string("palette.kind.etf")
        default: found.exchange
        }
    }

    public func pointAt(_ symbol: String) {
        guard highlighted != symbol, returnRows.contains(where: { $0.id == symbol && $0.canBeTaken }) else { return }
        pointedAt = symbol
        onChange?()
    }

    // MARK: Taking One

    private var answer: ReturnInField.Answer {
        query.isEmpty ? .ready : query != answeredQuery ? .waiting : refusal != nil ? .refused : .ready
    }

    private func takeReturn() async {
        let typed = typedText
        if query.isEmpty {
            if let pointedAt { await add(pointedAt) }
            return
        }
        switch ReturnInField.outcome(typed: typed, rows: returnRows, pointedAt: pointedAt, answer: answer) {
        case .take(let symbol):
            await add(symbol)
        case .wait:
            if let known = place.known(query), !place.isThere(known.symbol) {
                await add(known)
                return
            }
            store.holdReturn(
                in: place.field,
                stands: { [weak self] in self?.isOpen == true && self?.typedText == typed },
                answer: { [weak self] in self?.answer ?? .refused },
                take: { [weak self] in await self?.takeReturn() }
            )
        case .nothing:
            break
        }
    }

    /// Adds a symbol that is offered. Where several are added in a row the field is empty for the next one, until there is no room left.
    @discardableResult
    public func add(_ symbol: String) async -> Bool {
        guard let found = offered.first(where: { $0.symbol == symbol }) else { return false }
        return await add(found)
    }

    @discardableResult
    private func add(_ found: FoundSymbol) async -> Bool {
        let act = LoggedAct(store.log, "add-found-symbol", ["symbol": found.symbol, "to": String(describing: place.field)]); defer { act.end() }
        guard !isAdding, place.offReason() == nil, !place.isThere(found.symbol) else { return act.no("it cannot be added") }
        isAdding = true
        defer { isAdding = false }
        let typed = typedText
        guard await place.add(found) else {
            // Closed or typed on meanwhile, the person has turned to something else.
            if isOpen, typedText == typed {
                notAdded = found.symbol
                onChange?()
            }
            return act.no("it was not kept")
        }
        guard place.staysOpen, place.offReason() == nil else {
            close(hasAdded: true)
            return true
        }
        reset()
        onChange?()
        lookUpSuggestedIfNeeded()
        return true
    }

    /// Keys of the search field: Up and Down move the highlight, Return adds, Esc closes the search only, Tab stays in the field.
    public func handleKey(_ event: KeyInputEvent) async -> Bool {
        guard isOpen, event.modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.key {
        case .escape:
            close()
        case .tab:
            break
        case .arrowDown, .arrowUp:
            let addable = returnRows.filter(\.canBeTaken).map(\.id)
            notAdded = nil
            guard !addable.isEmpty else { break }
            // Nothing is highlighted while the typed symbol is there already: the first step goes to the first row.
            let index = highlighted.flatMap(addable.firstIndex).map { $0 + (event.key == .arrowDown ? 1 : -1) } ?? 0
            pointedAt = addable[min(max(index, 0), addable.count - 1)]
            onChange?()
        case .return:
            await takeReturn()
        default:
            return false
        }
        return true
    }
}

// MARK: - The Places

extension KeelStore {
    /// What the person holds, the stock of an option too, in the order of the positions.
    var heldSymbols: [FoundSymbol] {
        livePositions.map(\.contract).map { contract in
            knownContract(forSymbol: contract.symbol).map { FoundSymbol($0) }
                ?? (contract.kind == .option ? FoundSymbol(unmet: contract.symbol) : FoundSymbol(contract))
        }
    }

    /// The stocks and ETFs of the person's own lists.
    var listedStocks: [FoundSymbol] {
        watchlists.filter { !$0.isAutomatic }.flatMap(\.symbols).filter { !Contract.isBuiltInIndex($0) }.map { symbol in
            knownContract(forSymbol: symbol).map { FoundSymbol($0) } ?? FoundSymbol(unmet: symbol)
        }.filter { $0.kind == .stock || $0.kind == .etf }
    }

    /// The search below the symbol of a price condition of an order: the one that is chosen goes into the field.
    public func makeConditionSearch(take: @escaping @MainActor (String) -> Void) -> SymbolSearchViewModel {
        SymbolSearchViewModel(store: self, place: SymbolSearchPlace(
            field: .orderCondition,
            words: "symbolSearch.condition",
            offReason: { [weak self] in self?.connectionState.isConnected == true ? nil : self?.localizer.string("settings.lock.offline") },
            suggested: { [weak self] in FoundSymbol.forStrip + (self?.heldSymbols ?? []) },
            known: { [weak self] in self?.knownSymbol($0) },
            find: { [weak self] in try await self?.findSymbols($0) ?? [] },
            add: { [weak self] found in
                if let contract = found.contract { self?.rememberContract(contract) }
                take(found.symbol)
                return true
            }
        ))
    }

    /// A stock, ETF or index that Keel has met before.
    func knownSymbol(_ symbol: String) -> FoundSymbol? {
        knownContract(forSymbol: symbol).flatMap { [.stock, .etf, .index].contains($0.kind) && $0.symbol == symbol ? FoundSymbol($0) : nil }
    }

    /// What IBKR finds for the text: US stocks and ETFs, and the indexes that Keel shows.
    func findSymbols(_ query: String) async throws -> [FoundSymbol] {
        let found = try await broker.searchSymbols(query: query).filter { [.stock, .etf, .index].contains($0.contract.kind) }
        return found.prefix(LockSymbolList.maxSearchResults).map { FoundSymbol($0.contract, name: $0.name) }
    }
}
