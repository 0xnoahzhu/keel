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

/// What the last import or removal came to, until the next change.
public enum TradeHistoryNote: Sendable, Hashable {
    case imported(StatementImportSummary, count: Int)
    case removed(period: ClosedRange<TradeDate>, undo: Int)
    /// The database did not take a change.
    case failed
}

/// The trades out of imported statements, as the page History shows them (`PLAN.md` A42, `A59`): always those of the account of the
/// login (A49). The page alone can show the statements of another one (A62).
///
/// A simulated broker brings invented trades along. They are shown until the person imports a statement of the same account, and lie
/// in a file of their own, so that the person's database never holds them.
@MainActor
public final class TradeHistory {
    public struct Content: Sendable {
        public internal(set) var account: AccountNumber?
        public internal(set) var isSample = false
        /// Statement trades and uncovered kept fills joined together, newest first.
        public internal(set) var trades: [RecordedTrade] = []
        /// Trades from imported statements only, newest first (`A247`).
        public internal(set) var statementTrades: [RecordedTrade] = []
        /// Uncovered kept fills from `history.sqlite`, newest first (`A247`).
        public internal(set) var keptFills: [KeptFill] = []
        /// Trade IDs in `trades` that come from kept fills rather than imported statements (`A247`).
        public internal(set) var keptFillIds: Set<RecordedTrade.ID> = []
        /// Trade-date ranges completely covered by statements of `account` (`A247`).
        public internal(set) var coveredDays: [ClosedRange<TradeDate>] = []
        /// Dividends, withholding tax and payments in lieu (`A238`), newest first.
        public internal(set) var dividends: [RecordedDividend] = []
        /// Days covered by statements imported before A238, whose dividends are not yet known.
        public internal(set) var missingDividendDays: [ClosedRange<TradeDate>] = []
        public internal(set) var statements: [ImportedStatement] = []
        public internal(set) var missingDays: [ClosedRange<TradeDate>] = []
        /// IBKR's own rates of return, as far as the statements have them (`A61`).
        public internal(set) var returns: [CardReturn] = []
        public internal(set) var isUnreadable = false
        fileprivate(set) var tradesByDate: [TradeDate: [RecordedTrade]] = [:]
        fileprivate(set) var tradeById: [RecordedTrade.ID: RecordedTrade] = [:]
        fileprivate(set) var tradeIdByFillId: [String: RecordedTrade.ID] = [:]
        fileprivate(set) var statementDays: Set<TradeDate> = []

        /// Statement trades, falling back to `trades` when `Content` is populated directly without `statementTrades`.
        var effectiveStatementTrades: [RecordedTrade] {
            !statementTrades.isEmpty || !keptFills.isEmpty ? statementTrades : trades
        }
    }

    /// The trades of the account on show, for everything that counts with them.
    public private(set) var content = Content()
    /// The statements of the other account that the page can show: the chosen one, or the only one with trades.
    private var looked: Content?
    /// What was chosen in the menu of accounts: another reading that begins meanwhile, after an import or a connection, does not forget it.
    private var chosenAccount: AccountNumber?
    /// What the page shows. Without a choice the account of the login comes first, as soon as it has a trade.
    public var shown: Content {
        guard let looked, looked.account == chosenAccount || !hasOwnTrades else { return content }
        return looked
    }
    /// The accounts with trades, the one of the login first. The page offers them when there is more than one.
    public var choices: [AccountNumber] {
        let own = content.account
        return (hasOwnTrades ? [own].compactMap(\.self) : []) + accounts.filter { $0 != own }
    }
    private var hasOwnTrades: Bool { Self.hasTrades(content, fills: store?.historyFills) }

    private static func hasTrades(_ content: Content, fills: [OrderExecution]?) -> Bool {
        !content.trades.isEmpty || !content.statements.isEmpty || fills?.contains { $0.accountId == content.account } == true
    }
    /// The accounts whose statements the person has imported, and those with fills that Keel has kept (`A247`).
    public private(set) var accounts: [AccountNumber] = []
    /// Changes with the content.
    public private(set) var revision = 0
    public private(set) var note: TradeHistoryNote?
    public private(set) var problem: StatementProblem?
    /// A statement is being read. The window says so and goes on working.
    public private(set) var isReading = false
    /// What the search field holds.
    public private(set) var query = ""
    /// The period, the marked days, the stock and the order of both lists.
    public private(set) var page = HistoryPageState()

    /// How a file is read, away from the main actor. The tests put their own in its place.
    var readFile: @Sendable (URL) -> Data?

    private let log: KeelLog
    private let clock: any KeelClock
    private(set) weak var store: KeelStore?
    let database: TradeHistoryStore
    private let sampleDatabase: TradeHistoryStore?
    private let sample: (any BrokerSampleHistory)?
    private var sampleFilling: Task<Void, any Error>?
    /// The person has imported into these in this run: without any statement left, the list stays empty.
    private var importedInto: Set<AccountNumber> = []
    private var loadNumber = 0
    /// Serialized background writes of kept fills so none are lost on quit and ordering is preserved (`A247`).
    private var fillWriteTask: Task<Void, Never>?
    private var fillGeneration: UInt64 = 0
    /// Only fills from a real connection (never simulated broker or sample day) enter the person's database (`A247` P2).
    private var keepsFills: Bool { sample == nil && store?.isDemo != true }
    /// The marked days as the log knows them: while the pointer drags, nothing is written.
    private var loggedMark: ClosedRange<TradeDate>?
    private var shownTrades: HistoryTrades?
    private var shownRows: (key: HistoryViewModelKey, rows: [WorkspaceSelection])?
    private var shownModel: (key: HistoryViewModelKey, model: HistoryViewModel)?

    init(diskStore: DiskStore, clock: any KeelClock, broker: any KeelBroker) {
        let log = diskStore.log
        self.log = log
        self.clock = clock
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
        (looked, chosenAccount) = (nil, nil)
        (note, problem) = (nil, nil)
        showEverything()
        revision += 1
    }

    /// The page shows the trades of `account`, and nothing else changes.
    public func look(at account: AccountNumber) async {
        guard account != shown.account else { return }
        log.write(.do, "show-history", ["what": "account", "to": account, "result": "done"])
        (note, chosenAccount) = (nil, account == content.account ? nil : account)
        showEverything()
        await load()
    }

    /// Reads the account of the login again, and the other one that the page can show.
    func load() async {
        loadNumber += 1
        let number = loadNumber
        let startedFillGen = fillGeneration
        await finishPendingWrites()
        guard number == loadNumber else { return }
        let (next, accounts) = await read(nil)
        let others = (accounts ?? self.accounts).filter { $0 != next.account }
        let other = others.first { $0 == chosenAccount } ?? (Self.hasTrades(next, fills: store?.historyFills) ? nil : others.first)
        let looked: Content? = if let other { await read(other).0 } else { nil }
        guard number == loadNumber else { return }
        content = next
        self.looked = looked
        if let accounts { self.accounts = accounts }
        revision += 1
        store?.historyChanged()
        if fillGeneration != startedFillGen {
            await load()
        }
    }

    /// Writes fills from a real connection into `history.sqlite` off the main thread (`A247` P1, P2, P7).
    func recordFills(_ executions: [OrderExecution]) {
        guard keepsFills, !executions.isEmpty, let store else { return }
        let marketSchedule = store.marketSchedule.hasEarlySession ? store.marketSchedule : .usEquities
        let items = executions.compactMap { KeptFill(execution: $0, marketSchedule: marketSchedule) }
        guard !items.isEmpty else { return }
        fillGeneration &+= 1
        let previous = fillWriteTask
        let database = self.database
        let log = self.log
        let task = store.diskStore.trackWrite { [weak self] in
            await previous?.value
            let outcome: (new: Int, changed: Int)?
            do {
                outcome = try await database.keepFills(items)
            } catch {
                log.failed("keep fills", error)
                outcome = nil
            }
            guard let outcome, outcome.new > 0 || outcome.changed > 0 else { return }
            log.write(.data, "kept-fills", ["new": outcome.new, "changed": outcome.changed])
            await self?.applyKeptFillsInMemory(items)
        }
        fillWriteTask = task
    }

    /// Waits until all queued kept-fill writes have finished on `TradeHistoryStore`.
    public func finishPendingWrites() async {
        while let pending = fillWriteTask {
            await pending.value
            if fillWriteTask == pending { break }
        }
    }

    private func applyKeptFillsInMemory(_ incoming: [KeptFill]) {
        guard !incoming.isEmpty else { return }
        var changedAccounts = false
        for fill in incoming where !accounts.contains(fill.account) {
            accounts.insert(fill.account, at: 0)
            changedAccounts = true
        }
        var didChangeContent = false
        if applyKeptFills(incoming, to: &content, fallbackAccount: store?.shownAccount) { didChangeContent = true }
        if var other = looked, applyKeptFills(incoming, to: &other, fallbackAccount: nil) {
            looked = other
            didChangeContent = true
        }
        guard didChangeContent || changedAccounts else { return }
        revision += 1
        store?.historyChanged()
    }

    private func applyKeptFills(_ incoming: [KeptFill], to target: inout Content, fallbackAccount: AccountNumber?) -> Bool {
        guard !target.isSample, let account = target.account ?? fallbackAccount else { return false }
        let own = incoming.filter { fill in
            fill.account == account && !target.coveredDays.contains { $0.contains(fill.tradeDate) }
        }
        guard !own.isEmpty else { return false }
        var updated: [KeptFill] = []
        for fill in own {
            if let index = target.keptFills.firstIndex(where: { $0.fillId == fill.fillId }) {
                let merged = target.keptFills[index].joined(with: fill)
                guard merged != target.keptFills[index] else { continue }
                target.keptFills[index] = merged
                updated.append(merged)
            } else {
                target.keptFills.insert(fill, at: 0)
                updated.append(fill)
            }
        }
        guard !updated.isEmpty else { return false }
        if target.account == nil { target.account = account }
        target.keptFills.sort { ($0.time, $0.fillId) > ($1.time, $1.fillId) }
        let overlapsStatement = updated.contains { target.statementDays.contains($0.tradeDate) }
        if overlapsStatement {
            Self.rebuildJoined(&target)
        } else {
            for fill in updated {
                if let oldId = target.tradeIdByFillId.removeValue(forKey: fill.fillId) {
                    target.keptFillIds.remove(oldId)
                    target.tradeById.removeValue(forKey: oldId)
                    if let oldIdx = target.trades.firstIndex(where: { $0.id == oldId }) {
                        let oldDay = target.trades[oldIdx].tradeDate
                        target.trades.remove(at: oldIdx)
                        target.tradesByDate[oldDay]?.removeAll { $0.id == oldId }
                    }
                }
                var trade = fill.recordedTrade
                while target.tradeById[trade.id] != nil { trade = trade.numbered(trade.number + 1) }
                target.tradeById[trade.id] = trade
                target.keptFillIds.insert(trade.id)
                target.tradeIdByFillId[fill.fillId] = trade.id
                if let first = target.trades.first, trade.time >= first.time {
                    target.trades.insert(trade, at: 0)
                } else {
                    let place = target.trades.firstIndex { $0.time < trade.time } ?? target.trades.endIndex
                    target.trades.insert(trade, at: place)
                }
                var dayTrades = target.tradesByDate[trade.tradeDate] ?? []
                let dayPlace = dayTrades.firstIndex { $0.time < trade.time } ?? dayTrades.endIndex
                dayTrades.insert(trade, at: dayPlace)
                target.tradesByDate[trade.tradeDate] = dayTrades
            }
        }
        return true
    }

    private static func rebuildJoined(_ target: inout Content) {
        let joined = TradeSums.joined(statements: target.statementTrades, keptFills: target.keptFills)
        let sorted = joined.trades.enumerated().sorted {
            ($1.element.time, $0.offset) < ($0.element.time, $1.offset)
        }.map(\.element)
        target.trades = sorted
        target.keptFillIds = Set(joined.keptFills.keys)
        target.tradeIdByFillId = Dictionary(uniqueKeysWithValues: joined.keptFills.map { ($0.value, $0.key) })
        target.tradesByDate = [:]
        target.tradeById = Dictionary(minimumCapacity: sorted.count)
        for trade in sorted {
            target.tradesByDate[trade.tradeDate, default: []].append(trade)
            target.tradeById[trade.id] = trade
        }
    }

    /// `other`: not the account of the login.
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
                next.statementTrades = try await source.trades(account: account)
                next.statementDays = Set(next.statementTrades.map(\.tradeDate))
                next.keptFills = next.isSample ? [] : try await source.uncoveredKeptFills(account: account)
                next.coveredDays = try await source.coveredDays(account: account)
                next.dividends = try await source.dividends(account: account)
                next.missingDividendDays = try await source.missingDividendDays(account: account)
                next.statements = try await source.statements(account: account)
                next.missingDays = try await source.missingDays(account: account)
                next.returns = try await source.returns(account: account)
                Self.rebuildJoined(&next)
            }
            log.write(.data, "history", [
                "trades": next.trades.count, "keptFills": next.keptFillIds.count, "dividends": next.dividends.count,
                "statements": next.statements.count, "missingDays": next.missingDays.count, "account": next.account, "isSample": next.isSample
            ])
        } catch {
            log.failed("read the history", error)
            next = Content()
            next.account = other
            next.isUnreadable = true
        }
        if accounts != nil, let keys = try? await database.recordedStatementKeys() { await store?.diskStore.noteStatements(keys) }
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
                    account: statement.account, period: statement.period, generatedAt: statement.generatedAt,
                    trades: statement.trades, dividends: statement.dividends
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
        await finishPendingWrites()
        await database.close()
        await sampleDatabase?.close()
        loadNumber += 1
        sampleFilling = nil
        importedInto = []
        accounts = []
        content = Content()
        (looked, chosenAccount) = (nil, nil)
        (note, problem) = (nil, nil)
        showEverything()
        revision += 1
    }

    func close() async {
        await finishPendingWrites()
        await database.close()
        await sampleDatabase?.close()
    }

    public func trade(_ id: RecordedTrade.ID) -> RecordedTrade? {
        let shown = shown
        return shown.tradeById[id] ?? content.tradeById[id] ?? shownTrades?.sums.trades.first { $0.id == id }
    }

    public func isKeptFill(_ id: RecordedTrade.ID) -> Bool {
        shown.keptFillIds.contains(id) || content.keptFillIds.contains(id) || shownTrades?.keptFillIds.contains(id) == true
    }

    /// Newest first.
    public func trades(on tradeDate: TradeDate) -> [RecordedTrade] {
        content.tradesByDate[tradeDate] ?? []
    }

    func statementTrades(on tradeDate: TradeDate) -> [RecordedTrade] {
        content.effectiveStatementTrades.filter { $0.tradeDate == tradeDate }
    }

    func keptFills(on tradeDate: TradeDate) -> [KeptFill] {
        content.keptFills.filter { $0.tradeDate == tradeDate }
    }

    func tradeCount(on tradeDate: TradeDate) -> Int { content.tradesByDate[tradeDate]?.count ?? 0 }

    // MARK: - What the Page Shows

    /// The page for what is chosen and the language on show. Worked out once for each change, not with every price.
    public func viewModel(localizer: Localizer) -> HistoryViewModel {
        let now = clock.now
        let schedule = store?.marketSchedule.hasEarlySession == true ? (store?.marketSchedule ?? .usEquities) : .usEquities
        let key = HistoryViewModelKey(
            trades: HistoryTradesKey(revision: revision, fills: todaysFills, schedule: schedule), query: query, state: page,
            tradeDate: schedule.tradeDate(at: now),
            today: schedule.namedDay(at: now),
            localToday: localizer.clock.wallTime(of: now).date,
            calendarDay: store?.newYorkDay ?? TradeDate(easternCalendarDateOf: now),
            holdings: holdings, cost: dilutedCost,
            localizer: localizer
        )
        if let shownModel, shownModel.key == key { return shownModel.model }
        let trades = shownTrades.flatMap { $0.key == key.trades ? $0 : nil } ?? HistoryTrades(content: shown, key: key.trades)
        shownTrades = trades
        let model = HistoryViewModel(content: shown, trades: trades, key: key, localizer: localizer)
        shownModel = (key, model)
        return model
    }

    /// Those of the account whose statements are shown. A replay does not change the page.
    private var todaysFills: [OrderExecution] {
        guard let account = shown.account, account == store?.shownAccount else { return [] }
        return store?.historyFills.filter { $0.accountId == account } ?? []
    }

    /// What the page shows is not of the account on show.
    var isOfAnotherAccount: Bool { shown.account != nil && shown.account != store?.shownAccount }

    /// The shares, not the options.
    private var holdings: HistoryHoldings {
        if isOfAnotherAccount, store?.connectionState.isConnected == true { return .otherAccount }
        guard let store, let account = shown.account, account == store.shownAccount, !store.isAccountUnknownWithoutConnection,
              !store.isAwaitingFirstConnection else { return .notConnected }
        guard store.arePositionsKnown || !store.connectionState.isConnected else { return .awaited }
        let shares = store.livePositions.filter { $0.contract.kind != .option && $0.quantity != 0 }
        return .known(Dictionary(shares.map { ($0.contract.symbol, $0.quantity) }, uniquingKeysWith: +))
    }

    private var dilutedCost: DilutedCost? {
        guard let store, let stock = page.stock, case .known = holdings else { return nil }
        return store.livePositions.first { $0.contract.symbol == stock && $0.contract.kind != .option && $0.quantity != 0 }
            .flatMap { store.dilutedCostDesk.cost(of: $0, isOfNow: true) }
    }

    /// The rows of the trades in their order, for the preview and its arrow keys.
    func rowSelections(localizer: Localizer) -> [WorkspaceSelection] {
        let model = viewModel(localizer: localizer)
        if let shownRows, shownRows.key == model.key { return shownRows.rows }
        let rows = (0..<model.rowCount).map(model.selection)
        shownRows = (model.key, rows)
        return rows
    }

    /// Another account, or new trades: what was picked among the old ones would hide them. The order of the lists stays.
    private func showEverything() {
        query = ""
        (page.period, page.marked, page.stock, page.fields) = (.allTime, nil, nil, nil)
        loggedMark = nil
    }

    /// Typed over the stock that the field Symbol names, or its x: all of them again, or those that begin like `text`.
    public func setQueryInsteadOfStock(_ text: String) {
        if text == query { choose(stock: nil) } else { setQuery(text) }
    }

    public func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        page.stock = nil
        store?.historyChanged()
    }

    /// A page that is the same afterwards tells nobody.
    private func change(_ what: String, _ to: String?, isLogged: Bool = true, _ body: (inout HistoryPageState) -> Void) {
        var next = page
        body(&next)
        guard next != page else { return }
        page = next
        if isLogged { log.write(.do, "show-history", ["what": what, "to": to, "result": "done"]) }
        store?.historyChanged()
    }

    public func choose(_ period: TradePeriod) {
        loggedMark = nil
        change("period", String(describing: period)) { ($0.period, $0.marked, $0.fields) = (period, nil, nil) }
    }

    /// The date fields. A digit on the way to a month can say a day before the first one: the other field keeps what it says.
    public func chooseFirstDay(_ day: TradeDate) { type { $0.first = day } }

    public func chooseLastDay(_ day: TradeDate) { type { $0.last = day } }

    private func type(_ body: (inout HistoryPageState.Fields) -> Void) {
        guard case .dates(let days) = page.period else { return }
        var fields = page.fields ?? .init(first: days.lowerBound, last: days.upperBound)
        body(&fields)
        let next = TradePeriod.dates(min(fields.first, fields.last)...max(fields.first, fields.last))
        loggedMark = nil
        change("period", String(describing: next)) { ($0.period, $0.marked, $0.fields) = (next, nil, fields) }
    }

    /// The days marked in the curve. `isMoving`: the pointer is still down, and only where it lets go stands in the log.
    public func mark(_ days: ClosedRange<TradeDate>?, isMoving: Bool = false) {
        change("days", days.map(String.init(describing:)), isLogged: false) { $0.marked = days }
        guard !isMoving, days != loggedMark else { return }
        loggedMark = days
        log.write(.do, "show-history", ["what": "days", "to": days.map(String.init(describing:)), "result": "done"])
    }

    /// `nil`: all of them.
    public func choose(stock: String?) {
        change("stock", stock) { $0.stock = stock }
    }

    public func sort(stocksBy column: HistoryPageState.StockColumn) {
        change("order of the stocks", column.rawValue) { $0.stockOrder.choose(column, startsAscending: column == .symbol) }
    }

    public func sort(tradesBy column: HistoryPageState.TradeColumn) {
        change("order of the trades", column.rawValue) { $0.tradeOrder.choose(column, startsAscending: column == .symbol) }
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
            let leftOut = Dictionary(grouping: statement.leftOut, by: \.kindInLog).mapValues(\.count)
            log.write(.data, "imported", [
                "account": statement.account, "from": statement.period.lowerBound, "to": statement.period.upperBound,
                "trades": statement.trades.count, "dividends": statement.dividends.count, "new": summary.new,
                "alreadyThere": summary.alreadyThere, "changed": summary.changed, "takenOut": summary.takenOut, "leftOut": leftOut
            ])
            log.write(.do, "import-statement", ["result": "done"])
            importedInto.insert(statement.account)
            showEverything()
            // Whoever imports a statement wants to see its trades, whoever is signed in.
            chosenAccount = statement.account == store.shownAccount ? nil : statement.account
            await load()
            note = .imported(summary, count: statement.trades.count)
            store.tellOfStatement(self)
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
        store.changesOnTheWay.begin(); defer { store.changesOnTheWay.end() }
        guard let removed = (await act.attempt("remove a statement") {
            try await source.removeStatement(id: statement.id, account: statement.account)
        }) else {
            note = .failed
            store.tellOfStatement(self)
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
