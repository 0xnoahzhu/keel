import Foundation
import KeelDomain
import KeelStorage

/// Symbols typed into the add field of a list whose Return came before the answer of IBKR (`PLAN.md` `A102`, point 5). Each waits on its
/// own, in the order in which they were typed, and the field is free for the next one.
///
/// They are given up when the field closes, with the lock and with a lost connection, and each of them after five seconds without an
/// answer; then the line under the field says so.
@MainActor
final class WaitingAdds {
    struct Entry: Sendable, Hashable {
        let typed: String
        let listId: String
        /// Taken already, and only waiting for its turn.
        var chosen: String?
    }

    /// Why a symbol was not added; those with one reason share its sentence.
    enum Refusal: Sendable, Hashable {
        case noMatch, silent, inListAlready(String), refused(String)
    }

    static let patience: Duration = .seconds(5)

    private(set) var entries: [Entry] = []
    /// Those that were not added, and why. They stand for three seconds at least, also when the next symbol is being typed meanwhile, and
    /// none takes the place of the one before it.
    private(set) var notAdded: [(name: String, why: Refusal)] = [] {
        didSet { if !notAdded.isEmpty { noteSince = clock?.now } }
    }
    private var noteSince: Date?
    /// Nothing waits and nothing is to be said.
    var isQuiet: Bool { entries.isEmpty && notAdded.isEmpty }

    var clock: (any KeelClock)?
    var answer: (@MainActor (Entry) -> ReturnInField.Answer)?
    /// Adds the symbol, or returns why it was not added.
    var settle: (@MainActor (Entry, ReturnInField.Answer) async -> Refusal?)?
    var onChange: (@MainActor () -> Void)?
    /// Runs work that the tests wait for.
    var run: (@MainActor (_ work: @escaping @MainActor () async -> Void) -> Void)?

    private var patience: Task<Void, Never>?
    private var isSettling = false

    /// The next letter takes the note away that has been there for a while.
    func letterTyped() {
        guard let clock, let noteSince, clock.now.timeIntervalSince(noteSince) >= 3 else { return }
        notAdded = []
    }

    func add(_ entry: Entry) {
        letterTyped()
        if !entries.contains(entry) { entries.append(entry) }
        if entries.count == 1 { waitForFirst() }
        onChange?()
        look()
    }

    /// Return on a text that is known to add nothing.
    func refuse(_ typed: String, _ why: Refusal) {
        letterTyped()
        note(typed, why)
        onChange?()
    }

    private func note(_ typed: String, _ why: Refusal) {
        let name = why == .noMatch ? typed : typed.uppercased()
        if !notAdded.contains(where: { $0.name == name && $0.why == why }) { notAdded.append((name, why)) } else { noteSince = clock?.now }
    }

    /// Gives up what waits.
    func end() {
        patience?.cancel()
        patience = nil
        guard !isQuiet else { return }
        entries = []
        notAdded = []
        onChange?()
    }

    /// Something was answered: perhaps what the first one waits for.
    func look() {
        guard let first = entries.first, !isSettling, let state = answer?(first), state != .waiting else { return }
        finish(first, state)
    }

    private func finish(_ entry: Entry, _ state: ReturnInField.Answer) {
        isSettling = true
        patience?.cancel()
        run? { [weak self] in
            let why = await self?.settle?(entry, state)
            guard let self else { return }
            isSettling = false
            // Closed meanwhile.
            guard entries.first == entry else { return }
            entries.removeFirst()
            if let why { note(entry.typed, why) }
            waitForFirst()
            onChange?()
            look()
        }
    }

    private func waitForFirst() {
        patience?.cancel()
        guard let first = entries.first, let clock else { return }
        patience = Task { @MainActor [weak self] in
            try? await clock.sleep(for: Self.patience)
            guard !Task.isCancelled, let self, entries.first == first, !isSettling else { return }
            finish(first, .waiting)
        }
    }
}

extension KeelStore {
    var waitingAdds: WaitingAdds { keyAnswers.waitingAdds }

    func wireWaitingAdds() {
        let adds = waitingAdds
        adds.clock = clock
        adds.onChange = { [weak self] in
            guard let self else { return }
            if waitingAdds.isQuiet {
                market.forgetSearchesInTurn()
                if typedAddQuery.isEmpty { closeT16PopoverIfMatching(WatchlistAddResultsPopoverViewModel.popoverId) }
            }
            notifyT16StateChanged()
        }
        adds.run = { [weak self] work in
            let task = Task { @MainActor in await work() }
            self?.market.track { await task.value }
        }
        adds.answer = { [weak self] entry in entry.chosen != nil ? .ready : self?.searchAnswer(for: entry.typed) ?? .refused }
        adds.settle = { [weak self] entry, answer in await self?.settleAdd(entry, answer) }
    }

    /// Return came before IBKR's answer: the text waits as an entry of its own, and the field is empty again.
    func addWhenAnswered(_ typed: String, to listId: String, chosen: String? = nil) {
        let act = LoggedAct(log, "add-when-answered", ["typed": typed, "listId": listId]); defer { act.end() }
        if chosen == nil { market.searchInTurn(typed) }
        watchlistUIState.addQuery = ""
        addFieldPointedRow = nil
        waitingAdds.add(.init(typed: typed, listId: listId, chosen: chosen))
    }

    private func settleAdd(_ entry: WaitingAdds.Entry, _ answer: ReturnInField.Answer) async -> WaitingAdds.Refusal? {
        switch answer {
        case .waiting:
            return .silent
        case .refused:
            guard case .refused(let error) = market.searchReading(entry.typed) else { return .silent }
            return .refused(refusalSentence(error))
        case .ready:
            break
        }
        let matches = searchWatchlistCandidates(query: entry.typed)
        let list = watchlists.first { $0.id == entry.listId }
        let rows = returnRows(matches, in: list)
        guard case .take(let symbol) = ReturnInField.outcome(typed: entry.typed, rows: rows, pointedAt: entry.chosen, answer: .ready) else {
            return rows.isEmpty ? .noMatch : .inListAlready(list?.localizedDisplayName(using: localizer) ?? "")
        }
        if let contract = matches.first(where: { $0.symbol == symbol })?.contract {
            registerT16Contract(contract)
            market.registerKnownContracts([contract])
        }
        await changesOnTheWay.during {
            await log.attempt("add symbol") { try await watchlistStore.addSymbol(symbol, toListId: entry.listId) }
            await refreshT16UndoAndWatchlists()
        }
        if let contract = knownContract(forSymbol: symbol) {
            await askForQuote(of: contract)
            bumpVersion()
        }
        return nil
    }

    /// Which ones were not added and why, or `Searching IB for IWM, KO…`.
    var waitingAddsText: String? {
        if let first = waitingAdds.notAdded.first {
            let names = localizer.list(waitingAdds.notAdded.map(\.name))
            guard waitingAdds.notAdded.allSatisfy({ $0.why == first.why }) else { return localizer.format("watchlist.notAddedNames", names) }
            switch first.why {
            case .noMatch: return localizer.format("watchlist.noMatchQuery", names)
            case .silent: return localizer.format("watchlist.notAddedSilent", names)
            case .inListAlready(let list): return localizer.slotted("watchlist.notAddedInList", ["sym": names, "list": list])
            case .refused(let sentence): return localizer.slotted("watchlist.notAddedWhy", ["sym": names, "why": sentence])
            }
        }
        guard !waitingAdds.entries.isEmpty else { return nil }
        return localizer.format("watchlist.searchingFor", localizer.list(waitingAdds.entries.map { $0.typed.uppercased() }))
    }
}
