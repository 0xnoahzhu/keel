import Foundation
import KeelDomain

// The search field of the toolbar (⌘K, `palette.js`). It finds symbols and companies and nothing else: no typed orders, no
// commands, no pages and no times (the owner, 2026-12-23; A60). While it is empty it shows the symbols looked at last.

/// One symbol that the search found.
public struct PaletteRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let contract: Contract
    public let symbol: String
    public let name: String
    /// `ETF` or `Index`; a stock is what everybody expects and says nothing.
    public let kindText: String?
    public let heldText: String?
    public let lastText: String
    public let changeText: String
    public let changeTone: TradingTone

    /// What VoiceOver says of the row.
    public var spokenText: String {
        [symbol, name, kindText, heldText, lastText, changeText].compactMap(\.self).filter { !$0.isEmpty }.spokenList()
    }
}

/// What the search works on.
public struct PaletteEnvironment: Sendable {
    public var contracts: [Contract]
    /// Quotes by `Contract.id`.
    public var quotes: [String: Quote]
    public var heldSymbols: Set<String>
    /// The symbols looked at last, newest first.
    public var recentSymbols: [String]
    /// IB Gateway has named an account since Keel was opened.
    public var isAccountKnown: Bool
    /// IB Gateway is there, and only IBKR is away.
    public var areServersAway = false
    public var now: Date
    public var localizer: Localizer

    public init(
        contracts: [Contract],
        quotes: [String: Quote] = [:],
        heldSymbols: Set<String> = [],
        recentSymbols: [String] = [],
        isAccountKnown: Bool = true,
        now: Date,
        localizer: Localizer = .english
    ) {
        self.contracts = contracts
        self.quotes = quotes
        self.heldSymbols = heldSymbols
        self.recentSymbols = recentSymbols
        self.isAccountKnown = isAccountKnown
        self.now = now
        self.localizer = localizer
    }
}

public struct CommandPaletteViewModel: Sendable {
    public static let maximumRecents = 5
    static let maximumMatches = 8

    public private(set) var environment: PaletteEnvironment
    public private(set) var query: String
    public private(set) var rows: [PaletteRow] = []
    /// Nil while the field is empty and nobody has moved to a row: Return then opens nothing.
    public private(set) var highlighted: Int?
    /// The row to which an arrow key or the pointer has moved the highlight since the last letter.
    private var pointedAt: String? {
        didSet { pointedSymbol = rows.firstIndex { $0.id == pointedAt }.map { .init(symbol: rows[$0].symbol, place: $0) } }
    }
    private var pointedSymbol: ReturnInField.PointedRow?
    /// What IB found for the typed text, beside the symbols Keel knows.
    private var matches: [SymbolSearchMatch] = []
    /// How IB stands to the typed text.
    private var answer = ReturnInField.Answer.ready
    private var refusal: BrokerError?
    /// Return was pressed before IB had answered: the panel says that Keel is still searching.
    public var isReturnHeld = false

    public init(environment: PaletteEnvironment, query: String = "") {
        self.environment = environment
        self.query = query
        rebuild()
    }

    // MARK: Input

    public mutating func type(_ text: String) {
        guard text != query else { return }
        query = text
        pointedAt = nil
        matches = []
        answer = .ready
        refusal = nil
        rebuild()
    }

    public mutating func receive(_ newEnvironment: PaletteEnvironment) {
        environment = newEnvironment
        rebuild()
    }

    /// The text IB is asked about. Nil while the field is empty.
    public var searchText: String? { trimmedQuery.isEmpty ? nil : trimmedQuery }

    /// Takes IB's answer for `text`. An answer that comes after the text changed is dropped.
    public mutating func receive(matches found: [SymbolSearchMatch], for text: String) {
        guard text == searchText else { return }
        matches = found
        answer = .ready
        refusal = nil
        rebuild()
    }

    /// How the search for `text` stands: on its way, answered or refused.
    public mutating func receive(_ reading: MarketReading<[SymbolSearchMatch]>, for text: String) {
        switch reading {
        case .ready(let found, _):
            receive(matches: found, for: text)
        case .waiting where text == searchText:
            answer = .waiting
            refusal = nil
            rebuild()
        case .refused(let error) where text == searchText:
            answer = .refused
            refusal = error
            rebuild()
        default:
            break
        }
    }

    public var highlightedRow: PaletteRow? { highlighted.flatMap { rows.indices.contains($0) ? rows[$0] : nil } }

    /// The pointer or VoiceOver moved to a row.
    public mutating func highlight(_ rowId: String) {
        guard rowId != highlightedRow?.id, let index = rows.firstIndex(where: { $0.id == rowId }) else { return }
        highlighted = index
        pointedAt = rowId
    }

    public mutating func moveHighlight(by step: Int) {
        let count = rows.count
        guard count > 0 else { return }
        let next = highlighted.map { (($0 + step) % count + count) % count } ?? (step > 0 ? 0 : count - 1)
        highlighted = next
        pointedAt = rows[next].id
    }

    public enum KeyOutcome: Sendable, Hashable {
        case ignored, handled, close
        /// Return came before IB had answered: it counts when the answer is there.
        case wait
        /// Opens this symbol.
        case open(Contract)
    }

    /// ↑ and ↓ go round, Return takes what `ReturnInField` says, Esc closes.
    public mutating func handleKey(_ event: KeyInputEvent) -> KeyOutcome {
        guard event.modifiers.isEmpty else { return .ignored }
        switch event.key {
        case .arrowDown:
            moveHighlight(by: 1)
            return .handled
        case .arrowUp:
            moveHighlight(by: -1)
            return .handled
        case .return:
            return takeReturn()
        case .escape:
            return .close
        default:
            return .ignored
        }
    }

    /// What Return does now.
    public func takeReturn() -> KeyOutcome {
        guard !trimmedQuery.isEmpty || pointedAt != nil else { return .handled }
        switch ReturnInField.outcome(typed: trimmedQuery, rows: returnRows, pointedAt: pointedAt, answer: answer) {
        case .wait:
            return .wait
        case .take(let id):
            return rows.first { $0.id == id }.map { .open($0.contract) } ?? .handled
        case .nothing:
            return .handled
        }
    }

    /// The highlight goes back to what the text says: the arrow keys and the pointer count only until Return is pressed.
    public mutating func forgetPointedRow() {
        pointedAt = nil
        rebuild()
    }

    /// Whether Return has to wait for IB.
    public var returnAnswer: ReturnInField.Answer { answer }

    // MARK: Texts

    public var placeholder: String { t("toolbar.searchPlaceholder") }

    /// Above the rows while the field is empty.
    public var caption: String? { trimmedQuery.isEmpty && !rows.isEmpty ? t("palette.group.recent") : nil }

    /// Shown instead of the rows when nothing fits.
    public var emptyText: String? {
        guard !trimmedQuery.isEmpty, rows.isEmpty else { return nil }
        if answer == .waiting { return t("watchlist.searchingIB") }
        if let refusal { return environment.localizer.refusalSentence(refusal, now: environment.now) }
        return environment.isAccountKnown ? t("palette.empty", trimmedQuery) : t(environment.areServersAway ? "market.serversAway" : "market.notConnected")
    }

    /// Below the rows: that Keel is still searching while a Return waits for IB, or why IB did not answer.
    public var searchingText: String? {
        guard !rows.isEmpty else { return nil }
        if isReturnHeld { return t("watchlist.searchingIB") }
        guard let refusal, refusal != .notConnected else { return nil }
        return environment.localizer.refusalSentence(refusal, now: environment.now)
    }

    /// The connection was away when the text was typed.
    public var wasNotAsked: Bool { refusal == .notConnected }

    // MARK: Rows

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var returnRows: [ReturnInField.Row] { rows.map { .init(id: $0.id, symbol: $0.symbol, canBeTaken: true) } }

    private func t(_ key: String, _ arguments: String...) -> String {
        environment.localizer.format(key, arguments: arguments)
    }

    private mutating func rebuild() {
        rows = (trimmedQuery.isEmpty ? recentContracts : foundContracts).map(row)
        if let pointedAt, !rows.contains(where: { $0.id == pointedAt }) { self.pointedAt = nil }
        guard !trimmedQuery.isEmpty || pointedAt != nil else { return highlighted = nil }
        let id = ReturnInField.highlight(typed: trimmedQuery, rows: returnRows, pointedAt: pointedAt)
        highlighted = rows.firstIndex { $0.id == id } ?? (rows.isEmpty ? nil : 0)
    }

    /// An option is found through its stock.
    private var known: [Contract] { environment.contracts.filter { $0.kind != .option } }

    private var recentContracts: [Contract] {
        environment.recentSymbols.prefix(Self.maximumRecents).compactMap { symbol in known.first { $0.symbol == symbol } }
    }

    /// In the one order that every symbol field has (`SymbolRanking`, G08).
    private var foundContracts: [Contract] {
        func ranked(_ contracts: [Contract], keepsUnmatched: Bool) -> [Contract] {
            SymbolRanking.ranked(contracts, typed: trimmedQuery.lowercased(), keepsUnmatched: keepsUnmatched, symbol: \.symbol, name: { $0.name ?? "" })
        }
        let known = known
        let ids = Set(known.map(\.id))
        let found = matches.map(\.contract).filter { $0.kind != .option && !ids.contains($0.id) }
        return ReturnInField.firstRows(
            ranked(ranked(known, keepsUnmatched: false) + found, keepsUnmatched: true),
            Self.maximumMatches, typed: trimmedQuery.lowercased(), pointedAt: pointedSymbol, symbol: \.symbol
        )
    }

    private func row(_ contract: Contract) -> PaletteRow {
        let quote = environment.quotes[contract.id]
        let change = quote?.changePercent
        return PaletteRow(
            id: "symbol-\(contract.id)",
            contract: contract,
            symbol: contract.symbol,
            name: contract.name ?? "",
            kindText: contract.kind == .stock ? nil : t("palette.kind.\(contract.kind)"),
            heldText: environment.heldSymbols.contains(contract.symbol) ? t("palette.symbol.held") : nil,
            lastText: KeelFormat.price(quote?.shownPrice),
            changeText: environment.localizer.closeInPlaceOfChange(quote) ?? KeelFormat.percent(change),
            changeTone: change.map { $0 > 0 ? .up : $0 < 0 ? .down : .neutral } ?? .neutral
        )
    }
}
