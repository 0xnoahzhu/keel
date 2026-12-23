import Foundation
import KeelDomain
import KeelStorage

/// Why a chosen file brought nothing.
public enum StatementProblem: Error, Sendable, Hashable {
    case refused(ActivityStatementError)
    /// The disk does not give the file.
    case unreadable
    /// The trades could not be written.
    case notSaved
}

/// The line above the list, until the next change or until it is closed.
public enum TradeHistoryNote: Sendable, Hashable {
    /// `other`: the trades went to another account than the one on show.
    case imported(StatementImportSummary, count: Int, other: AccountNumber?)
    case removed(period: ClosedRange<TradeDate>, undo: Int)
    /// The database did not take a change.
    case failed
}

/// The trades out of imported statements, as the tab History shows them (`PLAN.md` A42): always those of the account on show (A49).
/// The tab alone can look at the statements of another one (H03).
///
/// A simulated broker brings invented trades along. They are shown until the person imports a statement of the same account, and lie
/// in a file of their own, so that the person's database never holds them.
@MainActor
public final class TradeHistory {
    public struct Content: Sendable {
        public internal(set) var account: AccountNumber?
        public internal(set) var isSample = false
        /// Newest first.
        public internal(set) var trades: [RecordedTrade] = []
        public internal(set) var statements: [ImportedStatement] = []
        public internal(set) var missingDays: [ClosedRange<TradeDate>] = []
        /// IBKR's own rates of return, as far as the statements have them (`A61`).
        public internal(set) var returns: [CardReturn] = []
        public internal(set) var isUnreadable = false
        /// Where the trades of a trade date stand in `trades`.
        fileprivate(set) var placesByTradeDate: [TradeDate: [Int]] = [:]
        fileprivate(set) var placeById: [RecordedTrade.ID: Int] = [:]
    }

    /// The trades of the account on show, for everything that counts with them.
    public private(set) var content = Content()
    /// The statements of an account that IB Gateway does not name, while somebody looks at them.
    private var looked: Content?
    public var lookedAt: AccountNumber? { looked?.account }
    /// What was asked for last: another reading that begins meanwhile, after an import or a connection, does not forget it.
    private var wantsToLookAt: AccountNumber?
    /// What the tab shows.
    public var shown: Content { looked ?? content }
    /// The accounts whose statements the person has imported.
    public private(set) var accounts: [AccountNumber] = []
    /// Changes with the content.
    public private(set) var revision = 0
    public private(set) var note: TradeHistoryNote?
    public private(set) var problem: StatementProblem?
    /// A statement is being read. The window says so and goes on working.
    public private(set) var isReading = false
    /// What the search field holds.
    public private(set) var query = ""

    /// How a file is read, away from the main actor. The tests put their own in its place.
    var readFile: @Sendable (URL) -> Data?

    private let log: KeelLog
    private weak var store: KeelStore?
    let database: TradeHistoryStore
    private let sampleDatabase: TradeHistoryStore?
    private let sample: (any BrokerSampleHistory)?
    private var sampleFilling: Task<Void, any Error>?
    /// The person has imported into these in this run: without any statement left, the list stays empty.
    private var importedInto: Set<AccountNumber> = []
    private var loadNumber = 0
    private var shownWalk: (key: HistoryViewModelKey, rows: [WorkspaceSelection], tiles: [KeelStore.GalleryTileWalkEntry])?
    private var shownModel: (key: HistoryViewModelKey, model: HistoryViewModel)?

    init(diskStore: DiskStore, clock: any KeelClock, broker: any KeelBroker) {
        let log = diskStore.log
        self.log = log
        // Not the name of the file: IBKR puts the account into it.
        readFile = { file in log.attempt("read a statement") { try Data(contentsOf: file) } }
        database = TradeHistoryStore(diskStore: diskStore, clock: diskStore.clock)
        sample = broker as? any BrokerSampleHistory
        let sampleFile = diskStore.sampleDayDirectory.appendingPathComponent("history.sqlite", isDirectory: false)
        sampleDatabase = sample == nil ? nil : TradeHistoryStore(fileURL: sampleFile, clock: clock, log: log)
    }

    func connect(to store: KeelStore) {
        self.store = store
    }

    // MARK: - The Trades

    /// The trades of the former account go at once. An import that is being read goes on: its file names its own account.
    func leaveAccount() {
        loadNumber += 1
        content = Content()
        (looked, wantsToLookAt) = (nil, nil)
        (note, problem, query) = (nil, nil, "")
        revision += 1
    }

    /// Reads the shown account again, and the one that is looked at.
    func load() async { await load(lookingAt: wantsToLookAt) }

    /// The tab shows the statements of `account`, and nothing else changes. `nil`: those of the account on show again.
    func look(at account: AccountNumber?) async {
        (note, query, wantsToLookAt) = (nil, "", account)
        await load(lookingAt: account)
    }

    private func load(lookingAt other: AccountNumber?) async {
        loadNumber += 1
        let number = loadNumber
        let (next, accounts) = await read(nil)
        let looked: Content? = if let other, other != next.account { await read(other).0 } else { nil }
        guard number == loadNumber else { return }
        content = next
        self.looked = looked
        if let accounts { self.accounts = accounts }
        revision += 1
        store?.historyChanged()
    }

    /// `other`: an account that is only looked at.
    private func read(_ other: AccountNumber?) async -> (Content, accounts: [AccountNumber]?) {
        var next = Content()
        var accounts: [AccountNumber]?
        do {
            let own = try await database.accounts()
            accounts = own
            // Before the first connection there is no account: then the last imported one.
            next.account = other ?? store?.shownAccount ?? own.first
            var source = database
            if let sampleDatabase, let account = next.account, !own.contains(account), !importedInto.contains(account) {
                try await fillSample(sampleDatabase)
                if try await sampleDatabase.accounts().contains(account) {
                    next.isSample = true
                    source = sampleDatabase
                }
            }
            if let account = next.account {
                next.trades = try await source.trades(account: account)
                next.statements = try await source.statements(account: account)
                next.missingDays = try await source.missingDays(account: account)
                next.returns = try await source.returns(account: account)
            }
            log.write(.data, "history", [
                "trades": next.trades.count, "statements": next.statements.count, "missingDays": next.missingDays.count,
                "account": next.account, "isSample": next.isSample
            ])
        } catch {
            log.failed("read the history", error)
            next = Content()
            next.account = other
            next.isUnreadable = true
        }
        if accounts != nil, let keys = try? await database.recordedStatementKeys() { await store?.diskStore.noteStatements(keys) }
        for (place, trade) in next.trades.enumerated() {
            next.placesByTradeDate[trade.tradeDate, default: []].append(place)
            next.placeById[trade.id] = place
        }
        await store?.tellAboutKeptFiles(also: database.takeKeptFileNotices())
        return (next, accounts)
    }

    /// Once in a run. Whoever asks while it is being filled waits for the same.
    private func fillSample(_ target: TradeHistoryStore) async throws {
        guard let sample else { return }
        let filling = sampleFilling ?? Task {
            for account in try await target.accounts() { try await target.removeEverything(account: account) }
            for statement in await sample.sampleStatements() {
                _ = try await target.importStatement(ActivityStatement(
                    account: statement.account, period: statement.period, generatedAt: statement.generatedAt, trades: statement.trades
                ))
            }
        }
        sampleFilling = filling
        do {
            try await filling.value
        } catch {
            sampleFilling = nil
            throw error
        }
    }

    /// Before Reset Keel deletes the file, and after it.
    func forgetEverything() async {
        await database.close()
        await sampleDatabase?.close()
        loadNumber += 1
        sampleFilling = nil
        importedInto = []
        accounts = []
        content = Content()
        (looked, wantsToLookAt) = (nil, nil)
        (note, problem, query) = (nil, nil, "")
        revision += 1
    }

    func close() async {
        await database.close()
        await sampleDatabase?.close()
    }

    public func trade(_ id: RecordedTrade.ID) -> RecordedTrade? {
        looked?.placeById[id].flatMap { looked?.trades[$0] } ?? content.placeById[id].map { content.trades[$0] }
    }

    /// Newest first.
    public func trades(on tradeDate: TradeDate) -> [RecordedTrade] {
        (content.placesByTradeDate[tradeDate] ?? []).map { content.trades[$0] }
    }

    func tradeCount(on tradeDate: TradeDate) -> Int { content.placesByTradeDate[tradeDate]?.count ?? 0 }

    // MARK: - What the Tab Shows

    /// The list for the search and the language on show. Worked out once for each change, not with every price.
    public func viewModel(localizer: Localizer) -> HistoryViewModel {
        let key = HistoryViewModelKey(revision: revision, query: query, language: localizer.language)
        if let shownModel, shownModel.key == key { return shownModel.model }
        let model = HistoryViewModel(content: shown, key: key, localizer: localizer)
        shownModel = (key, model)
        return model
    }

    /// The rows of the list in their order, for the preview and its arrow keys.
    func rowSelections(localizer: Localizer) -> [WorkspaceSelection] {
        walk(localizer: localizer).rows
    }

    /// The tiles: each stands for its newest trade and holds all of its day.
    func tileEntries(localizer: Localizer) -> [KeelStore.GalleryTileWalkEntry] {
        walk(localizer: localizer).tiles
    }

    private func walk(localizer: Localizer) -> (rows: [WorkspaceSelection], tiles: [KeelStore.GalleryTileWalkEntry]) {
        let model = viewModel(localizer: localizer)
        if let shownWalk, shownWalk.key == model.key { return (shownWalk.rows, shownWalk.tiles) }
        let rows = model.trades.map { WorkspaceSelection.trade($0.id) }
        let tiles = model.days.compactMap { day -> KeelStore.GalleryTileWalkEntry? in
            guard let newest = day.trades.first else { return nil }
            var symbols: [String] = []
            for place in day.trades where !symbols.contains(model.trades[place].contract.symbol) {
                symbols.append(model.trades[place].contract.symbol)
            }
            return KeelStore.GalleryTileWalkEntry(
                selection: rows[newest], symbols: symbols, memberSelections: Set(day.trades.map { rows[$0] })
            )
        }
        shownWalk = (model.key, rows, tiles)
        return (rows, tiles)
    }

    public func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        store?.historyChanged()
    }

    public func closeNote() {
        guard note != nil else { return }
        note = nil
        store?.historyChanged()
    }

    // MARK: - Import

    /// The window opens without the message of the last time.
    public func beginImport() {
        guard !isReading, problem != nil else { return }
        problem = nil
        store?.historyChanged()
    }

    /// Reads a file that the person chose or dropped. `true` when its trades are in the history.
    @discardableResult
    public func importFile(_ file: URL) async -> Bool {
        await takeIn { [readFile] in
            // The file can be large, or lie on a disk that is slow.
            await Task.detached(priority: .userInitiated) { () -> Result<ActivityStatement, StatementProblem> in
                guard let data = readFile(file) else { return .failure(.unreadable) }
                return Self.read(data)
            }.value
        }
    }

    @discardableResult
    public func importStatement(_ data: Data) async -> Bool {
        await takeIn { await Task.detached(priority: .userInitiated) { Self.read(data) }.value }
    }

    /// A statement that has been read already.
    @discardableResult
    public func importStatement(_ statement: ActivityStatement) async -> Bool {
        await takeIn { .success(statement) }
    }

    private nonisolated static func read(_ data: Data) -> Result<ActivityStatement, StatementProblem> {
        do {
            return .success(try ActivityStatementReader.read(data))
        } catch {
            return .failure(.refused(error))
        }
    }

    private func takeIn(_ read: @escaping @Sendable () async -> Result<ActivityStatement, StatementProblem>) async -> Bool {
        guard !isReading, let store else { return false }
        isReading = true
        problem = nil
        store.historyChanged()
        let outcome = await Self.keep(read, in: database, of: store.diskStore)
        isReading = false
        switch outcome {
        case .failure(let found):
            log.write(.data, "not-imported", ["why": found.nameInLog])
            log.write(.do, "import-statement", ["result": "refused", "why": found.nameInLog])
            problem = found
            store.historyChanged()
            return false
        case .success(let (statement, summary)):
            let leftOut = Dictionary(grouping: summary.leftOut + statement.leftOut, by: \.kindInLog).mapValues(\.count)
            log.write(.data, "imported", [
                "account": statement.account, "from": statement.period.lowerBound, "to": statement.period.upperBound,
                "trades": statement.trades.count, "new": summary.new, "alreadyThere": summary.alreadyThere, "changed": summary.changed,
                "takenOut": summary.takenOut, "leftOut": leftOut
            ])
            log.write(.do, "import-statement", ["result": "done"])
            importedInto.insert(statement.account)
            query = ""
            await load()
            note = .imported(
                summary,
                count: statement.trades.count,
                other: shown.account == statement.account ? nil : statement.account
            )
            store.historyChanged()
            return true
        }
    }

    /// Quitting waits until the trades are written.
    private nonisolated static func keep(
        _ read: @Sendable () async -> Result<ActivityStatement, StatementProblem>, in database: TradeHistoryStore, of disk: DiskStore
    ) async -> Result<(ActivityStatement, StatementImportSummary), StatementProblem> {
        await disk.withTrackedWrite {
            switch await read() {
            case .failure(let problem): return .failure(problem)
            case .success(let statement):
                do {
                    return .success((statement, try await database.importStatement(statement)))
                } catch {
                    disk.log.failed("keep a statement", error)
                    return .failure(.notSaved)
                }
            }
        }
    }

    // MARK: - Remove, with Undo

    public func remove(_ statement: ImportedStatement) async {
        let act = LoggedAct(log, "remove-statement", ["from": statement.period.lowerBound, "to": statement.period.upperBound]); defer { act.end() }
        guard let store else { return }
        let source = shown.isSample ? sampleDatabase ?? database : database
        guard let removed = (await act.attempt("remove a statement") {
            try await source.removeStatement(id: statement.id, account: statement.account)
        }) else {
            note = .failed
            return await load()
        }
        let isOwn = !shown.isSample, keys = removed.keys
        if isOwn { await store.diskStore.noteRemovedStatements(keys) }
        let entry = await store.undoStack.record(
            label: "Remove Statement",
            undo: { [weak self] in
                try await source.restore(removed)
                await self?.reloadAfterUndo()
            },
            redo: { [weak self] in
                let again = try await source.statements(account: statement.account)
                    .first { $0.period == statement.period && $0.generatedAt == statement.generatedAt }
                if let again { try await source.removeStatement(id: again.id, account: again.account) }
                if isOwn { await self?.store?.diskStore.noteRemovedStatements(keys) }
                await self?.reloadAfterUndo()
            }
        )
        note = .removed(period: statement.period, undo: entry.id)
        await load()
        await store.refreshUndoSnapshot()
    }

    private func reloadAfterUndo() async {
        note = nil
        await load()
    }
}

private extension StatementProblem {
    /// What the file says of itself, a title or an account, stays out.
    var nameInLog: String {
        switch self {
        case .refused(let error):
            switch error {
            case .otherStatement: "another statement"
            case .severalAccounts(let accounts): "\(accounts.count) accounts"
            case .unknownTable(let name): "unknown words in the table \(name)"
            default: String(describing: error)
            }
        case .unreadable: "the disk does not give the file"
        case .notSaved: "the trades could not be written"
        }
    }
}

private extension LeftOutLine {
    var kindInLog: String {
        switch reason {
        case .otherKind(let kind): kind
        case .otherCurrency(let currency): "in \(currency)"
        case .unreadable: "unreadable"
        }
    }
}
