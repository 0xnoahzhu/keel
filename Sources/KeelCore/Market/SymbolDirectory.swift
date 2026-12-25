import Foundation
import KeelDomain
import KeelStorage

/// In-memory and disk-backed (`contracts.json` & `market-rules.json`) contract and symbol-facts directory (`PLAN.md` T27).
///
/// - Pre-registers Keel's built-in read-only US market indices (`SPX`, `NDX`, `RUT`, `VIX`).
/// - Loads cached contracts and price-increment rules from `DiskStore` on startup so symbol facts
///   already obtained on the current trade date are available immediately without asking the broker again.
/// - Persists newly fetched `ContractMetadata` back to `contracts.json` and `market-rules.json` once per trade date.
@MainActor
public final class SymbolDirectory {
    private struct ContractEntry {
        var contract: Contract
        var asOf: Date
    }

    private struct FactsEntry {
        var reading: MarketReading<ContractMetadata>
        var fetchedTradeDate: TradeDate?
        /// When the broker refused it.
        var refusedAt: Date?
    }

    private var contractsById: [String: ContractEntry] = [:]
    private var nonOptionContractIdBySymbol: [String: String] = [:]
    private var contractRefusalBySymbol: [String: BrokerError] = [:]
    private var factsByKey: [String: FactsEntry] = [:]
    private var marketRulesById: [Int: PriceIncrementRule] = [:]

    public init() {}

    // MARK: - Startup Disk Hydration

    /// Seeds built-in read-only US indices and loads persisted `contracts.json` and `market-rules.json` from `diskStore`.
    public func loadFromDisk(diskStore: DiskStore, now: Date) async {
        for builtIn in Contract.builtInIndices {
            registerContract(builtIn, asOf: now, overwriteRicherOnly: true)
        }

        let cachedRules = (try? await diskStore.allCachedMarketRules()) ?? []
        for record in cachedRules {
            marketRulesById[record.rule.ruleId] = record.rule
        }

        let cachedContracts = (try? await diskStore.allCachedContracts()) ?? []
        for record in cachedContracts {
            registerContract(record.contract, asOf: record.cachedAt, overwriteRicherOnly: false)
            var metadata = reconstructMetadata(from: record)
            // What was found lately counts for this day, too: the days until then are counted anew (`A92`).
            if let report = record.facts?.dividendReport { metadata = metadata.with(report) }
            if let search = record.facts?.earningsSearch {
                metadata = metadata.with(search, on: SessionSchedule.usEquities.tradeDate(at: now))
            }
            metadata.isBorrowFeeOpen = record.facts?.isBorrowFeeOpen
            metadata.areHoursOpen = record.facts?.areHoursOpen
            let fetchedDay = SessionSchedule.usEquities.tradeDate(at: record.cachedAt)
            let entry = FactsEntry(
                reading: .ready(metadata, asOf: record.cachedAt),
                // A record of before `A74` does not say everything: IB is asked again.
                fetchedTradeDate: record.facts == nil ? nil : fetchedDay
            )
            factsByKey[Self.contractFactsKey(for: record.contract)] = entry
            if record.contract.kind != .option {
                factsByKey[Self.symbolFactsKey(for: record.contract.symbol)] = entry
            }
        }
    }

    // MARK: - Contract & Facts Registration

    /// Registers a known `Contract` (from positions, working/completed orders, option chains, scanners, or search).
    public func registerContract(
        _ incoming: Contract,
        asOf: Date,
        overwriteRicherOnly: Bool = true
    ) {
        let cid = incoming.id
        contractRefusalBySymbol.removeValue(forKey: incoming.symbol)

        if let existing = contractsById[cid] {
            let merged = overwriteRicherOnly
                ? Self.mergeContract(existing: existing.contract, incoming: incoming)
                : incoming
            contractsById[cid] = ContractEntry(contract: merged, asOf: asOf)
        } else {
            contractsById[cid] = ContractEntry(contract: incoming, asOf: asOf)
        }

        if incoming.kind != .option {
            nonOptionContractIdBySymbol[incoming.symbol] = cid
        }
    }

    /// Stores a fetched `ContractMetadata` snapshot in memory and returns the enriched `Contract` and `PriceIncrementRule`
    /// ready to be persisted to `contracts.json` and `market-rules.json`.
    public func storeFacts(
        _ incoming: ContractMetadata,
        requestedSymbol: String?,
        asOf: Date
    ) -> (contractToCache: Contract, ruleToCache: PriceIncrementRule, facts: ContractMetadata) {
        let metadata = keepingWhatWasSaid(incoming, asOf: asOf)
        let rule = metadata.priceIncrementRule
        marketRulesById[rule.ruleId] = rule

        let enrichedContract = Self.enrichContract(metadata.contract, with: metadata)
        registerContract(enrichedContract, asOf: asOf, overwriteRicherOnly: false)

        var enrichedMetadata = ContractMetadata(
            contract: enrichedContract,
            timeZoneId: metadata.timeZoneId,
            tradingHours: metadata.tradingHours,
            liquidHours: metadata.liquidHours,
            schedule: metadata.schedule,
            priceIncrementRule: rule,
            supportedOrderTypes: metadata.supportedOrderTypes,
            validExchanges: metadata.validExchanges,
            ineligibilityReasons: metadata.ineligibilityReasons,
            beta: metadata.beta,
            averageVolume: metadata.averageVolume,
            week52High: metadata.week52High,
            week52Low: metadata.week52Low,
            optionImpliedVolatility: metadata.optionImpliedVolatility,
            historicalVolatility: metadata.historicalVolatility,
            strikeStep: metadata.strikeStep,
            shortableShares: metadata.shortableShares,
            shortableLevel: metadata.shortableLevel,
            borrowFeeRate: metadata.borrowFeeRate,
            dividend: metadata.dividend,
            earnings: metadata.earnings,
            feedKind: metadata.feedKind,
            isCoreUniverseSymbol: metadata.isCoreUniverseSymbol
        )
        if let report = metadata.dividendReport { enrichedMetadata = enrichedMetadata.with(report) }
        if let search = metadata.earningsSearch {
            enrichedMetadata = enrichedMetadata.with(search, on: SessionSchedule.usEquities.tradeDate(at: asOf))
        }
        enrichedMetadata.isBorrowFeeOpen = metadata.isBorrowFeeOpen
        enrichedMetadata.areHoursOpen = metadata.areHoursOpen

        let tradeDate = SessionSchedule.usEquities.tradeDate(at: asOf)
        let entry = FactsEntry(
            reading: .ready(enrichedMetadata, asOf: asOf),
            fetchedTradeDate: tradeDate
        )
        factsByKey[Self.contractFactsKey(for: enrichedContract)] = entry
        if enrichedContract.kind != .option {
            factsByKey[Self.symbolFactsKey(for: enrichedContract.symbol)] = entry
        }
        if let requestedSymbol {
            let norm = Self.normalizeSymbol(requestedSymbol)
            if enrichedContract.kind != .option {
                nonOptionContractIdBySymbol[norm] = enrichedContract.id
                factsByKey[Self.symbolFactsKey(for: norm)] = entry
            }
            contractRefusalBySymbol.removeValue(forKey: norm)
        }

        return (enrichedMetadata.contract, rule, enrichedMetadata)
    }

    /// How long a fact that IBKR has not answered yet is left alone.
    static let openFactsPause: TimeInterval = 60

    /// IBKR says the next dividend when it likes, and the earnings are searched for apart: new facts that lack them do not take them
    /// away (`A92`).
    private func keepingWhatWasSaid(_ incoming: ContractMetadata, asOf: Date) -> ContractMetadata {
        guard incoming.contract.kind != .option, let old = facts(forSymbol: incoming.contract.symbol).value else { return incoming }
        var kept = incoming
        if incoming.dividendReport == nil, let report = old.dividendReport { kept = kept.with(report) }
        if incoming.earningsSearch == nil, let search = old.earningsSearch {
            kept = kept.with(search, on: SessionSchedule.usEquities.tradeDate(at: asOf))
        }
        return kept
    }

    /// Changes the facts of a symbol that are there. They stay as old as they were: the rest of them has not come anew. Returns what
    /// belongs on the disk.
    func take(_ change: (ContractMetadata) -> ContractMetadata, of rawSymbol: String) -> CachedContractRecord? {
        guard case .ready(let old, let asOf) = facts(forSymbol: rawSymbol) else { return nil }
        let new = change(old)
        guard new != old else { return nil }
        for key in [Self.contractFactsKey(for: new.contract), Self.symbolFactsKey(for: rawSymbol)] {
            guard factsByKey[key] != nil else { continue }
            factsByKey[key]?.reading = .ready(new, asOf: asOf)
        }
        contractsById[new.contract.id]?.contract = new.contract
        return CachedContractRecord(contract: new.contract, timeZoneId: new.timeZoneId, cachedAt: asOf, facts: CachedContractFacts(new))
    }

    /// Records a broker failure for a facts query, keeping any previously `.ready` facts intact across connection drops.
    public func storeFactsFailure(
        _ error: BrokerError,
        forFactsKey key: String,
        requestedSymbol: String?,
        preserveReadyOnDisconnect: Bool,
        at time: Date? = nil
    ) {
        if preserveReadyOnDisconnect,
           case .notConnected = error,
           factsByKey[key]?.reading.isReady == true {
            return
        }
        if factsByKey[key]?.reading.isReady == true, case .notConnected = error {
            return
        }
        // Without a connection nobody was asked: it is asked for as soon as there is one.
        let isRefusal = if case .notConnected = error { false } else { true }
        factsByKey[key] = FactsEntry(reading: .refused(error), fetchedTradeDate: nil, refusedAt: isRefusal ? time : nil)
        if let requestedSymbol {
            let norm = Self.normalizeSymbol(requestedSymbol)
            if nonOptionContractIdBySymbol[norm] == nil {
                contractRefusalBySymbol[norm] = error
            }
        }
    }

    /// A new connection may know what the one before refused.
    func forgetRefusals() {
        for key in factsByKey.keys { factsByKey[key]?.refusedAt = nil }
    }

    /// What was refused is not asked for again with every change of a page (`JN4-L6`): a symbol that IBKR does not know once a trade
    /// date, everything else after five minutes.
    private static func isDue(_ error: BrokerError, refusedAt: Date, now: Date, today: TradeDate) -> Bool {
        let isUnknown = switch error {
        case .unknownSymbol, .gatewayError(code: 200, message: _): true
        default: false
        }
        return isUnknown
            ? SessionSchedule.usEquities.tradeDate(at: refusedAt) < today : now.timeIntervalSince(refusedAt) >= openFactsPause * 5
    }

    // MARK: - Synchronous Lookup

    /// Whether something in the facts for `key` waits for an answer (`A92`): the calendar for everybody, the borrow fee where it is shown.
    func isAnswerOpen(forKey key: String, showsFee: Bool) -> Bool {
        guard let facts = factsByKey[key]?.reading.value else { return false }
        return facts.areHoursOpen == true || (showsFee && facts.isBorrowFeeOpen == true)
    }

    /// Whether facts for `key` still need to be requested from the broker on `currentTradeDate` (`once a trade date`).
    /// `now` lets facts with an open answer be asked for again after a pause. An open borrow fee counts only where the fee is shown,
    /// and there it is asked for at once when nobody has asked for it yet.
    public func shouldFetchFacts(
        forKey key: String, currentTradeDate: TradeDate, now: Date? = nil, showsFee: Bool = true, wasFeeAsked: Bool = true
    ) -> Bool {
        guard let entry = factsByKey[key] else {
            return true
        }
        if case .refused(let error) = entry.reading, let refusedAt = entry.refusedAt, let now {
            return Self.isDue(error, refusedAt: refusedAt, now: now, today: currentTradeDate)
        }
        guard entry.reading.isReady, let fetchedDay = entry.fetchedTradeDate else {
            return true
        }
        if case .ready(let facts, let asOf) = entry.reading, let now {
            let isPauseOver = now.timeIntervalSince(asOf) >= Self.openFactsPause
            if facts.areHoursOpen == true, isPauseOver { return true }
            if facts.isBorrowFeeOpen == true, showsFee, !wasFeeAsked || isPauseOver { return true }
        }
        return fetchedDay < currentTradeDate
    }

    /// Synchronous three-state reading of `ContractMetadata` for a US stock, ETF, or index symbol.
    public func facts(forSymbol rawSymbol: String) -> MarketReading<ContractMetadata> {
        let norm = Self.normalizeSymbol(rawSymbol)
        guard !norm.isEmpty else {
            return .refused(.unknownSymbol(rawSymbol))
        }
        let symKey = Self.symbolFactsKey(for: norm)
        if let entry = factsByKey[symKey] {
            return entry.reading
        }
        if let cid = nonOptionContractIdBySymbol[norm],
           let entry = factsByKey[Self.contractIdFactsKey(cid)] {
            return entry.reading
        }
        return .waiting
    }

    /// Synchronous three-state reading of `ContractMetadata` for a specific `Contract` (including options).
    public func facts(for contract: Contract) -> MarketReading<ContractMetadata> {
        if let entry = factsByKey[Self.contractFactsKey(for: contract)] {
            return entry.reading
        }
        if contract.kind != .option {
            return facts(forSymbol: contract.symbol)
        }
        return .waiting
    }

    /// Synchronous three-state reading of `Contract` for a US stock, ETF, or index symbol.
    public func contract(forSymbol rawSymbol: String) -> MarketReading<Contract> {
        let norm = Self.normalizeSymbol(rawSymbol)
        guard !norm.isEmpty else {
            return .refused(.unknownSymbol(rawSymbol))
        }
        if let cid = nonOptionContractIdBySymbol[norm],
           let entry = contractsById[cid] {
            return .ready(entry.contract, asOf: entry.asOf)
        }
        if let refusal = contractRefusalBySymbol[norm] {
            return .refused(refusal)
        }
        return .waiting
    }

    /// Synchronous three-state reading of `Contract` by canonical `Contract.id`.
    public func contract(id: String) -> MarketReading<Contract> {
        if let entry = contractsById[id] {
            return .ready(entry.contract, asOf: entry.asOf)
        }
        return .waiting
    }

    /// Known non-option `Contract` for `rawSymbol`, or `nil` if not yet resolved.
    public func knownContract(forSymbol rawSymbol: String) -> Contract? {
        contract(forSymbol: rawSymbol).value
    }

    /// Known `Contract` for canonical `id`, or `nil` if not yet resolved.
    public func knownContract(id: String) -> Contract? {
        contractsById[id]?.contract
    }

    /// Builds a query `Contract` suitable for calling `broker.contractMetadata(for:)` without prematurely caching an unverified contract.
    public func makeMetadataProbeContract(forSymbol rawSymbol: String) -> Result<Contract, BrokerError> {
        let norm = Self.normalizeSymbol(rawSymbol)
        guard !norm.isEmpty else {
            return .failure(.unknownSymbol(rawSymbol))
        }
        if let existing = knownContract(forSymbol: norm) {
            return .success(existing)
        }
        do {
            let probe = try Contract.stock(norm)
            return .success(probe)
        } catch {
            return .failure(.scopeViolation(error))
        }
    }

    // MARK: - Keys & Normalization Helpers

    public nonisolated static func normalizeSymbol(_ raw: String) -> String {
        (try? Contract.normalizeUSSymbol(raw))
            ?? raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    public static func symbolFactsKey(for rawSymbol: String) -> String {
        "sym:\(normalizeSymbol(rawSymbol))"
    }

    public static func contractFactsKey(for contract: Contract) -> String {
        contractIdFactsKey(contract.id)
    }

    public static func contractIdFactsKey(_ contractId: String) -> String {
        "cid:\(contractId)"
    }

    private func reconstructMetadata(from record: CachedContractRecord) -> ContractMetadata {
        let c = record.contract
        let zone = record.timeZoneId ?? "America/New_York"
        let rule = resolvePriceIncrementRule(for: c)
        return ContractMetadata(
            contract: c,
            timeZoneId: zone,
            tradingHours: c.tradingHours,
            liquidHours: c.liquidHours,
            schedule: c.sessionSchedule(timeZoneId: zone),
            priceIncrementRule: rule,
            supportedOrderTypes: c.supportedOrderTypes,
            validExchanges: record.facts?.validExchanges ?? [c.exchange],
            ineligibilityReasons: record.facts?.ineligibilityReasons ?? [],
            beta: record.facts?.beta,
            averageVolume: record.facts?.averageVolume,
            week52High: record.facts?.week52High,
            week52Low: record.facts?.week52Low,
            optionImpliedVolatility: record.facts?.optionImpliedVolatility,
            historicalVolatility: record.facts?.historicalVolatility,
            strikeStep: record.facts?.strikeStep,
            shortableShares: record.facts?.shortableShares,
            shortableLevel: record.facts?.shortableLevel,
            borrowFeeRate: record.facts?.borrowFeeRate,
            dividend: c.dividend,
            earnings: c.earnings,
            feedKind: record.facts?.feedKind ?? .live,
            isCoreUniverseSymbol: record.facts?.isCoreUniverseSymbol ?? false
        )
    }

    private func resolvePriceIncrementRule(for contract: Contract) -> PriceIncrementRule {
        for ruleId in contract.marketRuleIds {
            if let cached = marketRulesById[ruleId] {
                return cached
            }
        }
        let step = max(0.0001, contract.minTick)
        if let band = try? PriceIncrementBand(lowEdge: 0.0, increment: step),
           let fallback = try? PriceIncrementRule(ruleId: contract.marketRuleIds.first ?? 0, bands: [band]) {
            return fallback
        }
        // Unreachable for valid Contract.minTick > 0; safe non-unwrapping fallback.
        if let defaultBand = try? PriceIncrementBand(lowEdge: 0.0, increment: 0.01),
           let defaultRule = try? PriceIncrementRule(ruleId: 0, bands: [defaultBand]) {
            return defaultRule
        }
        fatalError("Invalid constant increment band")
    }

    private static func enrichContract(_ contract: Contract, with metadata: ContractMetadata) -> Contract {
        var ruleIds = contract.marketRuleIds
        let primaryRuleId = metadata.priceIncrementRule.ruleId
        if !ruleIds.contains(primaryRuleId) {
            ruleIds.insert(primaryRuleId, at: 0)
        }
        let mergedOrderTypes = metadata.supportedOrderTypes.isEmpty ? contract.supportedOrderTypes : metadata.supportedOrderTypes
        let rebuilt = try? Contract(
            conId: contract.conId,
            symbol: contract.symbol,
            name: contract.name,
            kind: contract.kind,
            currency: contract.currency,
            exchange: contract.exchange,
            primaryExchange: contract.primaryExchange,
            option: contract.option,
            minTick: contract.minTick,
            marketRuleIds: ruleIds,
            tradingHours: metadata.tradingHours ?? contract.tradingHours,
            liquidHours: metadata.liquidHours ?? contract.liquidHours,
            supportedOrderTypes: mergedOrderTypes,
            industry: contract.industry,
            category: contract.category,
            subcategory: contract.subcategory,
            dividend: metadata.dividend ?? contract.dividend,
            earnings: metadata.earnings ?? contract.earnings,
            proxyETFSymbol: contract.proxyETFSymbol
        )
        return rebuilt?.with(contract.particulars) ?? contract
    }

    private static func mergeContract(existing: Contract, incoming: Contract) -> Contract {
        let rebuilt = try? Contract(
            conId: incoming.conId ?? existing.conId,
            symbol: incoming.symbol,
            name: (incoming.name?.isEmpty == false) ? incoming.name : existing.name,
            kind: incoming.kind,
            currency: incoming.currency,
            exchange: incoming.exchange,
            primaryExchange: incoming.primaryExchange ?? existing.primaryExchange,
            option: incoming.option ?? existing.option,
            minTick: incoming.minTick,
            marketRuleIds: incoming.marketRuleIds.isEmpty ? existing.marketRuleIds : incoming.marketRuleIds,
            tradingHours: incoming.tradingHours ?? existing.tradingHours,
            liquidHours: incoming.liquidHours ?? existing.liquidHours,
            supportedOrderTypes: incoming.supportedOrderTypes.isEmpty ? existing.supportedOrderTypes : incoming.supportedOrderTypes,
            industry: incoming.industry ?? existing.industry,
            category: incoming.category ?? existing.category,
            subcategory: incoming.subcategory ?? existing.subcategory,
            dividend: incoming.dividend ?? existing.dividend,
            earnings: incoming.earnings ?? existing.earnings,
            proxyETFSymbol: incoming.proxyETFSymbol ?? existing.proxyETFSymbol
        )
        return rebuilt?.with(incoming.particulars ?? existing.particulars) ?? incoming
    }
}
