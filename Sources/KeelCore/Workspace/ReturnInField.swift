import Foundation
import KeelDomain
import KeelStorage

/// What Return takes in a field where a symbol is typed (`PLAN.md` A54). One rule for the search panel, the add field of a
/// list, Add Symbol of the Charts page, the lock screen stocks and the symbols of the market strip.
///
/// The symbol that was typed is the one that is taken, however late IBKR names it: "V" and Return is Visa, also while Keel
/// knows only VIX.
public enum ReturnInField {
    /// One row that the field offers.
    public struct Row: Sendable, Hashable {
        public let id: String
        /// What has to be typed for exactly this row; nil for a row that no text names, such as a page.
        public let symbol: String?
        /// False for a symbol that the list has already, for example.
        public let canBeTaken: Bool

        public init(id: String, symbol: String?, canBeTaken: Bool) {
            self.id = id
            self.symbol = symbol
            self.canBeTaken = canBeTaken
        }
    }

    /// IBKR's answer for the text that stands in the field.
    public enum Answer: Sendable, Hashable {
        /// Asked, or still to be asked: the question waits for its turn or for the rest after the last letter.
        case waiting
        /// It has come, or there is nothing to ask.
        case ready
        case refused
    }

    public enum Outcome: Sendable, Hashable {
        case take(id: String)
        /// The Return is remembered until the answer comes (`HeldReturn`).
        case wait
        case nothing
    }

    /// - Parameter pointedAt: the row to which an arrow key or the pointer has moved the highlight since the last letter.
    public static func outcome(typed: String, rows: [Row], pointedAt: String?, answer: Answer) -> Outcome {
        if let pointedAt, let row = rows.first(where: { $0.id == pointedAt }) {
            return row.canBeTaken ? .take(id: row.id) : .nothing
        }
        if let exact = rows.first(where: { $0.symbol.map { isSame($0, typed) } == true }) {
            return exact.canBeTaken ? .take(id: exact.id) : .nothing
        }
        if answer == .waiting { return .wait }
        return rows.first(where: \.canBeTaken).map { .take(id: $0.id) } ?? .nothing
    }

    /// The row that is highlighted: the one Return takes once everything has been answered.
    public static func highlight(typed: String, rows: [Row], pointedAt: String?) -> String? {
        if let pointedAt, rows.contains(where: { $0.id == pointedAt }) { return pointedAt }
        guard case .take(let id) = outcome(typed: typed, rows: rows, pointedAt: nil, answer: .ready) else { return nil }
        return id
    }

    /// `brk.b` is `BRK B`.
    public static func isSame(_ symbol: String, _ typed: String) -> Bool {
        func plain(_ text: String) -> String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return ((try? Contract.normalizeUSSymbol(trimmed)) ?? trimmed).uppercased()
        }
        let typed = plain(typed)
        return !typed.isEmpty && plain(symbol) == typed
    }

    /// A row that was highlighted by hand, and its place among the symbols: what IBKR adds later does not move it.
    struct PointedRow: Sendable, Hashable {
        let symbol: String
        let place: Int
    }

    /// The first rows of a list that is cut off, and among them always the one that was typed and the one that was pointed at.
    static func firstRows<Item>(
        _ items: [Item], _ count: Int, typed: String, pointedAt: PointedRow? = nil, symbol: (Item) -> String
    ) -> [Item] {
        if let pointedAt, count > 0, let row = items.first(where: { symbol($0) == pointedAt.symbol }) {
            var others = firstRows(items.filter { symbol($0) != pointedAt.symbol }, count - 1, typed: typed, symbol: symbol)
            others.insert(row, at: min(max(0, pointedAt.place), others.count))
            return others
        }
        let first = Array(items.prefix(count))
        guard items.count > count, count > 0, !first.contains(where: { isSame(symbol($0), typed) }),
              let exact = items.first(where: { isSame(symbol($0), typed) }) else { return first }
        return first.dropLast() + [exact]
    }
}

/// The Return that was pressed before IBKR had answered. There is one at most, as one field has the keyboard.
///
/// It ends with the next key, a click, the closing of its field, the lock, a lost connection, a refused search, and after five
/// seconds. Then nothing opens and nothing is added by itself.
@MainActor
public final class HeldReturn {
    public enum Field: Sendable, Hashable {
        case palette, list, charts, lockStocks, marketStrip, orderCondition
    }

    public static let patience: Duration = .seconds(5)

    private struct Held {
        let field: Field
        /// Whether the field is still open with the same text.
        let stands: @MainActor () -> Bool
        let answer: @MainActor () -> ReturnInField.Answer
        let take: @MainActor () async -> Void
    }

    private var held: Held?
    private var patience: Task<Void, Never>?

    /// The field shows that Keel is still searching, or does so no longer.
    var onChange: (@MainActor () -> Void)?
    /// Does what the Return was for; the keys that come meanwhile wait for its end.
    var run: (@MainActor (_ work: @escaping @MainActor () async -> Void) -> Void)?

    public func isHeld(in field: Field) -> Bool { held?.field == field }

    func hold(
        in field: Field,
        clock: any KeelClock,
        stands: @escaping @MainActor () -> Bool,
        answer: @escaping @MainActor () -> ReturnInField.Answer,
        take: @escaping @MainActor () async -> Void
    ) {
        held = Held(field: field, stands: stands, answer: answer, take: take)
        patience?.cancel()
        patience = Task { @MainActor [weak self] in
            try? await clock.sleep(for: Self.patience)
            if !Task.isCancelled { self?.end() }
        }
        onChange?()
    }

    /// Forgets the Return.
    public func end() {
        guard held != nil else { return }
        held = nil
        patience?.cancel()
        patience = nil
        onChange?()
    }

    /// Something was answered: perhaps what the Return waits for.
    public func look() {
        guard let held else { return }
        guard held.stands() else { return end() }
        let answer = held.answer()
        // Asking can have ended it.
        guard self.held != nil, answer != .waiting else { return }
        end()
        if answer == .ready { run?(held.take) }
    }
}

// MARK: - The Store

extension KeelStore {
    public var heldReturn: HeldReturn { keyAnswers.heldReturn }

    func wireHeldReturn() {
        wireWaitingAdds()
        heldReturn.onChange = { [weak self] in self?.notifyT16StateChanged() }
        heldReturn.run = { [weak self] work in
            guard let self else { return }
            let answer = self.keyAnswers.answer(work)
            self.market.track { await answer.value }
        }
    }

    /// Remembers a Return until IBKR has answered: `take` is what the field does with it then.
    public func holdReturn(
        in field: HeldReturn.Field,
        stands: @escaping @MainActor () -> Bool,
        answer: @escaping @MainActor () -> ReturnInField.Answer,
        take: @escaping @MainActor () async -> Void
    ) {
        heldReturn.hold(
            in: field,
            clock: clock,
            stands: { [weak self] in self?.isLocked == false && stands() },
            answer: answer,
            take: take
        )
    }

    /// The state of the search for `typed`. A search that nobody has asked for yet, or that the last outage swallowed, is asked for.
    func searchAnswer(for typed: String, hasRows: Bool) -> ReturnInField.Answer {
        guard !typed.isEmpty else { return .ready }
        switch market.searchReading(typed) {
        case .ready: return .ready
        case .refused(let error) where hasRows && !(error == .notConnected && connectionState.isConnected): return .refused
        case .waiting, .refused: return market.search(typed).isReady ? .ready : .waiting
        }
    }

    /// The same without asking again.
    func searchAnswer(for typed: String) -> ReturnInField.Answer {
        switch market.searchReading(typed) {
        case .ready: .ready
        case .refused: .refused
        case .waiting: .waiting
        }
    }

    /// Asks IBKR for the symbols of the search panel: the newest text only, one question a second.
    @discardableResult
    public func searchSymbolsForPalette(_ text: String) -> MarketReading<[SymbolSearchMatch]> {
        guard connectionState.isConnected || text.isEmpty else { return .refused(.notConnected) }
        return market.search(text)
    }

    public func symbolSearchReading(_ text: String) -> MarketReading<[SymbolSearchMatch]> { market.searchReading(text) }

    /// How the rows of the add field of a list stand to `target`.
    func returnRows(_ matches: [SymbolSearchMatch], in target: WatchlistSet?) -> [ReturnInField.Row] {
        matches.map { .init(id: $0.symbol, symbol: $0.symbol, canBeTaken: target?.symbols.contains($0.symbol) != true) }
    }

    /// The row of the add field that is highlighted while nobody has moved the highlight.
    public func highlightedAddCandidate(_ matches: [SymbolSearchMatch], query: String, target: WatchlistSet?) -> String? {
        ReturnInField.highlight(typed: query, rows: returnRows(matches, in: target), pointedAt: nil)
    }

    /// Below the rows of the add field: `Searching IB…` while a Return waits for the answer, or why IB did not answer.
    public var addFieldSearchingText: String? {
        if let waitingAddsText { return waitingAddsText }
        guard case .refused(let error) = market.searchReading(typedAddQuery), error != .notConnected else { return nil }
        return refusalSentence(error)
    }
}
