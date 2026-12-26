import Foundation
import KeelDomain
import KeelStorage

// The search field of the toolbar (⌘K, `SEARCH.md`, A163). It finds symbols, pages, Portfolio tabs, Notifications, Keyboard
// Shortcuts, Settings, panes and individual settings — and does nothing else: no typed orders, no cancelling, connecting,
// locking, or commands that change state (the owner, 2026-12-25). While empty it shows the four recent symbols and Go To.

/// One symbol row in the search panel.
public struct PaletteSymbolRow: Sendable, Hashable {
    public let contract: Contract
    public let symbol: String
    public let name: String
    /// `ETF` or `Index`; a stock is what everybody expects and says nothing.
    public let kindText: String?
    public let heldText: String?
    public let lastText: String
    public let changeText: String
    public let changeTone: TradingTone
}

/// One page, Portfolio tab, auxiliary window, Settings pane or individual setting row in the search panel.
public struct PalettePlaceRow: Sendable, Hashable {
    public let place: PalettePlace
    public let title: String
    /// Full title when `title` is a short search name (`nil` otherwise).
    public let fullTitle: String?
    /// Muted path behind `title` (`"Portfolio"`, `"Settings › General"`), or `nil`.
    public let subtitle: String?
    /// Shortcut from the menu bar table (`"⌘1"`, `"⇧⌘N"`, `"?"`, `"⌘,"`), or `nil`.
    public let shortcutText: String?
}

/// One selectable row in the search panel: either a symbol or a place.
public struct PaletteRow: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case symbol(PaletteSymbolRow)
        case place(PalettePlaceRow)
    }

    public let id: String
    public let kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }

    public var symbolRow: PaletteSymbolRow? {
        if case .symbol(let row) = kind { return row }
        return nil
    }

    public var placeRow: PalettePlaceRow? {
        if case .place(let row) = kind { return row }
        return nil
    }

    public var contract: Contract? { symbolRow?.contract }
    public var place: PalettePlace? { placeRow?.place }
    public var symbol: String { symbolRow?.symbol ?? "" }
    public var name: String { symbolRow?.name ?? placeRow?.title ?? "" }
    public var kindText: String? { symbolRow?.kindText }
    public var heldText: String? { symbolRow?.heldText }
    public var lastText: String { symbolRow?.lastText ?? "" }
    public var changeText: String { symbolRow?.changeText ?? "" }
    public var changeTone: TradingTone { symbolRow?.changeTone ?? .neutral }
    public var subtitle: String? { placeRow?.subtitle }
    public var shortcutText: String? { placeRow?.shortcutText }
    public var toolTipText: String {
        switch kind {
        case .symbol(let s): return s.name
        case .place(let p): return p.fullTitle ?? p.title
        }
    }

    /// What VoiceOver says of the row.
    public var spokenText: String {
        switch kind {
        case .symbol(let s):
            return [s.symbol, s.name, s.kindText, s.heldText, s.lastText, s.changeText]
                .compactMap(\.self).filter { !$0.isEmpty }.spokenList()
        case .place(let p):
            return [p.title, p.subtitle, p.shortcutText]
                .compactMap(\.self).filter { !$0.isEmpty }.spokenList()
        }
    }
}

/// One titled group of rows in the search panel (`Recent`, `Go To`, `Symbols`, `More Symbols`, `Settings`, `More Settings`).
public struct PaletteSection: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let rows: [PaletteRow]

    public init(id: String, title: String, rows: [PaletteRow]) {
        self.id = id
        self.title = title
        self.rows = rows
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
    /// Indexed pages, Portfolio tabs, shortcuts, Settings panes and individual settings.
    public var places: [PaletteIndexedPlace]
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
        places: [PaletteIndexedPlace]? = nil,
        isAccountKnown: Bool = true,
        now: Date,
        localizer: Localizer = .english
    ) {
        self.contracts = contracts
        self.quotes = quotes
        self.heldSymbols = heldSymbols
        self.recentSymbols = recentSymbols
        self.places = places ?? PalettePlaceIndex.staticPlaces(localizer: localizer)
        self.isAccountKnown = isAccountKnown
        self.now = now
        self.localizer = localizer
    }
}

public struct CommandPaletteViewModel: Sendable {
    public static let maximumRecents = 4
    static let maximumMatches = 8
    static let maximumPlaces = 5
    static let maximumSettings = 6

    /// Snapshot of sections and row ids at and above the user-chosen row, so late IBKR answers never move it.
    private struct PointedAnchor: Sendable, Hashable {
        struct SectionPrefix: Sendable, Hashable {
            let id: String
            let title: String
            let rowIds: [String]
        }
        let rowId: String
        let prefixSections: [SectionPrefix]
    }

    public private(set) var environment: PaletteEnvironment
    public private(set) var query: String
    public private(set) var sections: [PaletteSection] = []
    public private(set) var rows: [PaletteRow] = []
    /// Nil while the field is empty and nobody has moved to a row: Return then opens nothing.
    public private(set) var highlighted: Int?
    /// The row to which an arrow key or the pointer has moved the highlight since the last letter.
    private var pointedAt: String?
    private var pointedAnchor: PointedAnchor?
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
        pointedAnchor = nil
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

    /// The pointer or VoiceOver moved to a row. Even if `rowId` was already highlighted by default, choosing it with the
    /// pointer locks its place against late IBKR answers.
    public mutating func highlight(_ rowId: String) {
        guard let index = rows.firstIndex(where: { $0.id == rowId }) else { return }
        highlighted = index
        if pointedAt != rowId {
            pointedAt = rowId
            pointedAnchor = makeAnchor(for: rowId)
        }
    }

    public mutating func moveHighlight(by step: Int) {
        let count = rows.count
        guard count > 0 else { return }
        let next = highlighted.map { (($0 + step) % count + count) % count } ?? (step > 0 ? 0 : count - 1)
        highlighted = next
        let id = rows[next].id
        pointedAt = id
        pointedAnchor = makeAnchor(for: id)
    }

    public enum KeyOutcome: Sendable, Hashable {
        case ignored, handled, close
        /// Return came before IB had answered: it counts when the answer is there.
        case wait
        /// Opens this symbol on Trade.
        case open(Contract)
        /// Navigates to this page, Portfolio tab, window, Settings pane or single setting.
        case go(PalettePlace)
    }

    /// ↑ and ↓ walk through all groups and round the ends, Return takes what `ReturnInField` says, Esc closes.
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
    ///
    /// When the first row is a place (`ReturnInField.Row.symbol == nil`) and nobody moved the highlight, Return goes there at
    /// once without waiting for IBKR, unless the typed text itself could be an unknown ticker (1 to 5 ASCII letters, no blank,
    /// and IBKR has not answered yet): then Return waits and takes the place if IBKR brings no exact symbol.
    public func takeReturn() -> KeyOutcome {
        guard !trimmedQuery.isEmpty || pointedAt != nil else { return .handled }
        let effectiveAnswer: ReturnInField.Answer
        if answer == .waiting,
           pointedAt == nil,
           rows.first?.place != nil,
           !Self.couldBeUnknownSymbol(trimmedQuery) {
            effectiveAnswer = .ready
        } else {
            effectiveAnswer = answer
        }
        switch ReturnInField.outcome(typed: trimmedQuery, rows: returnRows, pointedAt: pointedAt, answer: effectiveAnswer) {
        case .wait:
            return .wait
        case .take(let id):
            guard let row = rows.first(where: { $0.id == id }) else { return .handled }
            switch row.kind {
            case .symbol(let symbolRow): return .open(symbolRow.contract)
            case .place(let placeRow): return .go(placeRow.place)
            }
        case .nothing:
            return .handled
        }
    }

    /// Up to five ASCII letters and no blank: could be a US stock ticker Keel does not know yet.
    static func couldBeUnknownSymbol(_ text: String) -> Bool {
        let count = text.count
        guard count >= 1 && count <= 5 else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        }
    }

    /// The highlight goes back to what the text says: the arrow keys and the pointer count only until Return is pressed.
    public mutating func forgetPointedRow() {
        pointedAt = nil
        pointedAnchor = nil
        rebuild()
    }

    /// Whether Return has to wait for IB.
    public var returnAnswer: ReturnInField.Answer { answer }

    // MARK: Texts

    public var placeholder: String { t("toolbar.searchPlaceholder") }
    public var compactPlaceholder: String { t("shortcuts.search") }

    /// First section title, kept for callers that read a single caption while empty.
    public var caption: String? { trimmedQuery.isEmpty ? sections.first?.title : nil }

    /// Shown instead of the rows when nothing fits.
    public var emptyText: String? {
        guard !trimmedQuery.isEmpty, rows.isEmpty else { return nil }
        if answer == .waiting { return t("watchlist.searchingIB") }
        if let refusal { return environment.localizer.refusalSentence(refusal, now: environment.now, areServersAway: environment.areServersAway) }
        return environment.isAccountKnown ? t("palette.empty", trimmedQuery) : t(environment.areServersAway ? "market.serversAway" : "market.notConnected")
    }

    /// Below the rows: that Keel is still searching while a Return waits for IB, why IB did not answer, or the offline note
    /// below pages and settings when there is no account or IB Gateway connection.
    public var searchingText: String? {
        guard !trimmedQuery.isEmpty, !rows.isEmpty else { return nil }
        if isReturnHeld { return t("watchlist.searchingIB") }
        if let refusal {
            return environment.localizer.refusalSentence(refusal, now: environment.now, areServersAway: environment.areServersAway)
        }
        if !environment.isAccountKnown {
            return t(environment.areServersAway ? "market.serversAway" : "market.notConnected")
        }
        return nil
    }

    /// The connection was away when the text was typed.
    public var wasNotAsked: Bool { refusal == .notConnected }

    // MARK: Rows and Sections

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var returnRows: [ReturnInField.Row] {
        rows.map { .init(id: $0.id, symbol: $0.symbolRow?.symbol, canBeTaken: true) }
    }

    private func t(_ key: String, _ arguments: String...) -> String {
        environment.localizer.format(key, arguments: arguments)
    }

    private mutating func rebuild() {
        if trimmedQuery.isEmpty {
            var built: [PaletteSection] = []
            let recents = recentContracts.map(symbolRow)
            if !recents.isEmpty {
                built.append(PaletteSection(id: "recent", title: t("palette.group.recent"), rows: recents))
            }
            let goTo = environment.places.filter(\.isInEmptyGoTo).map(placeRow)
            if !goTo.isEmpty {
                built.append(PaletteSection(id: "goTo", title: t("palette.group.goTo"), rows: goTo))
            }
            sections = built
            rows = built.flatMap(\.rows)
            if let pointedAt, !rows.contains(where: { $0.id == pointedAt }) {
                self.pointedAt = nil
                self.pointedAnchor = nil
            }
            highlighted = pointedAt.flatMap { id in rows.firstIndex { $0.id == id } }
            return
        }

        let fresh = buildFreshSections()
        if let anchor = pointedAnchor, let pointedAt,
           let anchored = applyAnchor(anchor, pointedId: pointedAt, fresh: fresh) {
            sections = anchored
        } else {
            sections = fresh
            if let pointedAt, !fresh.flatMap(\.rows).contains(where: { $0.id == pointedAt }) {
                self.pointedAt = nil
                self.pointedAnchor = nil
            }
        }
        rows = sections.flatMap(\.rows)
        let id = ReturnInField.highlight(typed: trimmedQuery, rows: returnRows, pointedAt: pointedAt)
        highlighted = rows.firstIndex { $0.id == id } ?? (rows.isEmpty ? nil : 0)
    }

    /// Computes sections in exact `SEARCH.md` §3 order without anchor pinning.
    private func buildFreshSections() -> [PaletteSection] {
        let lowerQuery = trimmedQuery.lowercased()
        let rankedContracts = allRankedContracts(lowerQuery: lowerQuery)

        // Tier 1: exact symbol match.
        let exactContracts = rankedContracts.filter { ReturnInField.isSame($0.symbol, trimmedQuery) }
        let exactIds = Set(exactContracts.map(\.id))
        let otherPool = rankedContracts.filter { !exactIds.contains($0.id) }
        let remainingSymbolSlots = max(0, Self.maximumMatches - exactContracts.count)
        let otherContracts = Array(otherPool.prefix(remainingSymbolSlots))

        // Tier 2 and Tier 4 matches in places and settings.
        let placeMatches = matchPlaces(lowerQuery: lowerQuery)
        let tier2Places = Array(placeMatches.tier2Places.prefix(Self.maximumPlaces))
        let tier2Settings = Array(placeMatches.tier2Settings.prefix(Self.maximumSettings))
        let remainingSettingSlots = max(0, Self.maximumSettings - tier2Settings.count)
        let tier4Settings = Array(placeMatches.tier4Settings.prefix(remainingSettingSlots))

        var built: [PaletteSection] = []
        if !exactContracts.isEmpty {
            built.append(PaletteSection(
                id: "symbols.exact",
                title: t("palette.group.symbols"),
                rows: exactContracts.map(symbolRow)
            ))
        }
        if !tier2Places.isEmpty {
            built.append(PaletteSection(
                id: "places",
                title: t("palette.group.goTo"),
                rows: tier2Places.map(placeRow)
            ))
        }

        if !otherContracts.isEmpty {
            if !tier2Settings.isEmpty {
                built.append(PaletteSection(
                    id: "settings.top",
                    title: t("palette.group.settings"),
                    rows: tier2Settings.map(placeRow)
                ))
            }
            built.append(PaletteSection(
                id: "symbols.more",
                title: exactContracts.isEmpty ? t("palette.group.symbols") : t("palette.group.moreSymbols"),
                rows: otherContracts.map(symbolRow)
            ))
            if !tier4Settings.isEmpty {
                built.append(PaletteSection(
                    id: "settings.more",
                    title: tier2Settings.isEmpty ? t("palette.group.settings") : t("palette.group.moreSettings"),
                    rows: tier4Settings.map(placeRow)
                ))
            }
        } else {
            let allSettings = tier2Settings + tier4Settings
            if !allSettings.isEmpty {
                built.append(PaletteSection(
                    id: "settings.all",
                    title: t("palette.group.settings"),
                    rows: allSettings.map(placeRow)
                ))
            }
        }
        return built
    }

    // MARK: Late-Answer Anchoring

    private func makeAnchor(for rowId: String) -> PointedAnchor? {
        var prefix: [PointedAnchor.SectionPrefix] = []
        for section in sections {
            if let index = section.rows.firstIndex(where: { $0.id == rowId }) {
                prefix.append(.init(id: section.id, title: section.title, rowIds: section.rows[...index].map(\.id)))
                return PointedAnchor(rowId: rowId, prefixSections: prefix)
            }
            prefix.append(.init(id: section.id, title: section.title, rowIds: section.rows.map(\.id)))
        }
        return nil
    }

    /// Keeps every section and row up to and including `pointedId` in its exact place, and puts any newly arrived row
    /// that ranked above `pointedId` in `fresh` directly under `pointedId`.
    private func applyAnchor(_ anchor: PointedAnchor, pointedId: String, fresh: [PaletteSection]) -> [PaletteSection]? {
        // Freshly rendered lookup so live quote ticks update even inside anchored rows.
        var rowById: [String: PaletteRow] = [:]
        for section in fresh {
            for row in section.rows where rowById[row.id] == nil { rowById[row.id] = row }
        }
        // Any previously anchored symbol that got pushed outside the top 8 by late arrivals is still refreshed from current contracts/matches.
        let allContractsById: [String: Contract] = {
            var map: [String: Contract] = [:]
            for c in known { map["symbol-\(c.id)"] = c }
            for m in matches where m.contract.kind != .option { map["symbol-\(m.contract.id)"] = m.contract }
            return map
        }()
        let allPlacesById = Dictionary(environment.places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        func latestRow(for id: String) -> PaletteRow? {
            if let r = rowById[id] { return r }
            if let c = allContractsById[id] { return symbolRow(c) }
            if let p = allPlacesById[id] { return placeRow(p) }
            return nil
        }

        // Rebuild the locked prefix up to and including `pointedId`.
        var result: [PaletteSection] = []
        var lockedIds = Set<String>()
        var usedSymbols = 0
        for sec in anchor.prefixSections {
            var kept: [PaletteRow] = []
            for id in sec.rowIds {
                guard let row = latestRow(for: id) else { continue }
                kept.append(row)
                lockedIds.insert(id)
                if row.symbolRow != nil { usedSymbols += 1 }
            }
            if !kept.isEmpty {
                result.append(PaletteSection(id: sec.id, title: sec.title, rows: kept))
            }
        }
        guard lockedIds.contains(pointedId), !result.isEmpty else { return nil }

        // Partition fresh rows not in `lockedIds` into those that ranked above `pointedId` vs below it.
        let freshFlat: [(sectionId: String, sectionTitle: String, row: PaletteRow)] = fresh.flatMap { sec in
            sec.rows.map { (sec.id, sec.title, $0) }
        }
        let pointedFreshIndex = freshFlat.firstIndex { $0.row.id == pointedId }
        var above: [(sectionId: String, sectionTitle: String, row: PaletteRow)] = []
        var below: [(sectionId: String, sectionTitle: String, row: PaletteRow)] = []
        for (idx, item) in freshFlat.enumerated() where !lockedIds.contains(item.row.id) {
            if let pointedFreshIndex, idx < pointedFreshIndex {
                above.append(item)
            } else if pointedFreshIndex == nil && item.row.symbolRow != nil {
                // Anchored symbol fell below the fresh top 8: any new symbol in fresh ranked above it.
                above.append(item)
            } else {
                below.append(item)
            }
        }

        // Enforce the 8-symbol cap: locked prefix first, then `above` symbols (so exact SE is never dropped), then `below`.
        var symbolBudget = max(0, Self.maximumMatches - usedSymbols)
        func takeWithinBudget(_ list: [(sectionId: String, sectionTitle: String, row: PaletteRow)]) -> [(sectionId: String, sectionTitle: String, row: PaletteRow)] {
            var out: [(sectionId: String, sectionTitle: String, row: PaletteRow)] = []
            for item in list {
                if item.row.symbolRow != nil {
                    guard symbolBudget > 0 else { continue }
                    symbolBudget -= 1
                }
                out.append(item)
            }
            return out
        }
        above = takeWithinBudget(above)
        below = takeWithinBudget(below)

        func isSymbolSectionId(_ id: String) -> Bool { id.hasPrefix("symbols") }
        func isSettingSectionId(_ id: String) -> Bool { id.hasPrefix("settings") }

        var emittedSymbolSection = result.contains { isSymbolSectionId($0.id) }
        var emittedSettingSection = result.contains { isSettingSectionId($0.id) }
        var sawSymbolAfterSetting = false
        for sec in result {
            if isSettingSectionId(sec.id) { emittedSettingSection = true }
            if isSymbolSectionId(sec.id), emittedSettingSection { sawSymbolAfterSetting = true }
        }

        // Append `above` items directly under the chosen row.
        for item in above {
            if isSymbolSectionId(item.sectionId), let last = result.last, isSymbolSectionId(last.id) {
                result[result.count - 1] = PaletteSection(id: last.id, title: last.title, rows: last.rows + [item.row])
            } else if let last = result.last, last.id == item.sectionId {
                result[result.count - 1] = PaletteSection(id: last.id, title: last.title, rows: last.rows + [item.row])
            } else {
                let title: String
                if isSymbolSectionId(item.sectionId) {
                    title = emittedSymbolSection ? t("palette.group.moreSymbols") : t("palette.group.symbols")
                    emittedSymbolSection = true
                    if emittedSettingSection { sawSymbolAfterSetting = true }
                } else if isSettingSectionId(item.sectionId) {
                    title = (emittedSettingSection && sawSymbolAfterSetting) ? t("palette.group.moreSettings") : t("palette.group.settings")
                    emittedSettingSection = true
                } else {
                    title = item.sectionTitle
                }
                result.append(PaletteSection(id: "\(item.sectionId).above.\(result.count)", title: title, rows: [item.row]))
            }
        }

        // Append `below` items in their natural sections.
        for item in below {
            if let last = result.last,
               (last.id == item.sectionId
                || (isSymbolSectionId(last.id) && isSymbolSectionId(item.sectionId) && item.sectionId != "symbols.exact")) {
                result[result.count - 1] = PaletteSection(id: last.id, title: last.title, rows: last.rows + [item.row])
            } else {
                let title: String
                if isSymbolSectionId(item.sectionId) {
                    title = emittedSymbolSection ? t("palette.group.moreSymbols") : t("palette.group.symbols")
                    emittedSymbolSection = true
                    if emittedSettingSection { sawSymbolAfterSetting = true }
                } else if isSettingSectionId(item.sectionId) {
                    title = (emittedSettingSection && sawSymbolAfterSetting) ? t("palette.group.moreSettings") : t("palette.group.settings")
                    emittedSettingSection = true
                } else {
                    title = item.sectionTitle
                }
                result.append(PaletteSection(id: item.sectionId, title: title, rows: [item.row]))
            }
        }

        return result
    }

    // MARK: Place & Settings Matching (`SEARCH.md` §3)

    private struct PlaceMatches {
        let tier2Places: [PaletteIndexedPlace]
        let tier2Settings: [PaletteIndexedPlace]
        let tier4Settings: [PaletteIndexedPlace]
    }

    private func matchPlaces(lowerQuery q: String) -> PlaceMatches {
        let hasCJK = q.unicodeScalars.contains(where: Self.isCJK)
        let len = q.count
        let minPrefixLen = hasCJK ? 1 : 2
        let minInsideLen = hasCJK ? 1 : 3
        guard len >= minPrefixLen else {
            return PlaceMatches(tier2Places: [], tier2Settings: [], tier4Settings: [])
        }

        var tier2Places: [(subRank: Int, kindRank: Int, order: Int, item: PaletteIndexedPlace)] = []
        var tier2Settings: [(subRank: Int, kindRank: Int, order: Int, item: PaletteIndexedPlace)] = []
        var tier4Settings: [(subRank: Int, kindRank: Int, order: Int, item: PaletteIndexedPlace)] = []

        var seenPlaceIds = Set<String>()
        for item in environment.places {
            guard seenPlaceIds.insert(item.id).inserted else { continue }
            if let subRank = Self.namePrefixRank(item.searchNames, query: q, hasCJK: hasCJK, allowCJKSubstring: item.category == .place) {
                switch item.category {
                case .place:
                    tier2Places.append((subRank, item.kindRank, item.orderIndex, item))
                case .setting:
                    tier2Settings.append((subRank, item.kindRank, item.orderIndex, item))
                }
                continue
            }

            guard item.category == .setting else { continue }
            if let subRank = Self.tier4Rank(
                names: item.searchNames,
                extraWords: item.extraWords,
                query: q,
                allowInside: len >= minInsideLen
            ) {
                tier4Settings.append((subRank, item.kindRank, item.orderIndex, item))
            }
        }

        func sort<T>(_ list: [(subRank: Int, kindRank: Int, order: Int, item: T)]) -> [T] {
            list.sorted { ($0.subRank, $0.kindRank, $0.order) < ($1.subRank, $1.kindRank, $1.order) }.map(\.item)
        }

        return PlaceMatches(
            tier2Places: sort(tier2Places),
            tier2Settings: sort(tier2Settings),
            tier4Settings: sort(tier4Settings)
        )
    }

    /// Tier 2: 0 if any name begins with `query`; 1 if a later word of any name begins with `query` (or CJK substring for Go To places).
    private static func namePrefixRank(
        _ names: [String],
        query: String,
        hasCJK: Bool,
        allowCJKSubstring: Bool
    ) -> Int? {
        var best: Int?
        for name in names {
            if name.hasPrefix(query) { return 0 }
            if matchesLaterWordPrefix(name, query: query) {
                best = min(best ?? Int.max, 1)
            } else if hasCJK && allowCJKSubstring && name.contains(query) {
                best = min(best ?? Int.max, 1)
            }
        }
        return best
    }

    /// Tier 4: extra word prefix (0 = starts, 1 = later word starts), or inside a word of name (2) or extra word (3).
    private static func tier4Rank(
        names: [String],
        extraWords: [String],
        query: String,
        allowInside: Bool
    ) -> Int? {
        var best: Int?
        for word in extraWords {
            if word.hasPrefix(query) { return 0 }
            if matchesLaterWordPrefix(word, query: query) {
                best = min(best ?? Int.max, 1)
            }
        }
        if let best { return best }
        guard allowInside else { return nil }
        for name in names where name.contains(query) {
            return 2
        }
        for word in extraWords where word.contains(query) {
            return 3
        }
        return nil
    }

    /// True if any word after the start of `text` (delimited by non-alphanumeric characters) starts with `query`.
    private static func matchesLaterWordPrefix(_ text: String, query: String) -> Bool {
        var index = text.startIndex
        var wasSeparator = false
        while index < text.endIndex {
            let ch = text[index]
            let isSep = !(ch.isLetter || ch.isNumber)
            if wasSeparator && !isSep {
                if text[index...].hasPrefix(query) { return true }
            }
            wasSeparator = isSep
            index = text.index(after: index)
        }
        return false
    }

    private static func isCJK(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2A6DF:
            return true
        default:
            return false
        }
    }

    // MARK: Symbols (`SymbolRanking`, G08)

    /// An option is found through its stock.
    private var known: [Contract] { environment.contracts.filter { $0.kind != .option } }

    private var recentContracts: [Contract] {
        environment.recentSymbols.prefix(Self.maximumRecents).compactMap { symbol in known.first { $0.symbol == symbol } }
    }

    /// All ranked contracts matching `lowerQuery`, in the exact `SymbolRanking` order used across all symbol fields.
    private func allRankedContracts(lowerQuery: String) -> [Contract] {
        func ranked(_ contracts: [Contract], keepsUnmatched: Bool) -> [Contract] {
            SymbolRanking.ranked(contracts, typed: lowerQuery, keepsUnmatched: keepsUnmatched, symbol: \.symbol, name: { $0.name ?? "" })
        }
        let known = known
        let ids = Set(known.map(\.id))
        let found = matches.map(\.contract).filter { $0.kind != .option && !ids.contains($0.id) }
        return ranked(ranked(known, keepsUnmatched: false) + found, keepsUnmatched: true)
    }

    private func symbolRow(_ contract: Contract) -> PaletteRow {
        let quote = environment.quotes[contract.id]
        let change = quote?.changePercent
        return PaletteRow(
            id: "symbol-\(contract.id)",
            kind: .symbol(PaletteSymbolRow(
                contract: contract,
                symbol: contract.symbol,
                name: contract.name ?? "",
                kindText: contract.kind == .stock ? nil : t("palette.kind.\(contract.kind)"),
                heldText: environment.heldSymbols.contains(contract.symbol) ? t("palette.symbol.held") : nil,
                lastText: KeelFormat.price(quote?.shownPrice),
                changeText: environment.localizer.closeInPlaceOfChange(quote) ?? KeelFormat.percent(change),
                changeTone: change.map { $0 > 0 ? .up : $0 < 0 ? .down : .neutral } ?? .neutral
            ))
        )
    }

    private func placeRow(_ indexed: PaletteIndexedPlace) -> PaletteRow {
        PaletteRow(
            id: indexed.id,
            kind: .place(PalettePlaceRow(
                place: indexed.place,
                title: indexed.title,
                fullTitle: indexed.fullTitle,
                subtitle: indexed.subtitle,
                shortcutText: indexed.shortcutText
            ))
        )
    }
}
