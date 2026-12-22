import Foundation
import KeelDomain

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

/// Persisted cancelled-order record stored in `data/ledger/<account>/cancelled.jsonl` (`FEATURE-SPEC.md` §2, `portfolio.js` `cancelled`).
///
/// IB Gateway reports cancelled orders for the current day only, and IB statements never include cancelled orders;
/// Keel persists cancelled orders locally from the first connected day onward with honest `.ibGateway` (today) / `.recordedByKeel` (earlier days) provenance.
public struct CancelledOrderRecord: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let orderId: Int
    public let permId: Int?
    public let accountId: String
    public let contract: Contract
    public let side: OrderSide
    public let orderType: String
    public let limitPrice: Double?
    public let auxPrice: Double?
    public let quantity: Int
    public let filledQuantity: Int
    public let tif: TimeInForce
    public let placedAt: Date?
    public let cancelledAt: Date
    public let reason: String
    public let title: String?
    public let source: DataSourceTag

    public init(
        id: String? = nil,
        orderId: Int,
        permId: Int? = nil,
        accountId: String = AccountFigures.defaultMockAccountId,
        contract: Contract,
        side: OrderSide,
        orderType: String,
        limitPrice: Double? = nil,
        auxPrice: Double? = nil,
        quantity: Int,
        filledQuantity: Int = 0,
        tif: TimeInForce = .day,
        placedAt: Date? = nil,
        cancelledAt: Date,
        reason: String,
        title: String? = nil,
        source: DataSourceTag = .ibGateway
    ) throws(DomainScopeError) {
        let validatedAccount = try AccountMode.validateAccountId(accountId)
        guard contract.isTradable else {
            throw .indexNotTradable(symbol: contract.symbol)
        }
        guard quantity > 0 else {
            throw .invalidQuantity("Cancelled order remaining quantity must be positive (got \(quantity)).")
        }
        guard filledQuantity >= 0 else {
            throw .invalidQuantity("Cancelled order filledQuantity must be non-negative (got \(filledQuantity)).")
        }
        let normalizedType = orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalizedType.isEmpty else {
            throw .invalidPrice("Cancelled order type must not be empty.")
        }
        if let limitPrice {
            guard limitPrice.isFinite, limitPrice > 0, limitPrice < Double.greatestFiniteMagnitude / 2 else {
                throw .invalidPrice("Cancelled order limitPrice must be finite and positive.")
            }
        }
        if let auxPrice {
            guard auxPrice.isFinite, auxPrice > 0, auxPrice < Double.greatestFiniteMagnitude / 2 else {
                throw .invalidPrice("Cancelled order auxPrice must be finite and positive.")
            }
        }
        let idAnchor = (permId != nil && permId != 0) ? "p\(permId ?? 0)" : "o\(orderId)"
        let millis = Int64((cancelledAt.timeIntervalSince1970 * 1_000.0).rounded())
        self.id = id ?? "cancel-\(idAnchor)-\(contract.id)-\(millis)"
        self.orderId = orderId
        self.permId = permId
        self.accountId = validatedAccount
        self.contract = contract
        self.side = side
        self.orderType = normalizedType
        self.limitPrice = limitPrice
        self.auxPrice = auxPrice
        self.quantity = quantity
        self.filledQuantity = filledQuantity
        self.tif = tif
        self.placedAt = placedAt
        self.cancelledAt = cancelledAt
        self.reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = (trimmedTitle?.isEmpty == true) ? nil : trimmedTitle
        // IB statements never carry cancelled orders; normalize any statement tag to `.recordedByKeel`.
        self.source = (source == .ibStatement) ? .recordedByKeel : source
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: try container.decode(String.self, forKey: .id),
            orderId: try container.decode(Int.self, forKey: .orderId),
            permId: try container.decodeIfPresent(Int.self, forKey: .permId),
            accountId: try container.decode(String.self, forKey: .accountId),
            contract: try container.decode(Contract.self, forKey: .contract),
            side: try container.decode(OrderSide.self, forKey: .side),
            orderType: try container.decode(String.self, forKey: .orderType),
            limitPrice: try container.decodeIfPresent(Double.self, forKey: .limitPrice),
            auxPrice: try container.decodeIfPresent(Double.self, forKey: .auxPrice),
            quantity: try container.decode(Int.self, forKey: .quantity),
            filledQuantity: try container.decodeIfPresent(Int.self, forKey: .filledQuantity) ?? 0,
            tif: try container.decode(TimeInForce.self, forKey: .tif),
            placedAt: try container.decodeIfPresent(Date.self, forKey: .placedAt),
            cancelledAt: try container.decode(Date.self, forKey: .cancelledAt),
            reason: try container.decode(String.self, forKey: .reason),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            source: try container.decode(DataSourceTag.self, forKey: .source)
        )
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

/// One trade-date group of cancelled orders with honest provenance pill (`Today (from IBKR)` vs `Recorded by Keel`, `FEATURE-SPEC.md` §2).
public struct TradeDayCancelGroup: Sendable, Hashable, Codable, Identifiable {
    public let tradeDate: TradeDate
    public let records: [CancelledOrderRecord]
    public let source: DataSourceTag
    public let pillLabel: String
    public let sourceNote: String

    public init(
        tradeDate: TradeDate,
        records: [CancelledOrderRecord],
        currentTradeDate: TradeDate
    ) {
        self.tradeDate = tradeDate
        self.records = records
        let resolvedSource: DataSourceTag = (tradeDate == currentTradeDate && !records.isEmpty && records.allSatisfy({ $0.source == .ibGateway }))
            ? .ibGateway
            : .recordedByKeel
        self.source = resolvedSource
        self.pillLabel = TradeDayFillGroup.pillLabel(
            for: resolvedSource,
            tradeDate: tradeDate,
            currentTradeDate: currentTradeDate
        )
        self.sourceNote = resolvedSource.note
    }

    public var id: String {
        String(format: "%04d-%02d-%02d", tradeDate.year, tradeDate.month, tradeDate.day)
    }

    public var orderCountLabel: String {
        records.count == 1 ? "1 order" : "\(records.count) orders"
    }
}

/// Result report returned when merging imported IB Flex XML or CSV statement fills into `OrderLedger`.
public struct LedgerStatementMergeReport: Sendable, Hashable, Codable {
    public let importedCount: Int
    public let deduplicatedCount: Int
    public let upgradedFromLocalRecordCount: Int
    public let coveredTradeDates: [TradeDate]

    public init(
        importedCount: Int,
        deduplicatedCount: Int,
        upgradedFromLocalRecordCount: Int,
        coveredTradeDates: [TradeDate]
    ) {
        self.importedCount = importedCount
        self.deduplicatedCount = deduplicatedCount
        self.upgradedFromLocalRecordCount = upgradedFromLocalRecordCount
        self.coveredTradeDates = coveredTradeDates.sorted()
    }
}

/// Per-account daily execution and cancelled-order ledger persisted under `data/ledger/<account>/{fills,cancelled}.jsonl`.
///
/// - Groups every fill and cancelled order by **New York trade date** (`8:00 PM` ET evening roll, `6:00 PM` ET Sunday roll; `HOURS-SPEC.md` §1).
/// - Stamps honest provenance (`Today (from IBKR)` / `IB Gateway` / `Recorded by Keel` / `IB statement`; `FEATURE-SPEC.md` §2, §9.3) and never presents Keel's partial local recording as complete multi-day history.
/// - Deduplicates live IB Gateway executions, Keel-recorded executions, and imported IB Flex XML/CSV statement fills.
public actor OrderLedger {
    public static let olderFillsStatementHint =
        "Older fills come from IB statements. Set up Flex Query in Settings > Connection, or import a statement file."

    public nonisolated let accountId: String
    private let diskStore: DiskStore
    private var fills: [OrderExecution] = []
    private var cancelled: [CancelledOrderRecord] = []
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

    /// Loads `data/ledger/<account>/{fills,cancelled}.jsonl` from `DiskStore`.
    public func load() async throws(StorageError) {
        let fillsURL = try diskStore.fillsLedgerFileURL(forAccountId: accountId)
        let cancelledURL = try diskStore.cancelledLedgerFileURL(forAccountId: accountId)
        let loadedFills = try await diskStore.readJSONLines(OrderExecution.self, at: fillsURL)
        let loadedCancelled = try await diskStore.readJSONLines(CancelledOrderRecord.self, at: cancelledURL)
        fills = Self.sortedFillsDescending(loadedFills.filter { $0.accountId == accountId })
        cancelled = Self.sortedCancelledDescending(loadedCancelled.filter { $0.accountId == accountId })
        hasLoadedFromDisk = true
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
            } else {
                fills.append(candidate)
                storedResults.append(candidate)
            }
        }
        fills = Self.sortedFillsDescending(fills)
        try await persistFills()
        return storedResults
    }

    /// Merges statement-sourced executions (`DataSourceTag.ibStatement`) from `StatementImporter`, deduplicating against existing IB Gateway, Keel-recorded, and prior statement fills.
    public func mergeStatementExecutions(
        _ statementExecutions: [OrderExecution]
    ) async throws(StorageError) -> LedgerStatementMergeReport {
        try await ensureLoaded()
        var importedCount = 0
        var deduplicatedCount = 0
        var upgradedCount = 0
        var coveredDates = Set<TradeDate>()
        var matchedExistingIndices = Set<Int>()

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

            fills.append(incoming)
            matchedExistingIndices.insert(fills.count - 1)
            importedCount += 1
        }

        if importedCount > 0 || upgradedCount > 0 {
            fills = Self.sortedFillsDescending(fills)
            try await persistFills()
        } else if deduplicatedCount > 0 {
            // Persist any enriched commission / realizedPnL fields even when counts stayed constant.
            fills = Self.sortedFillsDescending(fills)
            try await persistFills()
        }

        return LedgerStatementMergeReport(
            importedCount: importedCount,
            deduplicatedCount: deduplicatedCount,
            upgradedFromLocalRecordCount: upgradedCount,
            coveredTradeDates: Array(coveredDates)
        )
    }

    // MARK: - Recording Cancelled Orders

    /// Records a cancelled order (today from IB Gateway or recorded locally by Keel), deduplicating by `id`, `permId`, or `(orderId, contract, cancelledAt)` and persisting to `cancelled.jsonl`.
    @discardableResult
    public func recordCancellation(_ record: CancelledOrderRecord) async throws(StorageError) -> CancelledOrderRecord {
        try await ensureLoaded()
        guard record.accountId == accountId else {
            throw .invalidAccountId(record.accountId)
        }
        if let existingIndex = cancelled.firstIndex(where: { existing in
            if existing.id == record.id {
                return true
            }
            if let lhsPerm = existing.permId, let rhsPerm = record.permId, lhsPerm != 0, lhsPerm == rhsPerm {
                return true
            }
            if existing.orderId != 0,
               existing.orderId == record.orderId,
               existing.contract.id == record.contract.id,
               abs(existing.cancelledAt.timeIntervalSince(record.cancelledAt)) < 60.0 {
                return true
            }
            return false
        }) {
            cancelled[existingIndex] = record
        } else {
            cancelled.append(record)
        }
        cancelled = Self.sortedCancelledDescending(cancelled)
        try await persistCancelled()
        return record
    }

    // MARK: - Querying Fills & Cancelled Orders by Trade Date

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

    /// Groups cancelled orders by rolled New York `TradeDate` newest-first, labeling today `"Today (from IBKR)"` and earlier days `"Recorded by Keel"`.
    public func cancelGroups(currentTradeDate: TradeDate) async throws(StorageError) -> [TradeDayCancelGroup] {
        try await ensureLoaded()
        var byDate: [TradeDate: [CancelledOrderRecord]] = [:]
        for raw in cancelled {
            let td = Self.tradeDate(for: raw.contract, at: raw.cancelledAt)
            if td > currentTradeDate {
                continue
            }
            let effective: CancelledOrderRecord
            if td < currentTradeDate && raw.source == .ibGateway {
                do {
                    effective = try CancelledOrderRecord(
                        id: raw.id,
                        orderId: raw.orderId,
                        permId: raw.permId,
                        accountId: raw.accountId,
                        contract: raw.contract,
                        side: raw.side,
                        orderType: raw.orderType,
                        limitPrice: raw.limitPrice,
                        auxPrice: raw.auxPrice,
                        quantity: raw.quantity,
                        filledQuantity: raw.filledQuantity,
                        tif: raw.tif,
                        placedAt: raw.placedAt,
                        cancelledAt: raw.cancelledAt,
                        reason: raw.reason,
                        title: raw.title,
                        source: .recordedByKeel
                    )
                } catch {
                    throw .validationFailed(error.description)
                }
            } else {
                effective = raw
            }
            byDate[td, default: []].append(effective)
        }
        let sortedDates = byDate.keys.sorted(by: >)
        return sortedDates.map { date in
            let sorted = (byDate[date] ?? []).sorted { $0.cancelledAt > $1.cancelledAt }
            return TradeDayCancelGroup(tradeDate: date, records: sorted, currentTradeDate: currentTradeDate)
        }
    }

    /// Earliest `TradeDate` for which Keel has a locally recorded cancellation, used in `"earlier days were recorded by Keel since <date>"` (`portfolio.js` line 400).
    public func earliestRecordedCancelTradeDate() async throws(StorageError) -> TradeDate? {
        try await ensureLoaded()
        return cancelled
            .map { Self.tradeDate(for: $0.contract, at: $0.cancelledAt) }
            .min()
    }

    /// Verbatim provenance footer for `Portfolio › Cancelled` (`FEATURE-SPEC.md` §2, `portfolio.js` line 400).
    public func cancelledProvenanceSentence() async throws(StorageError) -> String {
        if let earliest = try await earliestRecordedCancelTradeDate() {
            return "Today\u{2019}s cancellations come from IBKR; earlier days were recorded by Keel since \(LedgerFillRow.monthDayLabel(earliest)). Older cancellations exist nowhere, not even in IB statements."
        }
        return "Today\u{2019}s cancellations come from IBKR; Keel records cancellations while it is connected. Older cancellations exist nowhere, not even in IB statements."
    }

    // MARK: - Internal Provenance & Deduplication Helpers

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        try await load()
    }

    private func persistFills() async throws(StorageError) {
        let url = try diskStore.fillsLedgerFileURL(forAccountId: accountId)
        try await diskStore.writeJSONLines(fills, to: url)
    }

    private func persistCancelled() async throws(StorageError) {
        let url = try diskStore.cancelledLedgerFileURL(forAccountId: accountId)
        try await diskStore.writeJSONLines(cancelled, to: url)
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

    internal static func normalizeExecId(_ raw: String) -> String {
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
              lhs.contract.id == rhs.contract.id,
              lhs.contract.multiplier == rhs.contract.multiplier,
              (lhs.contract.option?.tradingClass ?? lhs.contract.symbol) == (rhs.contract.option?.tradingClass ?? rhs.contract.symbol),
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
                commission: exec.commission,
                realizedPnL: exec.realizedPnL,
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

    private static func sortedCancelledDescending(_ list: [CancelledOrderRecord]) -> [CancelledOrderRecord] {
        list.sorted { lhs, rhs in
            if lhs.cancelledAt != rhs.cancelledAt {
                return lhs.cancelledAt > rhs.cancelledAt
            }
            return lhs.id < rhs.id
        }
    }
}
