import Foundation
import KeelDomain
import KeelStorage

// "Search or type an order" (⌘K): symbols, typed orders, days to replay, commands, pages and lists
// (`FEATURE-SPEC.md` §1, `palette.js`).

// MARK: - Pieces

/// What a row or a button of the palette does. The store carries it out; nothing here ever sends an order.
public enum PaletteAction: Sendable, Hashable {
    /// Opens the order window with the typed order.
    case openTicket(OrderDraft)
    /// Opens the typed order in the window and goes on to its review when nothing stands against it.
    case reviewOrder(OrderDraft)
    case showSymbol(Contract, page: WorkspacePageId, view: TradeSubView)
    case trade(Contract, side: OrderSide)
    /// A trade date and the minute from its midnight in New York; evening sessions before it count down from zero.
    case replay(TradeDate, minute: Int)
    case backToToday
    case command(CommandId)
    case page(WorkspacePageId)
    case list(id: String)
    case newAlert(Contract)
    /// Writes an example into the field.
    case type(String)
}

public enum PaletteGroupId: String, Sendable, Hashable, Codable, CaseIterable {
    case recent, examples, alert, order, symbols, time, commands, pages
}

public struct PaletteButton: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let action: PaletteAction
    public let disabledReason: String?

    public var isEnabled: Bool { disabledReason == nil }
}

public struct PaletteFact: Sendable, Hashable, Identifiable {
    public let id: String
    public let label: String
    public let value: String
    public let tone: TradingTone
}

public struct PaletteLine: Sendable, Hashable, Identifiable {
    public let id: Int
    public let level: OrderDiagnosticLevel
    public let text: String
}

/// A typed order as Keel understood it.
public struct PaletteOrderCard: Sendable, Hashable {
    /// Nil for a close with nothing held.
    public let side: OrderSide?
    public let sideText: String
    public let summary: String
    public let facts: [PaletteFact]
    /// What stands against the order, what to look at, and what was assumed.
    public let lines: [PaletteLine]
    public let note: String
    public let buttons: [PaletteButton]
}

public struct PaletteRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public var subtitle: String?
    /// `⌥⌘A`, for a command of the menu bar.
    public var shortcut: String?
    /// Ticker of a symbol row; the title is then the company's name.
    public var symbol: String?
    public var kindText: String?
    public var heldText: String?
    /// Typed text, shown in the figures' font.
    public var isExample = false
    public var order: PaletteOrderCard?
    public var buttons: [PaletteButton] = []
    /// What Return and a click do; nil when the row can only be read.
    public var action: PaletteAction?
    public var disabledReason: String?

    public var isEnabled: Bool { action != nil && disabledReason == nil }
}

public struct PaletteGroup: Sendable, Hashable, Identifiable {
    public let id: PaletteGroupId
    public let title: String
    public let rows: [PaletteRow]
}

/// Something used from the palette before.
public enum PaletteRecent: Sendable, Hashable, Codable {
    case symbol(contractId: String)
    case command(CommandId)
}

/// What the palette searches in.
public struct PaletteEnvironment: Sendable {
    public var contracts: [Contract]
    /// Quotes by `Contract.id`.
    public var quotes: [String: Quote]
    public var positions: [Position]
    /// `nil` until IB Gateway has named one: the palette still knows pages, commands and symbols, and no order.
    public var account: AccountFigures?
    public var activeContract: Contract?
    public var lists: [WatchlistSet]
    public var menus: [MenuSection]
    public var gate: TradeActionGate
    public var schedule: SessionSchedule
    public var now: Date
    public var localizer: Localizer
    public var orderWording: OrderWordingChoice

    public init(
        contracts: [Contract],
        quotes: [String: Quote] = [:],
        positions: [Position] = [],
        account: AccountFigures?,
        activeContract: Contract? = nil,
        lists: [WatchlistSet] = [],
        menus: [MenuSection] = [],
        gate: TradeActionGate = .allowed,
        schedule: SessionSchedule = .usEquities,
        now: Date,
        localizer: Localizer = .english,
        orderWording: OrderWordingChoice = .long
    ) {
        self.orderWording = orderWording
        self.contracts = contracts
        self.quotes = quotes
        self.positions = positions
        self.account = account
        self.activeContract = activeContract
        self.lists = lists
        self.menus = menus
        self.gate = gate
        self.schedule = schedule
        self.now = now
        self.localizer = localizer
        self.orderWording = orderWording
    }
}

// MARK: - Palette

public struct CommandPaletteViewModel: Sendable {
    public static let examples = ["buy nvda 100 @ 184", "sell aapl 50 stp 220", "close nvda"]
    public static let maximumRecents = 5
    static let maximumMatches = 6

    public private(set) var environment: PaletteEnvironment
    public private(set) var query: String
    public private(set) var recents: [PaletteRecent]
    public private(set) var highlighted = 0
    /// The row to which an arrow key or the pointer has moved the highlight since the last letter.
    private var pointedAt: String? {
        didSet {
            let symbols = rows.filter { $0.id.hasPrefix(Self.symbolRowPrefix) }
            pointedSymbol = symbols.firstIndex { $0.id == pointedAt }.flatMap { place in symbols[place].symbol.map { .init(symbol: $0, place: place) } }
        }
    }
    /// The same row among the symbols.
    private var pointedSymbol: ReturnInField.PointedRow?
    private static let symbolRowPrefix = "symbol-"
    public private(set) var groups: [PaletteGroup] = []
    /// What IB found for the typed text, beside the symbols Keel knows.
    private var matches: [SymbolSearchMatch] = []
    /// How IB stands to the typed text.
    private var answer = ReturnInField.Answer.ready
    private var refusal: BrokerError?
    /// Return was pressed before IB had answered: the panel says that Keel is still searching.
    public var isReturnHeld = false

    public init(environment: PaletteEnvironment, query: String = "", recents: [PaletteRecent] = []) {
        self.environment = environment
        self.query = query
        self.recents = Array(recents.prefix(Self.maximumRecents))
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

    /// The contract of a typed order whose price Keel does not know yet.
    public var contractWithoutPrice: Contract? {
        guard let contract = typedOrder(trimmedQuery)?.contract, contract.isTradable, (environment.quotes[contract.id]?.last ?? 0) <= 0 else {
            return nil
        }
        return contract
    }

    /// The text IB is asked about: a symbol or a company name, and the symbol of a typed order that Keel does not know. Nil
    /// for every other order, a time and an empty field.
    public var searchText: String? {
        let text = trimmedQuery
        guard !text.isEmpty, typedTime(text) == nil else { return nil }
        if let order = typedOrder(text) { return order.contract == nil && !order.symbol.isEmpty ? order.symbol : nil }
        guard Self.alertSymbol(in: text) == nil else { return nil }
        return Self.symbolPart(of: text)
    }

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

    public var rows: [PaletteRow] { groups.flatMap(\.rows) }
    public var highlightedRow: PaletteRow? { rows.indices.contains(highlighted) ? rows[highlighted] : nil }

    /// The pointer or VoiceOver moved to a row.
    public mutating func highlight(_ rowId: String) {
        guard rowId != highlightedRow?.id, let index = rows.firstIndex(where: { $0.id == rowId }) else { return }
        highlighted = index
        pointedAt = rowId
    }

    public mutating func moveHighlight(by step: Int) {
        let count = rows.count
        guard count > 0 else { return }
        highlighted = ((highlighted + step) % count + count) % count
        pointedAt = rows[highlighted].id
    }

    public enum KeyOutcome: Sendable, Hashable {
        case ignored, handled, close
        /// Return came before IB had answered: it counts when the answer is there.
        case wait
        case perform(PaletteAction)
    }

    /// ↑ and ↓ go round, Return runs what `ReturnInField` says, Esc closes. Return on a typed order opens the order window with
    /// it: an order is never sent from here.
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
    public mutating func takeReturn() -> KeyOutcome {
        let outcome = ReturnInField.outcome(typed: typedForReturn, rows: returnRows, pointedAt: pointedAt, answer: returnAnswer)
        switch outcome {
        case .wait:
            return .wait
        case .take(let id):
            guard let row = rows.first(where: { $0.id == id }), let action = choose(row) else { return .handled }
            return .perform(action)
        case .nothing:
            return .handled
        }
    }

    /// The highlight goes back to what the text says: the arrow keys and the pointer count only until Return is pressed.
    public mutating func forgetPointedRow() {
        pointedAt = nil
        rebuild()
    }

    /// Whether Return has to wait. A typed order can need more than the name of its symbol: without a price Keel may not know
    /// what the line means.
    public var returnAnswer: ReturnInField.Answer {
        if answer == .ready, let row = rows.first, row.order != nil, !row.isEnabled, contractWithoutPrice != nil { return .waiting }
        return answer
    }

    /// A path says more than its symbol; one that is not complete yet ("mu/") still means the symbol.
    private var typedForReturn: String {
        let text = trimmedQuery
        return rows.contains { $0.order != nil || $0.id.hasPrefix("path-") } ? text : Self.symbolPart(of: text)
    }

    /// An order, a time and a path say themselves what they mean: their row stands for the whole text.
    private var returnRows: [ReturnInField.Row] {
        let isWaiting = returnAnswer == .waiting
        return rows.map { row in
            let isWhole = (row.order != nil && !isWaiting) || row.id == "time" || row.id.hasPrefix("path-")
            return .init(id: row.id, symbol: isWhole ? typedForReturn : row.symbol, canBeTaken: row.isEnabled)
        }
    }

    /// Runs a row. An example is typed into the field and shows what it means; everything else is the store's to do.
    public mutating func choose(_ row: PaletteRow) -> PaletteAction? {
        guard row.isEnabled, let action = row.action else { return nil }
        return perform(action)
    }

    public mutating func choose(_ button: PaletteButton) -> PaletteAction? {
        button.isEnabled ? perform(button.action) : nil
    }

    private mutating func perform(_ action: PaletteAction) -> PaletteAction? {
        switch action {
        case .type(let text):
            type(text)
            return nil
        case .showSymbol(let contract, _, _), .trade(let contract, _):
            remember(.symbol(contractId: contract.id))
        case .command(let id):
            remember(.command(id))
        case .newAlert:
            remember(.command(.alert))
        default:
            break
        }
        return action
    }

    private mutating func remember(_ recent: PaletteRecent) {
        recents = Array(([recent] + recents.filter { $0 != recent }).prefix(Self.maximumRecents))
    }

    public var placeholder: String { t("toolbar.searchPlaceholder") }

    /// Shown instead of the rows when nothing fits.
    public var emptyText: String? {
        guard !trimmedQuery.isEmpty, groups.isEmpty else { return nil }
        if answer == .waiting { return t("watchlist.searchingIB") }
        if let refusal { return environment.localizer.refusalSentence(refusal, now: environment.now) }
        return environment.account == nil ? t("market.notConnected") : t("palette.empty", trimmedQuery)
    }

    /// Below the rows: that Keel is still searching while a Return waits for IB, or why IB did not answer.
    public var searchingText: String? {
        guard !groups.isEmpty else { return nil }
        if isReturnHeld { return t("watchlist.searchingIB") }
        guard let refusal, refusal != .notConnected else { return nil }
        return environment.localizer.refusalSentence(refusal, now: environment.now)
    }

    /// The connection was away when the text was typed.
    public var wasNotAsked: Bool { refusal == .notConnected }

    // MARK: Helpers

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var phrases: TradingPhrases {
        TradingPhrases(localizer: environment.localizer, now: environment.now)
    }

    private func t(_ key: String, _ arguments: String...) -> String {
        environment.localizer.format(key, arguments: arguments)
    }
}

// MARK: - Rows

extension CommandPaletteViewModel {
    private mutating func rebuild() {
        groups = makeGroups()
        let rows = rows
        if let pointedAt, !rows.contains(where: { $0.id == pointedAt }) { self.pointedAt = nil }
        let id = ReturnInField.highlight(typed: typedForReturn, rows: returnRows, pointedAt: pointedAt)
        highlighted = rows.firstIndex { $0.id == id } ?? 0
    }

    private func group(_ id: PaletteGroupId, _ rows: [PaletteRow]) -> PaletteGroup? {
        rows.isEmpty ? nil : PaletteGroup(id: id, title: t("palette.group.\(id.rawValue)"), rows: rows)
    }

    private func makeGroups() -> [PaletteGroup] {
        let text = trimmedQuery
        guard !text.isEmpty else {
            return [group(.recent, recentRows), group(.examples, exampleRows)].compactMap(\.self)
        }
        if let time = typedTime(text) {
            return [group(.time, [timeRow(time)])].compactMap(\.self)
        }
        let order = typedOrder(text)
        return [
            group(.alert, alertRows(text)),
            group(.order, order.map { [orderRow($0)] } ?? []),
            group(.symbols, order == nil ? symbolRows(text) : []),
            group(.commands, commandRows(text)),
            group(.pages, pageRows(text.lowercased()))
        ].compactMap(\.self)
    }

    private var recentRows: [PaletteRow] {
        recents.compactMap { recent in
            switch recent {
            case .symbol(let id):
                return environment.contracts.first { $0.id == id }.map { symbolRow($0) }
            case .command(let id):
                return commands.first { $0.item.id == id }.map { commandRow($0.item, section: $0.section) }
            }
        }
    }

    private var exampleRows: [PaletteRow] {
        Self.examples.map { text in
            var row = PaletteRow(id: "example-\(text)", title: text)
            row.subtitle = t("palette.example")
            row.isExample = true
            row.action = .type(text)
            return row
        }
    }

    // MARK: Alert

    /// The symbol of `alert nvda` or `nvda alert`; an empty text for `alert` alone, nil for anything else.
    static func alertSymbol(in text: String) -> String? {
        let lower = text.lowercased()
        if let match = lower.wholeMatch(of: #/alerts?(?:\s+([a-z.]+))?/#) { return String(match.1 ?? "") }
        return lower.wholeMatch(of: #/([a-z.]+)\s+alerts?/#).map { String($0.1) }
    }

    private func alertRows(_ text: String) -> [PaletteRow] {
        guard let symbol = Self.alertSymbol(in: text) else { return [] }
        let contract = symbol.isEmpty
            ? environment.activeContract
            : environment.contracts.first { $0.kind != .option && $0.symbol.lowercased() == symbol }
        guard let contract else { return [] }
        var row = PaletteRow(id: "alert-\(contract.id)", title: t("palette.alert.title", contract.symbol))
        row.subtitle = t("palette.alert.subtitle")
        row.shortcut = commands.first { $0.item.id == .alert }?.item.shortcut?.displayString
        row.action = .newAlert(contract)
        return [row]
    }

    // MARK: Order

    private func typedOrder(_ text: String) -> ParsedCommand? {
        guard let account = environment.account else { return nil }
        var quotes: [String: Quote] = [:]
        for contract in universe { quotes[contract.symbol] = environment.quotes[contract.id] }
        let command = OrderCommandParser.parse(
            text,
            universe: universe,
            quotes: quotes,
            account: account,
            positions: environment.positions,
            now: environment.now,
            schedule: environment.schedule
        )
        return command.isOrderCommand ? command : nil
    }

    /// Stocks, ETFs and indices; a typed order never means an option.
    private var universe: [Contract] {
        var seen: Set<String> = []
        return (environment.contracts + matches.map(\.contract)).filter { $0.kind != .option && seen.insert($0.symbol).inserted }
    }

    private func orderRow(_ command: ParsedCommand) -> PaletteRow {
        let blocks = command.diagnostics.filter { $0.level == .block }
        let others = command.diagnostics.filter { $0.level != .block }
        // Not unknown, only not named yet.
        let isAsked = command.contract == nil && answer == .waiting
        let texts = (isAsked ? [] : blocks.map { ($0.level, $0.text) })
            + others.map { ($0.level, $0.text) }
            + command.defaults.map { (OrderDiagnosticLevel.info, $0) }
        let draft = command.isValid && blocks.isEmpty ? command.draft : nil
        let ticket = draft.map { PaletteAction.openTicket($0) }
        // Without a position there is no side: nothing would be bought or sold.
        let closesNothing = command.isClosingPosition && command.draft == nil
        var row = PaletteRow(id: "order", title: summary(command))
        row.order = PaletteOrderCard(
            side: closesNothing ? nil : command.side,
            sideText: closesNothing ? t("palette.order.closeWord") : t(command.side == .buy ? "ticket.side.buy" : "ticket.side.sell"),
            summary: summary(command),
            facts: command.draft == nil ? [] : facts(command),
            lines: (isAsked ? [PaletteLine(id: -1, level: .info, text: t("watchlist.searchingIB"))] : [])
                + texts.enumerated().map { PaletteLine(id: $0.offset, level: $0.element.0, text: phrases.text($0.element.1)) },
            note: t("palette.order.nothingSent"),
            buttons: draft.map { draft in
                [
                    PaletteButton(id: "ticket", title: t("palette.order.openTicket"), action: .openTicket(draft), disabledReason: nil),
                    PaletteButton(
                        id: "review",
                        title: t("palette.order.review"),
                        action: .reviewOrder(draft),
                        disabledReason: environment.gate.isAllowed ? nil : environment.gate.reason
                    )
                ]
            } ?? []
        )
        row.action = ticket
        row.disabledReason = ticket != nil ? nil : isAsked ? t("watchlist.searchingIB") : blocks.first.map { phrases.text($0.text) }
        return row
    }

    /// `"Buy 100 NVDA, limit 184.00 · stop 180.00 · good till cancelled"`: only what differs from a plain day order.
    private func summary(_ command: ParsedCommand) -> String {
        guard let draft = command.draft else {
            if command.isClosingPosition { return t("palette.order.closeSymbol", command.symbol) }
            return t(command.side == .buy ? "ticket.title.buy" : "ticket.title.sell", command.symbol)
        }
        let phrases = phrases
        if environment.orderWording == .short {
            let short = phrases.sentence(
                for: draft, quantity: Decimal(command.quantity), schedule: environment.schedule, now: environment.now, wording: .short
            )
            guard draft.hasBracket, let stop = draft.bracketStopPrice else { return short }
            return "\(short) \u{00B7} STP \(phrases.price(stop))"
        }
        let key = command.isClosingPosition
            ? "palette.order.close"
            : draft.side == .buy ? "ticket.sentence.buyShares" : "ticket.sentence.sellShares"
        let quote = command.contract.flatMap { environment.quotes[$0.id] }
        var parts = [phrases.joined([
            t(key, KeelFormat.integer(command.quantity), command.symbol),
            phrases.what(draft, quote: quote)
        ])]
        if draft.hasBracket, let stop = draft.bracketStopPrice { parts.append(t("ticket.what.stop", phrases.price(stop))) }
        if draft.tif != .day, draft.tif != .opg { parts.append(timeInForce(draft)) }
        if draft.tradingHours != .regular { parts.append(t("ticket.sentence.hours.\(draft.tradingHours.rawValue)")) }
        if draft.algoStrategy != nil {
            parts.append(t("ticket.sentence.adaptive", t("ticket.priority.\((draft.adaptivePriority ?? .normal).rawValue)")))
        }
        parts += draft.conditions.map { t("ticket.sentence.onlyIf", phrases.condition($0, isCancel: false)) }
        return parts.joined(separator: " \u{00B7} ")
    }

    private func timeInForce(_ draft: OrderDraft) -> String {
        if draft.tif == .gtd, let date = draft.goodTillDate, !date.isEmpty {
            return t("ticket.tif.words.untilDate", phrases.dayText(date))
        }
        return t("ticket.tif.words.\(draft.tif.rawValue)")
    }

    private func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// `"Limit 184.00 · stop 180.00"`: the type with its price, and the stop that goes with it.
    private func orderText(_ command: ParsedCommand, _ draft: OrderDraft) -> String {
        let quote = command.contract.flatMap { environment.quotes[$0.id] }
        var parts = [capitalized(phrases.what(draft, quote: quote))]
        if draft.hasBracket, let stop = draft.bracketStopPrice { parts.append(t("ticket.what.stop", phrases.price(stop))) }
        return parts.joined(separator: " \u{00B7} ")
    }

    private func facts(_ command: ParsedCommand) -> [PaletteFact] {
        guard let draft = command.draft else { return [] }
        func fact(_ id: String, _ value: String, _ tone: TradingTone = .neutral) -> PaletteFact {
            PaletteFact(id: id, label: t("palette.fact.label.\(id)"), value: value, tone: tone)
        }
        var facts = [
            fact("order", orderText(command, draft)),
            fact("tif", draft.tif == .day ? t("palette.fact.value.day") : capitalized(timeInForce(draft))),
            fact("hours", phrases.hoursLabel(draft.tradingHours)),
            fact("amount", command.notional > 0
                ? t(
                    "palette.order.amount",
                    KeelFormat.usd(command.notional),
                    KeelFormat.percent(command.percentOfNetLiquidation, decimals: 1, signed: false)
                )
                : KeelFormat.emDash)
        ]
        if draft.hasBracket, let stop = draft.bracketStopPrice, let entry = draft.limitPrice {
            facts.append(fact("loss", KeelFormat.usd(-abs(entry - stop) * Double(command.quantity)), .down))
        }
        return facts
    }

    // MARK: Symbols

    private static func symbolPart(of text: String) -> String {
        String(text.prefix { $0 != "/" }).trimmingCharacters(in: .whitespaces)
    }

    private func symbolRows(_ text: String) -> [PaletteRow] {
        let query = Self.symbolPart(of: text).lowercased()
        guard !query.isEmpty else { return [] }
        func ranked(_ contracts: [Contract], keepsUnmatched: Bool) -> [Contract] {
            SymbolRanking.ranked(contracts, typed: query, keepsUnmatched: keepsUnmatched, symbol: \.symbol, name: { $0.name ?? "" })
        }
        let known = environment.contracts.filter { $0.kind != .option }
        let ids = Set(known.map(\.id))
        let found = matches.map(\.contract).filter { $0.kind != .option && !ids.contains($0.id) }
        return ReturnInField.firstRows(
            ranked(ranked(known, keepsUnmatched: false) + found, keepsUnmatched: true),
            Self.maximumMatches, typed: query, pointedAt: pointedSymbol, symbol: \.symbol
        ).map { symbolRow($0) }
    }

    private func symbolRow(_ contract: Contract) -> PaletteRow {
        let indexReason = contract.isTradable ? nil : t("phrase.indexNotTradable")
        let hasOptions = matches.first { $0.contract.id == contract.id }?.hasOptions ?? true
        let tradeReason = indexReason ?? (environment.gate.isAllowed ? nil : environment.gate.reason)
        func button(_ id: String, _ action: PaletteAction, _ reason: String?) -> PaletteButton {
            PaletteButton(id: id, title: t("palette.symbol.\(id)"), action: action, disabledReason: reason)
        }
        var row = PaletteRow(id: "\(Self.symbolRowPrefix)\(contract.id)", title: contract.name ?? contract.symbol)
        row.symbol = contract.symbol
        row.kindText = t("palette.kind.\(contract.kind)")
        row.heldText = environment.positions.contains { $0.contract.symbol == contract.symbol && $0.quantity != 0 }
            ? t("palette.symbol.held")
            : nil
        row.buttons = [
            button("chart", .showSymbol(contract, page: .charts, view: .chart), nil),
            button(
                "options",
                .showSymbol(contract, page: .trade, view: .optionChain),
                indexReason ?? (hasOptions ? nil : t("palette.symbol.noOptions", contract.symbol))
            ),
            button("buy", .trade(contract, side: .buy), tradeReason),
            button("sell", .trade(contract, side: .sell), tradeReason)
        ]
        row.action = .showSymbol(contract, page: .trade, view: .chart)
        return row
    }

    // MARK: Commands

    /// The commands of the menu bar, without those of the system and the ones that open the palette itself.
    private var commands: [(section: MenuSection, item: MenuCommandItem)] {
        let sections = Dictionary(environment.menus.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CommandRouter.flatCommands(in: environment.menus).compactMap { id, item in
            guard let section = sections[id], !item.isSystemCommand, item.submenu == nil, !item.title.isEmpty,
                  item.id != .search, item.id != .find else { return nil }
            return (section, item)
        }
    }

    private func commandRow(_ item: MenuCommandItem, section: MenuSection, title: String? = nil) -> PaletteRow {
        let isEnabled = item.isEnabled && section.isEnabled
        var row = PaletteRow(id: "command-\(item.id.rawValue)", title: title ?? item.title)
        row.subtitle = section.title
        row.shortcut = item.shortcut?.displayString
        row.action = isEnabled ? .command(item.id) : nil
        row.disabledReason = isEnabled ? nil : item.disabledReason
        return row
    }

    /// Short English words for commands whose menu titles do not start with them.
    private static let commandWords: [(word: String, id: CommandId)] = [
        ("dark", .themeDark), ("light", .themeLight), ("auto", .themeAuto), ("lock", .lock), ("settings", .settings)
    ]

    private func commandRows(_ text: String) -> [PaletteRow] {
        let commands = commands
        let words = text.lowercased().split(separator: " ")
        var rows = commands
            .filter { command in words.allSatisfy { command.item.title.lowercased().contains($0) } }
            .prefix(Self.maximumMatches)
            .map { commandRow($0.item, section: $0.section, title: appearanceTitle($0.item.id)) }
        for (word, id) in Self.commandWords where word.hasPrefix(text.lowercased()) && !rows.contains(where: { $0.id == "command-\(id.rawValue)" }) {
            guard let command = commands.first(where: { $0.item.id == id }) else { continue }
            rows.append(commandRow(command.item, section: command.section, title: appearanceTitle(id)))
        }
        return rows
    }

    /// `Dark` alone says too little outside its submenu.
    private func appearanceTitle(_ id: CommandId) -> String? {
        switch id {
        case .themeDark, .themeLight, .themeAuto: t("palette.command.\(id.rawValue)")
        default: nil
        }
    }

    // MARK: Pages and Lists

    private func pageRows(_ text: String) -> [PaletteRow] {
        var rows: [PaletteRow] = []
        for page in WorkspacePageId.allCases {
            let title = t("page.\(page.rawValue)")
            guard page.rawValue.hasPrefix(text) || title.lowercased().hasPrefix(text) else { continue }
            var row = PaletteRow(id: "page-\(page.rawValue)", title: title)
            row.subtitle = t("palette.page")
            row.action = .page(page)
            rows.append(row)
        }
        for list in environment.lists where !list.isHidden {
            let title = listTitle(list)
            guard title.lowercased().hasPrefix(text) else { continue }
            var row = PaletteRow(id: "list-\(list.id)", title: title)
            row.subtitle = list.symbols.count == 1
                ? t("palette.listOne")
                : t("palette.list", KeelFormat.integer(list.symbols.count))
            row.action = .list(id: list.id)
            rows.append(row)
        }
        if let match = text.wholeMatch(of: #/([a-z.]+)/(options|charts?)/#),
           let contract = universe.first(where: { $0.symbol.lowercased() == match.1 }) {
            let isChain = match.2 == "options"
            var row = PaletteRow(
                id: "path-\(contract.id)",
                title: "\(contract.symbol) \u{00B7} \(isChain ? t("palette.optionChain") : t("page.charts"))"
            )
            if isChain, !contract.isTradable {
                row.disabledReason = t("phrase.indexNotTradable")
                row.subtitle = row.disabledReason
            } else {
                row.subtitle = t("palette.page")
                row.action = .showSymbol(contract, page: isChain ? .trade : .charts, view: isChain ? .optionChain : .chart)
            }
            rows.append(row)
        }
        return rows
    }

    private func listTitle(_ list: WatchlistSet) -> String {
        let key = "palette.autoList.\(list.id)"
        return list.isAutomatic && environment.localizer.hasKey(key) ? t(key) : list.name
    }
}

// MARK: - Typed Times

extension CommandPaletteViewModel {
    /// `replay 10:15`, `yesterday`, `mon 10:15`, `dec 2 3pm`, `@fri`, or `today`.
    enum TypedTime: Sendable, Hashable {
        case live
        case past(TradeDate, minute: Int?)
    }

    private static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Reads a day, a time of day, or both. A weekday alone stays a search unless `@`, `last` or `replay` stands before it.
    func typedTime(_ text: String) -> TypedTime? {
        var rest = text.lowercased()
        var isMarked = false
        if let word = rest.firstMatch(of: #/^replay\s+/#) {
            rest.removeSubrange(word.range)
            isMarked = true
        }
        if rest.hasPrefix("@") {
            rest = String(rest.dropFirst())
            isMarked = true
        }
        rest = rest.trimmingCharacters(in: .whitespaces)
        if ["live", "today", "now"].contains(rest) { return .live }

        var minute: Int?
        if let match = rest.firstMatch(of: #/(?:^|\s)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/#), match.2 != nil || match.3 != nil {
            let past = match.2.flatMap { Int($0) } ?? 0
            guard let hour = Int(match.1), hour <= 23, past <= 59, match.3 == nil || (1...12).contains(hour) else { return nil }
            // Without a.m. or p.m. the hours 1 to 7 are the afternoon.
            let hour24 = match.3.map { hour % 12 + ($0 == "pm" ? 12 : 0) } ?? ((1..<8).contains(hour) ? hour + 12 : hour)
            minute = hour24 * 60 + past
            rest = rest[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
        }
        let today = TradeDate(easternCalendarDateOf: environment.now)
        if rest.isEmpty { return minute.map { .past(today, minute: $0) } }
        if rest == "yesterday" { return .past(today.addingCalendarDays(-1), minute: minute) }
        if let match = rest.wholeMatch(of: #/(last\s+)?(sun|mon|tue|wed|thu|fri|sat)[a-z]*/#),
           let wanted = Self.weekdays.firstIndex(of: String(match.2)) {
            guard isMarked || match.1 != nil || minute != nil else { return nil }
            var back = (today.weekday.rawValue - wanted + 7) % 7
            if match.1 != nil, back == 0 { back = 7 }
            return .past(today.addingCalendarDays(-back), minute: minute)
        }
        if let match = rest.wholeMatch(of: #/(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+(\d{1,2})/#),
           let month = Self.months.firstIndex(of: String(match.1)), let day = Int(match.2),
           let thisYear = TradeDate(validatingYear: today.year, month: month + 1, day: day) {
            // A date more than half a year ahead means last year's.
            let isLastYear = thisYear.calendarDays(from: today) > 180
            return (isLastYear ? TradeDate(validatingYear: today.year - 1, month: month + 1, day: day) : thisYear)
                .map { .past($0, minute: minute) }
        }
        return nil
    }

    private func timeRow(_ time: TypedTime) -> PaletteRow {
        guard case .past(var day, let typedMinute) = time else {
            var row = PaletteRow(id: "time", title: t("toolbar.backToToday"))
            row.subtitle = t("palette.time.live")
            row.action = .backToToday
            return row
        }
        let schedule = environment.schedule
        let phrases = phrases
        let wall = EasternWallTime(date: environment.now)
        guard day <= wall.calendarDate else {
            var row = PaletteRow(id: "time", title: t("palette.time.future"))
            row.subtitle = t("palette.time.onlyBack")
            row.disabledReason = row.subtitle
            return row
        }
        var notes: [String] = []
        // Sunday evening belongs to Monday's trade date: only a time outside every session moves the day back.
        func session(_ minute: Int?) -> SessionKind {
            minute.map { schedule.session(wallTime: EasternWallTime(calendarDate: day, minuteOfDay: $0)) } ?? .closed
        }
        if !schedule.isTradingDay(day), session(typedMinute) == .closed {
            notes.append(schedule.holidayName(on: day).map { t("palette.time.holiday", phrases.day(day), phrases.term($0)) }
                ?? t("palette.time.noTrading", phrases.day(day)))
            day = schedule.previousTradingDay(before: day)
        }
        let isToday = day == wall.calendarDate
        var minute = typedMinute
            ?? (isToday ? schedule.regularOpenMinute(on: day) : schedule.regularCloseMinute(on: day))
            ?? 0
        if session(minute) == .closed, let end = schedule.afterHoursCloseMinute(on: day) { minute = min(minute, end) }
        if isToday, minute >= wall.minuteOfDay {
            notes.append(t("palette.time.later"))
            minute = max(0, wall.minuteOfDay - 1)
        }
        let moment = EasternWallTime(calendarDate: day, minuteOfDay: minute)
        let kind = schedule.session(wallTime: moment)
        let tradeDate = kind == .closed ? day : schedule.tradeDate(wallTime: moment)
        var row = PaletteRow(
            id: "time",
            title: t("palette.time.replay", phrases.day(day), KeelFormat.timeOfDay(minute: minute))
        )
        notes.append(PhraseBook(localizer: environment.localizer).sessionName(kind))
        row.subtitle = notes.joined(separator: " \u{00B7} ")
        row.action = .replay(tradeDate, minute: day.calendarDays(from: tradeDate) * 1_440 + minute)
        return row
    }
}
