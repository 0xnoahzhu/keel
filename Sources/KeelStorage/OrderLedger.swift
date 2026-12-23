import Foundation
import KeelDomain
import Synchronization

/// Range selector on `Portfolio › Filled` (`Today / 2 days / 7 days` plus unlimited replay access, `FEATURE-SPEC.md` §2, `portfolio.js` `RANGE`).
public enum FillHistoryRange: String, Sendable, Hashable, Codable, CaseIterable {
    case today = "today"
    case twoDays = "2d"
    case sevenDays = "7d"
    case all = "all"

    public var label: String {
        switch self {
        case .today: return "Today"
        case .twoDays: return "2 days"
        case .sevenDays: return "7 days"
        case .all: return "All"
        }
    }

    public var maxCalendarDaysBack: Int? {
        switch self {
        case .today: return 1
        case .twoDays: return 2
        case .sevenDays: return 7
        case .all: return nil
        }
    }
}

/// Enriched fill row paired with its Eastern wall-clock timestamp, rolled `TradeDate`, and prior-evening explanation (`HOURS-SPEC.md` §1, `portfolio.js` line 378).
public struct LedgerFillRow: Sendable, Hashable, Codable, Identifiable {
    public let execution: OrderExecution
    public let tradeDate: TradeDate
    public let easternCalendarDate: TradeDate
    public let easternTimeLabel: String
    public let session: SessionKind

    public init(execution: OrderExecution, tradeDate: TradeDate, session: SessionKind) {
        let wall = EasternWallTime(date: execution.timestamp)
        self.execution = execution
        self.tradeDate = tradeDate
        self.easternCalendarDate = wall.calendarDate
        self.easternTimeLabel = wall.timeLabel
        self.session = session
    }

    public var id: String { execution.id }

    /// True when the execution happened on the prior calendar evening (e.g. Wednesday 8:14 PM ET belonging to Thursday's trade date).
    public var isPriorEveningFill: Bool {
        easternCalendarDate != tradeDate
    }

    /// Time cell text matching `portfolio.js` (`"Wed 8:14 PM"` when from the prior evening, else `"12:48 PM"`).
    public var displayTimeLabel: String {
        if isPriorEveningFill {
            return "\(easternCalendarDate.weekday.shortName) \(easternTimeLabel)"
        }
        return easternTimeLabel
    }

    /// Verbatim tooltip explaining the 8:00 PM (or Sunday 6:00 PM) trade-date roll (`portfolio.js` line 378).
    public var priorEveningExplanation: String? {
        guard isPriorEveningFill else { return nil }
        let rollText = (easternCalendarDate.weekday == .sunday) ? "6:00 PM on Sunday" : "8:00 PM the evening before"
        return "This fill at \(easternCalendarDate.weekday.shortName) \(easternTimeLabel) ET belongs to the trade date \(tradeDate.weekday.shortName), \(Self.monthDayLabel(tradeDate)): a trade date starts at \(rollText)"
    }

    private static let monthNames = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    internal static func monthDayLabel(_ date: TradeDate) -> String {
        "\(monthNames[date.month - 1]) \(date.day)"
    }
}

/// One trade-date group of execution fills with subtotals and honest provenance pill (`Today (from IBKR)` / `IB Gateway` / `Recorded by Keel` / `IB statement`).
public struct TradeDayFillGroup: Sendable, Hashable, Codable, Identifiable {
    public let tradeDate: TradeDate
    public let rows: [LedgerFillRow]
    public let source: DataSourceTag
    public let pillLabel: String
    public let sourceNote: String
    public let totalCommission: Double
    public let totalRealizedPnL: Double
    public let hasRealizedPnL: Bool

    public init(
        tradeDate: TradeDate,
        rows: [LedgerFillRow],
        currentTradeDate: TradeDate
    ) {
        self.tradeDate = tradeDate
        self.rows = rows
        let resolvedSource = Self.resolveDaySource(rows: rows.map(\.execution), tradeDate: tradeDate, currentTradeDate: currentTradeDate)
        self.source = resolvedSource
        self.pillLabel = Self.pillLabel(for: resolvedSource, tradeDate: tradeDate, currentTradeDate: currentTradeDate)
        self.sourceNote = resolvedSource.note

        var commissionSum = Decimal.zero
        var realizedSum = Decimal.zero
        var sawRealized = false
        for row in rows {
            if let comm = row.execution.commission {
                commissionSum += OrderLedger.exactDecimal(from: comm)
            }
            if let realized = row.execution.realizedPnL {
                realizedSum += OrderLedger.exactDecimal(from: realized)
                sawRealized = true
            }
        }
        self.totalCommission = OrderLedger.roundCentsToDouble(commissionSum)
        self.totalRealizedPnL = OrderLedger.roundCentsToDouble(realizedSum)
        self.hasRealizedPnL = sawRealized
    }

    public var id: String {
        String(format: "%04d-%02d-%02d", tradeDate.year, tradeDate.month, tradeDate.day)
    }

    public var fills: [OrderExecution] {
        rows.map(\.execution)
    }

    public var fillCountLabel: String {
        rows.count == 1 ? "1 fill" : "\(rows.count) fills"
    }

    /// Computes the exact UI provenance pill (`portfolio.js` `SRC`: `"Today (from IBKR)"`, `"IB Gateway"`, `"Recorded by Keel"`, `"IB statement"`).
    public static func pillLabel(
        for source: DataSourceTag,
        tradeDate: TradeDate,
        currentTradeDate: TradeDate
    ) -> String {
        switch source {
        case .ibGateway:
            return (tradeDate == currentTradeDate) ? "Today (from IBKR)" : "IB Gateway"
        case .recordedByKeel:
            return "Recorded by Keel"
        case .ibStatement:
            return "IB statement"
        }
    }

    private static func resolveDaySource(
        rows: [OrderExecution],
        tradeDate: TradeDate,
        currentTradeDate: TradeDate
    ) -> DataSourceTag {
        guard !rows.isEmpty else {
            return (tradeDate == currentTradeDate) ? .ibGateway : .recordedByKeel
        }
        if rows.allSatisfy({ $0.source == .ibStatement }) {
            return .ibStatement
        }
        if rows.allSatisfy({ $0.source == .ibGateway }) {
            return .ibGateway
        }
        if rows.contains(where: { $0.source == .recordedByKeel }) {
            return .recordedByKeel
        }
        if tradeDate == currentTradeDate && rows.contains(where: { $0.source == .ibGateway }) {
            return .ibGateway
        }
        return rows[0].source
    }
}

/// Result report returned when merging imported IB Flex XML or CSV statement fills into `OrderLedger`.
public struct LedgerStatementMergeReport: Sendable, Hashable, Codable {
    public let importedCount: Int
    public let deduplicatedCount: Int
    public let upgradedFromLocalRecordCount: Int
    public let coveredTradeDates: [TradeDate]
    /// Rows that are neither in the ledger nor certain to be missing there: Keel has only a part of what they may be.
    public let leftOutCount: Int

    public init(
        importedCount: Int,
        deduplicatedCount: Int,
        upgradedFromLocalRecordCount: Int,
        coveredTradeDates: [TradeDate],
        leftOutCount: Int = 0
    ) {
        self.leftOutCount = leftOutCount
        self.importedCount = importedCount
        self.deduplicatedCount = deduplicatedCount
        self.upgradedFromLocalRecordCount = upgradedFromLocalRecordCount
        self.coveredTradeDates = coveredTradeDates.sorted()
    }
}

private struct KnownTradeDatesEnvelope: Sendable, Codable {
    var schemaVersion: Int = 1
    /// Trade dates that were over when their answer came.
    var tradeDates: [TradeDate]
    /// Trade dates that were still running when IB Gateway last answered: later fills may be missing.
    var runningTradeDates: [TradeDate]?
    /// Those of `tradeDates` that an account statement answered for.
    var statementTradeDates: [TradeDate]?
}

/// Per-account daily execution ledger persisted under `data/ledger/<account>/fills.jsonl` (with complete-answer coverage in `known-dates.json`).
///
/// - Groups every fill by **New York trade date** (`8:00 PM` ET evening roll, `6:00 PM` ET Sunday roll; `HOURS-SPEC.md` §1).
/// - Stamps honest provenance (`Today (from IBKR)` / `IB Gateway` / `Recorded by Keel` / `IB statement`; `FEATURE-SPEC.md` §2, §9.3) and never presents Keel's partial local recording as complete multi-day history.
/// - Remembers which `TradeDate`s were given a complete answer by IB Gateway or an imported IB statement (`PLAN.md` `T26`). An answer for the
///   running day counts only as long as that day runs: whoever reads the Gateway asks once more after the day's end (`8:00 PM` ET) to close it.
/// - Deduplicates live IB Gateway executions, Keel-recorded executions, and imported IB Flex XML/CSV statement fills.
/// - Cancelled orders are reported directly by `KeelBroker.completedOrders()` for today only and are never recorded locally (`ANSWERS.md`, `PLAN.md` T23 §1).
public actor OrderLedger {
    public static let olderFillsStatementHint =
        "Older fills come from IB statements. Set up Flex Query in Settings > Connection, or import a statement file."

    public static let cancelledOrdersSentence =
        "Cancelled orders come from IBKR and cover today only."

    public nonisolated let accountId: String
    private let diskStore: DiskStore
    private var fills: [OrderExecution] = []
    private var knownDates: Set<TradeDate> = []
    private var runningDates: Set<TradeDate> = []
    private var statementDates: Set<TradeDate> = []
    private nonisolated let changeCount = Mutex<UInt64>(0)
    private var liveSessionConfirmedExecIds: Set<String> = []
    private var hasLoadedFromDisk: Bool = false

    public init(
        diskStore: DiskStore,
        accountId: String = AccountFigures.defaultMockAccountId
    ) throws(StorageError) {
        do {
            self.accountId = try AccountMode.validateAccountId(accountId)
        } catch {
            throw .invalidAccountId(accountId)
        }
        self.diskStore = diskStore
    }

    // MARK: - Trade-Date Math (`HOURS-SPEC.md` §1)

    /// Computes the rolled US market `TradeDate` for an execution or cancellation timestamp (`8:00 PM` ET / Sunday `6:00 PM` ET roll, respecting parsed `ContractDetails` schedule overrides).
    public static func tradeDate(for contract: Contract, at timestamp: Date) -> TradeDate {
        contract.sessionSchedule().tradeDate(at: timestamp)
    }

    /// Computes the active `SessionKind` for `contract` at `timestamp`.
    public static func session(for contract: Contract, at timestamp: Date) -> SessionKind {
        contract.sessionSchedule().session(at: timestamp)
    }

    // MARK: - Disk Loading & Reset Survival

    /// Loads `data/ledger/<account>/fills.jsonl` and `known-dates.json` from `DiskStore` (any legacy `cancelled.jsonl` file already on disk is ignored, not deleted).
    public func load() async throws(StorageError) {
        let fillsURL = try diskStore.fillsLedgerFileURL(forAccountId: accountId)
        let knownURL = try diskStore.knownTradeDatesFileURL(forAccountId: accountId)
        let noneKnown = KnownTradeDatesEnvelope(tradeDates: [])
        let loaded = try await diskStore.readKeptLines(OrderExecution.self, at: fillsURL, replacingWithLostLines: (knownURL, noneKnown))
        fills = Self.sortedFillsDescending(loaded.records.filter { $0.accountId == accountId })

        // Without some of its fills no day is known to be whole.
        if !loaded.isWhole {
            knownDates = []
            runningDates = []
            statementDates = []
        } else if let envelope = try await diskStore.readKept(
            KnownTradeDatesEnvelope.self, at: knownURL, defaults: noneKnown, newestVersion: noneKnown.schemaVersion
        ) {
            knownDates = Set(envelope.tradeDates)
            runningDates = Set(envelope.runningTradeDates ?? [])
            statementDates = Set(envelope.statementTradeDates ?? [])
        } else {
            // Seed any previously persisted statement-sourced trade dates if `known-dates.json` did not exist yet.
            knownDates = Set(
                fills
                    .filter { $0.source == .ibStatement }
                    .map { Self.tradeDate(for: $0.contract, at: $0.timestamp) }
            )
            statementDates = knownDates
        }
        hasLoadedFromDisk = true
        noteChange()
    }

    /// Goes up with every change of the fills or of the known days, so that a reader knows when to ask again.
    public nonisolated var revision: UInt64 { changeCount.withLock { $0 } }

    private nonisolated func noteChange() {
        changeCount.withLock { $0 &+= 1 }
    }

    // MARK: - Known / Complete Trade Dates (`PLAN.md` `T26`)

    /// The known trade dates that an account statement answered for.
    public func statementTradeDates() async throws(StorageError) -> Set<TradeDate> {
        try await ensureLoaded()
        return statementDates
    }

    /// The trade dates of which this ledger has every fill, seen from `currentTradeDate`: past days that were over when IB Gateway or a statement answered for them, and the running day if IB Gateway has answered for it.
    public func knownTradeDates(currentTradeDate: TradeDate) async throws(StorageError) -> Set<TradeDate> {
        try await ensureLoaded()
        return runningDates.contains(currentTradeDate) ? knownDates.union([currentTradeDate]) : knownDates
    }

    /// True when every fill of `tradeDate` is known (as opposed to an unanswered, or a partially observed day).
    public func isTradeDateKnown(
        _ tradeDate: TradeDate,
        currentTradeDate: TradeDate
    ) async throws(StorageError) -> Bool {
        try await knownTradeDates(currentTradeDate: currentTradeDate).contains(tradeDate)
    }

    /// Records IB Gateway's answer to a question for executions, given at `answeredAt` and covering `coveredTradeDates` (also when it is empty: a day without trades).
    ///
    /// A day that was over by then is known for good; the day that was running is known while it runs; a later one is ignored.
    @discardableResult
    public func recordGatewayExecutions(
        _ incoming: [OrderExecution],
        coveredTradeDates: Set<TradeDate>,
        answeredAt: Date
    ) async throws(StorageError) -> [OrderExecution] {
        let stored = try await recordExecutions(incoming, confirmedLiveFromIB: true)
        let running = SessionSchedule.usEquities.tradeDate(at: answeredAt)
        try await noteKnownTradeDates(
            coveredTradeDates.filter { $0 < running },
            running: coveredTradeDates.contains(running) ? running : nil
        )
        return stored
    }

    private func noteKnownTradeDates(
        _ dates: Set<TradeDate>,
        running: TradeDate? = nil,
        fromStatement: Bool = false
    ) async throws(StorageError) {
        let newKnown = knownDates.union(dates)
        let newRunning = (running.map { [$0] } ?? runningDates).subtracting(newKnown)
        let newStatement = fromStatement ? statementDates.union(dates) : statementDates
        guard newKnown != knownDates || newRunning != runningDates || newStatement != statementDates else { return }
        knownDates = newKnown
        runningDates = newRunning
        statementDates = newStatement
        noteChange()
        let url = try diskStore.knownTradeDatesFileURL(forAccountId: accountId)
        let envelope = KnownTradeDatesEnvelope(
            tradeDates: knownDates.sorted(),
            runningTradeDates: runningDates.sorted(),
            statementTradeDates: statementDates.sorted()
        )
        try await diskStore.writeJSON(envelope, to: url)
    }

    // MARK: - Recording Live & Local Fills

    /// Records a single execution fill (from IB Gateway, Keel's runtime watcher, or test fixture), deduplicating by normalized `execId` and persisting atomically to `fills.jsonl`.
    @discardableResult
    public func recordExecution(
        _ execution: OrderExecution,
        confirmedLiveFromIB: Bool = false
    ) async throws(StorageError) -> OrderExecution {
        try await recordExecutions([execution], confirmedLiveFromIB: confirmedLiveFromIB)[0]
    }

    /// Records a batch of execution fills, merging commission/realized-P&L updates on matching `execId`s and persisting to `fills.jsonl`.
    @discardableResult
    public func recordExecutions(
        _ incoming: [OrderExecution],
        confirmedLiveFromIB: Bool = false
    ) async throws(StorageError) -> [OrderExecution] {
        try await ensureLoaded()
        guard !incoming.isEmpty else { return [] }
        var storedResults: [OrderExecution] = []
        storedResults.reserveCapacity(incoming.count)
        var added: [OrderExecution] = []

        for candidate in incoming {
            guard candidate.accountId == accountId else {
                throw .invalidAccountId(candidate.accountId)
            }
            if confirmedLiveFromIB && candidate.source == .ibGateway {
                liveSessionConfirmedExecIds.insert(Self.normalizeExecId(candidate.execId))
            }
            let normalizedIncomingId = Self.normalizeExecId(candidate.execId)
            if let existingIndex = fills.firstIndex(where: { Self.normalizeExecId($0.execId) == normalizedIncomingId }) {
                let merged = try Self.mergeExecution(existing: fills[existingIndex], incoming: candidate)
                fills[existingIndex] = merged
                storedResults.append(merged)
            } else if !Self.isSyntheticStatementExecId(candidate.execId), let rowIndex = fills.firstIndex(where: {
                Self.isSyntheticStatementExecId($0.execId) && Self.matchesCompositeSignature($0, candidate)
            }) {
                // A statement was there first: this is the trade of its row.
                let merged = try Self.mergeExecution(existing: fills[rowIndex], incoming: candidate)
                fills[rowIndex] = merged
                storedResults.append(merged)
            } else {
                fills.append(candidate)
                storedResults.append(candidate)
                added.append(candidate)
            }
        }
        try dropRowsMadeWhole(by: added)
        fills = Self.sortedFillsDescending(fills)
        try await persistFills()
        return storedResults
    }

    /// Merges statement-sourced executions (`DataSourceTag.ibStatement`) from `StatementImporter`, deduplicating against existing IB Gateway, Keel-recorded, and prior statement fills, and marking the trade dates it covers as known, except `incompleteTradeDates`.
    public func mergeStatementExecutions(
        _ statementExecutions: [OrderExecution],
        coveredTradeDates explicitCoveredDates: Set<TradeDate> = [],
        incompleteTradeDates: Set<TradeDate> = []
    ) async throws(StorageError) -> LedgerStatementMergeReport {
        try await ensureLoaded()
        var importedCount = 0
        var deduplicatedCount = 0
        var upgradedCount = 0
        var leftOutCount = 0
        var coveredDates = Set<TradeDate>()
        var matchedExistingIndices = Set<Int>()
        var added: [OrderExecution] = []
        var orderRows: [OrderExecution] = []

        for raw in statementExecutions {
            guard raw.accountId == accountId else {
                throw .invalidAccountId(raw.accountId)
            }
            let incoming = try Self.withSource(.ibStatement, on: raw)
            coveredDates.insert(Self.tradeDate(for: incoming.contract, at: incoming.timestamp))

            let incomingNormId = Self.normalizeExecId(incoming.execId)
            let incomingIsSynthetic = Self.isSyntheticStatementExecId(incoming.execId)

            if let exactIndex = fills.firstIndex(where: { Self.normalizeExecId($0.execId) == incomingNormId }) {
                let prior = fills[exactIndex]
                matchedExistingIndices.insert(exactIndex)
                let merged = try Self.mergeExecution(existing: prior, incoming: incoming, preferStatementSource: true)
                if prior.source != .ibStatement {
                    upgradedCount += 1
                }
                fills[exactIndex] = merged
                deduplicatedCount += 1
                continue
            }

            if let fuzzyIndex = fills.indices.first(where: { idx in
                guard !matchedExistingIndices.contains(idx) else { return false }
                let existing = fills[idx]
                let existingIsSynthetic = Self.isSyntheticStatementExecId(existing.execId)
                // Match on composite trade signature when at least one side lacks a wire IBExecID or came from a local recording.
                guard incomingIsSynthetic || existingIsSynthetic || existing.source != .ibStatement else {
                    return false
                }
                return Self.matchesCompositeSignature(existing, incoming)
            }) {
                let prior = fills[fuzzyIndex]
                matchedExistingIndices.insert(fuzzyIndex)
                let merged = try Self.mergeExecution(existing: prior, incoming: incoming, preferStatementSource: true)
                if prior.source != .ibStatement {
                    upgradedCount += 1
                }
                fills[fuzzyIndex] = merged
                deduplicatedCount += 1
                continue
            }

            if incomingIsSynthetic {
                orderRows.append(incoming)
                continue
            }
            fills.append(incoming)
            matchedExistingIndices.insert(fills.count - 1)
            added.append(incoming)
            importedCount += 1
        }

        // What is left has no execution id. It may be a whole order of which the ledger has the parts.
        var unmatchedRows: [OrderExecution] = []
        for row in orderRows {
            guard let parts = OrderParts.indices(of: row, among: fills, excluding: matchedExistingIndices) else {
                unmatchedRows.append(row)
                continue
            }
            if parts.contains(where: { fills[$0].source != .ibStatement }) { upgradedCount += 1 }
            try completeParts(at: parts, from: row)
            matchedExistingIndices.formUnion(parts)
            deduplicatedCount += 1
        }
        var doubtfulDates = Set<TradeDate>()
        for row in unmatchedRows {
            if OrderParts.mayBePartlyKnown(row, among: fills, excluding: matchedExistingIndices) {
                doubtfulDates.insert(Self.tradeDate(for: row.contract, at: row.timestamp))
                leftOutCount += 1
                continue
            }
            fills.append(row)
            matchedExistingIndices.insert(fills.count - 1)
            importedCount += 1
        }
        try dropRowsMadeWhole(by: added)

        if importedCount > 0 || upgradedCount > 0 {
            fills = Self.sortedFillsDescending(fills)
            try await persistFills()
        } else if deduplicatedCount > 0 {
            // Persist any enriched commission / realizedPnL fields even when counts stayed constant.
            fills = Self.sortedFillsDescending(fills)
            try await persistFills()
        }

        try await noteKnownTradeDates(
            coveredDates.union(explicitCoveredDates).subtracting(incompleteTradeDates).subtracting(doubtfulDates),
            fromStatement: true
        )

        return LedgerStatementMergeReport(
            importedCount: importedCount,
            deduplicatedCount: deduplicatedCount,
            upgradedFromLocalRecordCount: upgradedCount,
            coveredTradeDates: Array(coveredDates),
            leftOutCount: leftOutCount
        )
    }

    /// The parts of an order take over what only the row of the statement says, and count as confirmed by it.
    private func completeParts(at indices: [Int], from row: OrderExecution) throws(StorageError) {
        let parts = indices.map { fills[$0] }
        let commissions = OrderParts.shares(of: row.commission, over: parts.map { ($0.quantity, $0.commission) }, scale: 6)
        let realized = OrderParts.shares(of: row.realizedPnL, over: parts.map { ($0.quantity, $0.realizedPnL) }, scale: 2)
        for (place, index) in indices.enumerated() {
            fills[index] = try Self.withSource(
                .ibStatement, on: parts[place], commission: commissions[place], realizedPnL: realized[place]
            )
        }
    }

    /// Takes the rows of a statement away whose orders are there part by part now.
    private func dropRowsMadeWhole(by added: [OrderExecution]) throws(StorageError) {
        guard !added.isEmpty else { return }
        var used = Set<Int>()
        var whole = Set<Int>()
        for index in fills.indices where Self.isSyntheticStatementExecId(fills[index].execId) {
            guard added.contains(where: { OrderParts.canBePart($0, of: fills[index]) }),
                  let parts = OrderParts.indices(of: fills[index], among: fills, excluding: used) else { continue }
            try completeParts(at: parts, from: fills[index])
            used.formUnion(parts)
            whole.insert(index)
        }
        fills = fills.indices.filter { !whole.contains($0) }.map { fills[$0] }
    }

    // MARK: - Querying Fills by Trade Date

    /// All persisted executions newest-first, normalizing past-day `.ibGateway` entries loaded from disk to `.recordedByKeel` unless confirmed live by IB in this session.
    public func allExecutions(currentTradeDate: TradeDate) async throws(StorageError) -> [OrderExecution] {
        try await ensureLoaded()
        var output: [OrderExecution] = []
        output.reserveCapacity(fills.count)
        for raw in fills {
            output.append(try effectiveExecution(raw, currentTradeDate: currentTradeDate))
        }
        return output
    }

    /// Groups fills by rolled New York `TradeDate` newest-first (`Today / 2 days / 7 days / All`), with subtotals and `Today (from IBKR)` / `Recorded by Keel` / `IB statement` tags.
    public func fillGroups(
        range: FillHistoryRange = .sevenDays,
        currentTradeDate: TradeDate
    ) async throws(StorageError) -> [TradeDayFillGroup] {
        try await ensureLoaded()
        var rowsByDate: [TradeDate: [LedgerFillRow]] = [:]
        for rawExec in fills {
            let exec = try effectiveExecution(rawExec, currentTradeDate: currentTradeDate)
            let td = Self.tradeDate(for: exec.contract, at: exec.timestamp)
            if let maxDays = range.maxCalendarDaysBack {
                let daysBack = currentTradeDate.calendarDays(from: td)
                // Include `currentTradeDate` (`daysBack == 0`) and up to `maxDays - 1` prior days (`daysBack < maxDays`, matching `portfolio.js` `d.day > -n` + `asOf`), excluding future trade dates (`daysBack < 0`).
                if daysBack < 0 || daysBack >= maxDays {
                    continue
                }
            }
            let sess = Self.session(for: exec.contract, at: exec.timestamp)
            rowsByDate[td, default: []].append(LedgerFillRow(execution: exec, tradeDate: td, session: sess))
        }

        let sortedDates = rowsByDate.keys.sorted(by: >)
        return sortedDates.map { date in
            let sortedRows = (rowsByDate[date] ?? []).sorted { $0.execution.timestamp > $1.execution.timestamp }
            return TradeDayFillGroup(tradeDate: date, rows: sortedRows, currentTradeDate: currentTradeDate)
        }
    }

    /// True when the `7 days` view lacks statement-backed history on older days and should display `olderFillsStatementHint` (`FEATURE-SPEC.md` §2, `portfolio.js` line 385).
    public func shouldShowStatementSetupHint(
        range: FillHistoryRange,
        currentTradeDate: TradeDate
    ) async throws(StorageError) -> Bool {
        guard range == .sevenDays || range == .all else { return false }
        let groups = try await fillGroups(range: .all, currentTradeDate: currentTradeDate)
        let hasOlderStatement = groups.contains { group in
            group.tradeDate < currentTradeDate && group.source == .ibStatement
        }
        return !hasOlderStatement
    }

    // MARK: - Internal Provenance & Deduplication Helpers

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        try await load()
    }

    private func persistFills() async throws(StorageError) {
        let url = try diskStore.fillsLedgerFileURL(forAccountId: accountId)
        try await diskStore.writeJSONLines(fills, to: url)
        noteChange()
    }

    private func effectiveExecution(
        _ exec: OrderExecution,
        currentTradeDate: TradeDate
    ) throws(StorageError) -> OrderExecution {
        let td = Self.tradeDate(for: exec.contract, at: exec.timestamp)
        if exec.source == .ibGateway
            && td < currentTradeDate
            && !liveSessionConfirmedExecIds.contains(Self.normalizeExecId(exec.execId)) {
            return try Self.withSource(.recordedByKeel, on: exec)
        }
        return exec
    }

    internal static func exactDecimal(from value: Double) -> Decimal {
        guard value.isFinite else { return .zero }
        if let parsed = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")) {
            return parsed
        }
        return Decimal(value)
    }

    internal static func roundDecimal(_ value: Decimal, scale: Int) -> Double {
        var input = value
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &input, scale, .plain)
        return NSDecimalNumber(decimal: rounded).doubleValue
    }

    internal static func roundCentsToDouble(_ value: Decimal) -> Double {
        roundDecimal(value, scale: 2)
    }

    /// The id of a fill without the number of its correction: the same for every report about one fill.
    public static func normalizeExecId(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // IB execution price/split revisions append 2-digit `.01`, `.02`, ... segments (`0000e1a7.67501234.01.02`); strip the 4th numeric revision segment so corrections update in place.
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts[3].count == 2, parts[3].allSatisfy(\.isNumber) {
            trimmed = parts.prefix(3).joined(separator: ".")
        }
        return trimmed
    }

    private static func execRevisionNumber(_ raw: String) -> Int? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[3].count == 2, parts[3].allSatisfy(\.isNumber) else {
            return nil
        }
        return Int(parts[3])
    }

    internal static func isSyntheticStatementExecId(_ execId: String) -> Bool {
        execId.lowercased().hasPrefix("stmt-")
    }

    private static func matchesCompositeSignature(_ lhs: OrderExecution, _ rhs: OrderExecution) -> Bool {
        guard lhs.accountId == rhs.accountId,
              OrderParts.isSameContract(lhs.contract, rhs.contract),
              lhs.side == rhs.side,
              lhs.quantity == rhs.quantity else {
            return false
        }
        let priceDiff = abs(lhs.price - rhs.price)
        guard priceDiff < 0.0001 else { return false }
        let timeDiff = abs(lhs.timestamp.timeIntervalSince(rhs.timestamp))
        return timeDiff <= 1.0
    }

    private static func withSource(
        _ newSource: DataSourceTag,
        on exec: OrderExecution
    ) throws(StorageError) -> OrderExecution {
        if exec.source == newSource { return exec }
        return try withSource(newSource, on: exec, commission: exec.commission, realizedPnL: exec.realizedPnL)
    }

    private static func withSource(
        _ newSource: DataSourceTag,
        on exec: OrderExecution,
        commission: Double?,
        realizedPnL: Double?
    ) throws(StorageError) -> OrderExecution {
        do {
            return try OrderExecution(
                id: exec.id,
                execId: exec.execId,
                orderId: exec.orderId,
                clientId: exec.clientId,
                accountId: exec.accountId,
                contract: exec.contract,
                side: exec.side,
                quantity: exec.quantity,
                price: exec.price,
                venue: exec.venue,
                timestamp: exec.timestamp,
                session: exec.session,
                tradeDayOffset: exec.tradeDayOffset,
                commission: commission,
                realizedPnL: realizedPnL,
                isLiquidation: exec.isLiquidation,
                pendingPriceRevision: exec.pendingPriceRevision,
                source: newSource
            )
        } catch {
            throw .validationFailed(error.description)
        }
    }

    private static func mergeExecution(
        existing: OrderExecution,
        incoming: OrderExecution,
        preferStatementSource: Bool = false
    ) throws(StorageError) -> OrderExecution {
        let resolvedSource: DataSourceTag
        if preferStatementSource || existing.source == .ibStatement || incoming.source == .ibStatement {
            resolvedSource = .ibStatement
        } else if incoming.source == .ibGateway {
            resolvedSource = .ibGateway
        } else {
            resolvedSource = existing.source
        }

        let isNewerRevision: Bool = {
            if let oldRev = execRevisionNumber(existing.execId),
               let newRev = execRevisionNumber(incoming.execId),
               newRev > oldRev {
                return true
            }
            return false
        }()

        // Prefer real wire/Flex `ibExecID` over a synthetic CSV statement fingerprint ID, and advance on `.02+` wire price revisions.
        let resolvedExecId: String
        if isNewerRevision {
            resolvedExecId = incoming.execId
        } else if isSyntheticStatementExecId(existing.execId) && !isSyntheticStatementExecId(incoming.execId) {
            resolvedExecId = incoming.execId
        } else {
            resolvedExecId = existing.execId
        }
        let resolvedId: String
        if isNewerRevision && existing.id == existing.execId {
            resolvedId = incoming.id
        } else if isSyntheticStatementExecId(existing.id) && !isSyntheticStatementExecId(incoming.id) {
            resolvedId = incoming.id
        } else {
            resolvedId = existing.id
        }
        let resolvedOrderId = (existing.orderId != 0) ? existing.orderId : incoming.orderId
        let resolvedContract = (existing.contract.conId == nil && incoming.contract.conId != nil)
            ? incoming.contract
            : existing.contract
        let resolvedVenue: String = {
            if !incoming.venue.isEmpty && (existing.venue.isEmpty || existing.venue == "SMART") {
                return incoming.venue
            }
            return existing.venue.isEmpty ? incoming.venue : existing.venue
        }()

        do {
            return try OrderExecution(
                id: resolvedId,
                execId: resolvedExecId,
                orderId: resolvedOrderId,
                clientId: existing.clientId != 0 ? existing.clientId : incoming.clientId,
                accountId: existing.accountId,
                contract: resolvedContract,
                side: existing.side,
                quantity: incoming.quantity,
                price: incoming.price,
                venue: resolvedVenue,
                timestamp: existing.timestamp,
                session: existing.session ?? incoming.session,
                tradeDayOffset: existing.tradeDayOffset ?? incoming.tradeDayOffset,
                commission: incoming.commission ?? existing.commission,
                realizedPnL: incoming.realizedPnL ?? existing.realizedPnL,
                isLiquidation: existing.isLiquidation || incoming.isLiquidation,
                pendingPriceRevision: incoming.pendingPriceRevision,
                source: resolvedSource
            )
        } catch {
            throw .validationFailed(error.description)
        }
    }

    private static func sortedFillsDescending(_ list: [OrderExecution]) -> [OrderExecution] {
        list.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp > rhs.timestamp
            }
            return lhs.execId < rhs.execId
        }
    }
}
