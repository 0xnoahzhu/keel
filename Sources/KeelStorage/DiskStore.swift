import Darwin
import Foundation
import Synchronization
import KeelDomain

/// Errors raised by `KeelStorage` persistence, validation, and statement import routines.
public enum StorageError: Error, Sendable, Hashable, CustomStringConvertible {
    case emptyRootPath
    case pathOutsideRoot(String)
    case invalidAccountId(String)
    case invalidPathComponent(String)
    case expectedOptionContract(String)
    case corruptedData(path: String, detail: String)
    case ioFailure(path: String, detail: String)
    case validationFailed(String)
    case statementParseFailed(String)

    public var description: String {
        switch self {
        case .emptyRootPath:
            return "DiskStore root directory path must not be empty."
        case .pathOutsideRoot(let path):
            return "Refusing to access path outside DiskStore root directory: \(path)."
        case .invalidAccountId(let raw):
            return "Invalid account identifier for ledger storage: \(raw)."
        case .invalidPathComponent(let component):
            return "Invalid storage path component: \(component)."
        case .expectedOptionContract(let label):
            return "Held-option bar cache accepts listed option contracts only (got \(label))."
        case .corruptedData(let path, let detail):
            return "Corrupted persisted data at \(path): \(detail)"
        case .ioFailure(let path, let detail):
            return "Disk I/O failure at \(path): \(detail)"
        case .validationFailed(let reason):
            return reason
        case .statementParseFailed(let detail):
            return "Failed to parse IB statement: \(detail)"
        }
    }
}

/// Cached `ContractDetails` snapshot persisted under `caches/contracts.json`.
public struct CachedContractRecord: Sendable, Hashable, Codable, Identifiable {
    public let contract: Contract
    public let timeZoneId: String?
    public let cachedAt: Date
    /// The rest of what IB said about the contract. `nil` in a record of before `A74`: then IB has to be asked again.
    public let facts: CachedContractFacts?

    public init(contract: Contract, timeZoneId: String? = nil, cachedAt: Date, facts: CachedContractFacts? = nil) {
        self.contract = contract
        self.facts = facts
        let trimmedZone = timeZoneId?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timeZoneId = (trimmedZone?.isEmpty == true) ? nil : trimmedZone
        self.cachedAt = cachedAt
    }

    public var id: String { contract.id }
}

/// What the metadata of a contract say beside the contract itself (`A74`).
public struct CachedContractFacts: Sendable, Hashable, Codable {
    public let validExchanges: [String]
    public let ineligibilityReasons: [String]
    public let beta: Double?
    public let averageVolume: Int?
    public let week52High: Double?
    public let week52Low: Double?
    public let optionImpliedVolatility: Double?
    public let historicalVolatility: Double?
    public let strikeStep: Double?
    public let shortableShares: Int?
    public let shortableLevel: Double?
    public let borrowFeeRate: Double?
    public let feedKind: MarketDataFeedKind
    public let isCoreUniverseSymbol: Bool
    public let dividendReport: DividendReport?
    public let earningsSearch: EarningsSearch?
    public let isBorrowFeeOpen: Bool?
    public let areHoursOpen: Bool?

    public init(_ metadata: ContractMetadata) {
        validExchanges = metadata.validExchanges
        ineligibilityReasons = metadata.ineligibilityReasons
        beta = metadata.beta
        averageVolume = metadata.averageVolume
        week52High = metadata.week52High
        week52Low = metadata.week52Low
        optionImpliedVolatility = metadata.optionImpliedVolatility
        historicalVolatility = metadata.historicalVolatility
        strikeStep = metadata.strikeStep
        shortableShares = metadata.shortableShares
        shortableLevel = metadata.shortableLevel
        borrowFeeRate = metadata.borrowFeeRate
        feedKind = metadata.feedKind
        isCoreUniverseSymbol = metadata.isCoreUniverseSymbol
        dividendReport = metadata.dividendReport
        earningsSearch = metadata.earningsSearch
        isBorrowFeeOpen = metadata.isBorrowFeeOpen
        areHoursOpen = metadata.areHoursOpen
    }
}

/// Cached IB `MarketRule` increment table persisted under `caches/market-rules.json`.
public struct CachedMarketRuleRecord: Sendable, Hashable, Codable, Identifiable {
    public let rule: PriceIncrementRule
    public let cachedAt: Date

    public init(rule: PriceIncrementRule, cachedAt: Date) {
        self.rule = rule
        self.cachedAt = cachedAt
    }

    public var id: Int { rule.ruleId }
}

/// Pre-login 15-minute lock-screen candle cache entry persisted under `caches/lock-bars.json` (wiped on `Reset Keel`).
public struct CachedLockBarsRecord: Sendable, Hashable, Codable, Identifiable {
    public let symbol: String
    public let bars: [Bar]
    public let cachedAt: Date

    public init(symbol: String, bars: [Bar], cachedAt: Date) throws(DomainScopeError) {
        let normalized = try Contract.normalizeUSSymbol(symbol)
        // Lock Screen Stocks hold tradable US stocks and ETFs only, never read-only indices (`LOCK-SYMBOLS.md` §4).
        _ = try Contract.option(underlying: normalized, expiry: "20261218", strike: 100, right: .call)
        var byTimestamp: [Date: Bar] = [:]
        for bar in bars {
            byTimestamp[bar.timestamp] = bar
        }
        self.symbol = normalized
        self.bars = byTimestamp.values.sorted { $0.timestamp < $1.timestamp }
        self.cachedAt = cachedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            symbol: try container.decode(String.self, forKey: .symbol),
            bars: try container.decode([Bar].self, forKey: .bars),
            cachedAt: try container.decode(Date.self, forKey: .cachedAt)
        )
    }

    public var id: String { symbol }
}

/// Recorded historical candlestick series for a held option contract under `data/ledger/held-option-bars/`.
///
/// IB Gateway removes historical data once an option expires and serves no daily bars for options (`IB-INTERFACES.md` §6);
/// Keel records held options' intraday/multi-hour bars locally under `data/` so past-day replay and Peek fills survive expiration and `Reset Keel`.
public struct HeldOptionBarSeries: Sendable, Hashable, Codable, Identifiable {
    public let contract: Contract
    public let interval: BarInterval
    public let bars: [Bar]
    public let updatedAt: Date

    public init(
        contract: Contract,
        interval: BarInterval,
        bars: [Bar],
        updatedAt: Date
    ) throws(StorageError) {
        guard contract.kind == .option else {
            throw .expectedOptionContract(contract.displayLabel)
        }
        var byTimestamp: [Date: Bar] = [:]
        for bar in bars {
            byTimestamp[bar.timestamp] = bar
        }
        self.contract = contract
        self.interval = interval
        self.bars = byTimestamp.values.sorted { $0.timestamp < $1.timestamp }
        self.updatedAt = updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            contract: try container.decode(Contract.self, forKey: .contract),
            interval: try container.decode(BarInterval.self, forKey: .interval),
            bars: try container.decode([Bar].self, forKey: .bars),
            updatedAt: try container.decode(Date.self, forKey: .updatedAt)
        )
    }

    public var id: String {
        Self.storageKey(for: contract, interval: interval)
    }

    internal static func storageKey(for contract: Contract, interval: BarInterval) -> String {
        var base = contract.id
        if let opt = contract.option {
            if let tc = opt.tradingClass, !tc.isEmpty, tc != contract.symbol {
                base += "-tc-\(tc)"
            }
            if opt.multiplier != 100 {
                base += "-m\(opt.multiplier)"
            }
        }
        return "\(base)__\(interval.rawValue)"
    }
}

private struct ContractCacheEnvelope: Sendable, Codable {
    var schemaVersion: Int = 1
    var records: [CachedContractRecord]
}

private struct MarketRuleCacheEnvelope: Sendable, Codable {
    var schemaVersion: Int = 1
    var records: [CachedMarketRuleRecord]
}

private struct LockBarsCacheEnvelope: Sendable, Codable {
    var schemaVersion: Int = 1
    var records: [CachedLockBarsRecord]
}

/// Configurable-root disk persistence actor implementing the `LOCK-SPEC.md` §5 / `PLAN.md` §1.5 storage split.
///
/// - `data/` (`watchlists.json`, `alerts.json`, `notifications.json`, `lock-symbols.json`,
///   `ledger/held-option-bars/`) survives **Forgot PIN? -> Reset Keel**.
/// - `config/settings.json`, `caches/{contracts,market-rules,lock-bars}.json`, and `logs/` are wiped by `resetConfigurationAndCaches()`.
/// - Every write stages a temporary file inside the target folder and atomically replaces the destination without touching paths outside `rootDirectory`.
public actor DiskStore {
    /// Opaque token identifying one tracked in-flight disk write scope (`PLAN.md` A16 graceful quit).
    public struct WriteScopeToken: Sendable, Hashable {
        let id: UInt64
    }

    private struct WriteTrackerState: Sendable {
        var nextId: UInt64 = 1
        var activeIds: Set<UInt64> = []
        var nextWaiterId: UInt64 = 1
        var pendingWaiterRegistrations: Set<UInt64> = []
        var idleWaiters: [UInt64: CheckedContinuation<Void, Never>] = [:]
    }

    public nonisolated let rootDirectory: URL
    /// The clock of this Mac, also while the simulated market plays its day: the date in the name of a file that is put aside, and the
    /// stamps for another Mac.
    public nonisolated let clock: any KeelClock
    /// Who writes `logs/` of this root folder; Reset Keel goes through it.
    private nonisolated let logWriter: LogWriter?
    /// The log of the app. Whoever has this store writes into it too; silent where nobody handed one in.
    public nonisolated let log: KeelLog
    /// Files that Keel reads and does not write (`DamagedFile.swift`).
    var filesLeftAlone: Set<String> = []
    var keptFileNotices: [KeptFileNotice] = []
    // A50 (`TwoMacs/ChangeBook.swift`): when the person changed what. Without a book nothing is stamped.
    var changeBook: ChangeBook?
    var bookClock: (any KeelClock)?
    var firstPersonSettings: [PersonSetting: SettingValue] = [:]
    var isChangeBookUnsaved = false
    var heldBook: ChangeBook?
    var notedMeanwhile: [PersonPart: PersonData] = [:]
    /// Files that were damaged when they were read in this run: what is missing in them was not deleted by the person.
    var filesReadInPart: Set<String> = []
    /// Why what the simulated market kept could not be moved to its own place (`MarketFolders.swift`).
    var marketsTogether: StorageError?
    private nonisolated let writeTracker = Mutex(WriteTrackerState())

    /// Creates a `DiskStore` rooted strictly inside `rootDirectory`.
    /// Tests and snapshot runs pass a temporary folder so `~/Library` is never accessed (Rule 15).
    public init(
        rootDirectory: URL, clock: any KeelClock = SystemClock(), logWriter: LogWriter? = nil, log: KeelLog? = nil
    ) throws(StorageError) {
        self.clock = clock
        self.logWriter = logWriter
        self.log = log ?? logWriter?.log ?? .silent
        let standardized = rootDirectory.standardizedFileURL
        let rawPath = standardized.path(percentEncoded: false)
        guard !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rawPath != "/" else {
            throw .emptyRootPath
        }
        self.rootDirectory = standardized
    }

    /// Creates a fresh, unique temporary root directory inside the system temporary folder for isolated tests or headless snapshots.
    /// It is removed when the process ends (`TemporaryPlaces`).
    public static func makeTemporaryRootDirectory(prefix: String = "keel-storage") throws(StorageError) -> URL {
        let cleanPrefix = prefix
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let folderName = "\(cleanPrefix.isEmpty ? "keel-storage" : cleanPrefix)-\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderName, isDirectory: true)
            .standardizedFileURL
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            TemporaryPlaces.removeAtTheEnd(url)
            return url
        } catch {
            throw .ioFailure(path: url.path(percentEncoded: false), detail: error.localizedDescription)
        }
    }

    // MARK: - Canonical Directory & File Layout

    /// Persistent user data folder (`data/`), preserved across **Reset Keel** (`LOCK-SPEC.md` §5).
    public nonisolated var dataDirectory: URL {
        rootDirectory.appendingPathComponent("data", isDirectory: true)
    }

    /// Resettable preferences folder (`config/`), wiped on **Reset Keel**.
    public nonisolated var configDirectory: URL {
        rootDirectory.appendingPathComponent("config", isDirectory: true)
    }

    /// Resettable market metadata and candle caches folder (`caches/`), wiped on **Reset Keel**.
    public nonisolated var cachesDirectory: URL {
        rootDirectory.appendingPathComponent("caches", isDirectory: true)
    }

    /// How much the log takes and how many days it goes back, for Settings.
    @concurrent
    public nonisolated func logUsage() async -> LogUsage {
        logWriter?.usage() ?? LogUsage(bytes: LogFolder.bytes(in: logsDirectory), days: LogFolder.days(in: logsDirectory).count)
    }

    /// The log (`docs/dev/LOG.md`), wiped on **Reset Keel**. `LogWriter` writes it.
    public nonisolated var logsDirectory: URL {
        rootDirectory.appendingPathComponent("logs", isDirectory: true)
    }

    public nonisolated var watchlistsFileURL: URL {
        dataDirectory.appendingPathComponent("watchlists.json", isDirectory: false)
    }

    public nonisolated var alertsFileURL: URL {
        dataDirectory.appendingPathComponent("alerts.json", isDirectory: false)
    }

    public nonisolated var notificationsFileURL: URL {
        dataDirectory.appendingPathComponent("notifications.json", isDirectory: false)
    }

    public nonisolated var lockSymbolsFileURL: URL {
        dataDirectory.appendingPathComponent("lock-symbols.json", isDirectory: false)
    }

    /// The history of trades (`PLAN.md` `A41`). Unlike the other files of `data/` it goes with **Reset Keel**: it is account data.
    public nonisolated var historyDatabaseURL: URL {
        dataDirectory.appendingPathComponent("history.sqlite", isDirectory: false)
    }

    /// Finished candles (`PLAN.md` `A43`).
    public nonisolated var candleDatabaseURL: URL {
        cachesDirectory.appendingPathComponent("candles.sqlite", isDirectory: false)
    }

    public nonisolated var ledgerRootDirectory: URL {
        dataDirectory.appendingPathComponent("ledger", isDirectory: true)
    }

    public nonisolated var heldOptionBarsDirectory: URL {
        ledgerRootDirectory.appendingPathComponent("held-option-bars", isDirectory: true)
    }

    public nonisolated var settingsFileURL: URL {
        configDirectory.appendingPathComponent("settings.json", isDirectory: false)
    }

    /// What the lock keeps (`config/lock/`): the check value of the PIN and the count of wrong ones. `FileSecretStore` alone reads and
    /// writes here.
    public nonisolated var lockDirectory: URL {
        configDirectory.appendingPathComponent("lock", isDirectory: true)
    }

    /// Persistent UI layout preferences (`config/layout.json`), preserved across restarts and wiped on **Reset Keel** (`PLAN.md` A16).
    public nonisolated var layoutFileURL: URL {
        configDirectory.appendingPathComponent("layout.json", isDirectory: false)
    }

    /// Isolated sample-day folder (`sample-day/`) inside Keel's root holding transient simulated-account fills, notifications, and symbol facts (`PLAN.md` A16).
    public nonisolated var sampleDayDirectory: URL {
        rootDirectory.appendingPathComponent("sample-day", isDirectory: true)
    }

    public nonisolated var contractsCacheFileURL: URL {
        cachesDirectory.appendingPathComponent("contracts.json", isDirectory: false)
    }

    public nonisolated var marketRulesCacheFileURL: URL {
        cachesDirectory.appendingPathComponent("market-rules.json", isDirectory: false)
    }

    public nonisolated var lockBarsCacheFileURL: URL {
        cachesDirectory.appendingPathComponent("lock-bars.json", isDirectory: false)
    }

    /// Cached result of the last software update check (`caches/release-check.json`, wiped on Reset Keel; `A192`).
    public nonisolated var releaseCheckCacheFileURL: URL {
        cachesDirectory.appendingPathComponent("release-check.json", isDirectory: false)
    }

    // MARK: - Reset Keel Wipe (`LOCK-SPEC.md` §5)

    /// Wipes `config/`, `caches/`, and `logs/` while keeping `data/` (`watchlists.json`, `alerts.json`,
    /// `notifications.json`, `lock-symbols.json`, `ledger/`) intact (`LOCK-SPEC.md` §5). The history of trades goes too (`PLAN.md` `A41`).
    public func resetConfigurationAndCaches() throws(StorageError) {
        let targets = [configDirectory, cachesDirectory]
        let fm = FileManager.default
        var failure: StorageError?
        for directory in targets {
            try assertInsideRoot(directory)
            let path = directory.path(percentEncoded: false)
            if fm.fileExists(atPath: path) {
                do {
                    try fm.removeItem(at: directory)
                } catch {
                    // The others still go.
                    failure = .ioFailure(path: path, detail: error.localizedDescription)
                }
            }
        }
        do throws(StorageError) {
            if let logWriter { try logWriter.beginAgain() } else { try LogFolder.removeAll(in: logsDirectory) }
        } catch {
            failure = error
        }
        try assertInsideRoot(historyDatabaseURL)
        do {
            try SQLiteDatabase.removeFiles(at: historyDatabaseURL)
        } catch {
            failure = .ioFailure(path: historyDatabaseURL.path(percentEncoded: false), detail: error.localizedDescription)
        }
        beginSettingsAgainInChangeBook()
        if let failure { throw failure }
    }

    // MARK: - Atomic JSON & JSONL Primitives

    func readData(at url: URL) throws(StorageError) -> Data? {
        try assertInsideRoot(url)
        guard refusal(of: url) == nil else { return nil }
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            log.write(.data, "absent", ["file": nameInLog(url)])
            return nil
        }
        do {
            let data = try Data(contentsOf: url)
            log.write(.data, "read", ["file": nameInLog(url), "bytes": data.count], atMostPerMinute: 5, per: "read \(nameInLog(url))")
            return data
        } catch {
            log.write(.data, "not-read", ["file": nameInLog(url), "error": LogFields(error: error)])
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
    }

    /// Reads and decodes a JSON file inside `rootDirectory`, returning `nil` if the file does not exist yet.
    public func readJSON<T: Decodable>(_ type: T.Type, at url: URL) throws(StorageError) -> T? {
        guard let data = try readData(at: url) else { return nil }
        let path = url.path(percentEncoded: false)
        do {
            return try Self.makeJSONDecoder().decode(T.self, from: data)
        } catch {
            throw .corruptedData(path: path, detail: error.localizedDescription)
        }
    }

    /// Atomically encodes and writes `value` as pretty-printed, key-sorted JSON to `url` inside `rootDirectory`.
    /// `onlyForOwner`: nobody else on this Mac may read the file.
    public func writeJSON<T: Encodable>(_ value: T, to url: URL, onlyForOwner: Bool = false) throws(StorageError) {
        try assertInsideRoot(url)
        let path = url.path(percentEncoded: false)
        let encoder = Self.makeJSONEncoder(prettyPrinted: true)
        let encoded: Data
        do {
            var raw = try encoder.encode(value)
            raw.append(0x0A)
            encoded = raw
        } catch {
            throw .corruptedData(path: path, detail: error.localizedDescription)
        }
        try writeDataAtomically(encoded, to: url, onlyForOwner: onlyForOwner)
    }

    /// Reads a newline-delimited JSON Lines (`.jsonl`) file inside `rootDirectory`, returning `[]` if absent.
    public func readJSONLines<T: Decodable>(_ type: T.Type, at url: URL) throws(StorageError) -> [T] {
        try assertInsideRoot(url)
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            return []
        }
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
        let decoder = Self.makeJSONDecoder()
        var results: [T] = []
        let lines = text.split(whereSeparator: \.isNewline)
        results.reserveCapacity(lines.count)
        for (lineIndex, lineSlice) in lines.enumerated() {
            let trimmed = lineSlice.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard let lineData = trimmed.data(using: .utf8) else {
                throw .corruptedData(path: path, detail: "Invalid UTF-8 on line \(lineIndex + 1).")
            }
            do {
                let decoded = try decoder.decode(T.self, from: lineData)
                results.append(decoded)
            } catch {
                throw .corruptedData(path: path, detail: "Line \(lineIndex + 1): \(error.localizedDescription)")
            }
        }
        return results
    }

    /// Atomically writes `values` as single-line-per-record JSON Lines (`.jsonl`) to `url` inside `rootDirectory`.
    public func writeJSONLines<T: Encodable>(_ values: [T], to url: URL) throws(StorageError) {
        try assertInsideRoot(url)
        let path = url.path(percentEncoded: false)
        let encoder = Self.makeJSONEncoder(prettyPrinted: false)
        var buffer = Data()
        do {
            for value in values {
                let line = try encoder.encode(value)
                buffer.append(line)
                buffer.append(0x0A)
            }
        } catch {
            throw .corruptedData(path: path, detail: error.localizedDescription)
        }
        try writeDataAtomically(buffer, to: url)
    }

    /// Appends a single JSONL record to `url` via atomic staging so readers never see a partially written line.
    public func appendJSONLine<T: Codable>(_ value: T, to url: URL) throws(StorageError) {
        var existing = try readJSONLines(T.self, at: url)
        existing.append(value)
        try writeJSONLines(existing, to: url)
    }

    /// Removes a specific file inside `rootDirectory` if it exists.
    public func removeFileIfExists(at url: URL) throws(StorageError) {
        try assertInsideRoot(url)
        let path = url.path(percentEncoded: false)
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        do {
            try fm.removeItem(at: url)
        } catch {
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
    }

    // MARK: - Accounts (`config/accounts.json`)

    /// The accounts Keel has seen connected and where their IB Gateway is, so that one whose Gateway does not answer can be picked too.
    public func loadAccounts() throws(StorageError) -> [BrokerAccount] {
        try readKept([BrokerAccount].self, at: accountsFileURL, defaults: []) ?? []
    }

    public func saveAccounts(_ accounts: [BrokerAccount]) throws(StorageError) {
        try writeJSON(accounts, to: accountsFileURL)
    }

    private nonisolated var accountsFileURL: URL {
        configDirectory.appendingPathComponent("accounts.json", isDirectory: false)
    }

    // MARK: - Orders Without an Answer (`config/unanswered-orders.json`)

    /// The orders and changes of `account` that IBKR never answered (`PLAN.md` `G04`).
    public func orderQuestions(of account: AccountNumber) throws(StorageError) -> [OrderQuestion] {
        try allOrderQuestions().filter { $0.account == account }
    }

    /// `former`: the entry that this one takes the place of, in the same write.
    public func keepOrderQuestion(_ question: OrderQuestion, replacing former: String? = nil) throws(StorageError) {
        let others = try allOrderQuestions().filter { !(($0.id == question.id || $0.id == former) && $0.account == question.account) }
        // A file that is left alone is not written. That is an error here: a question that is not kept is asked by nobody after a restart.
        guard !isLeftAlone(questionsFileURL) else {
            throw .ioFailure(path: questionsFileURL.path(percentEncoded: false), detail: "Keel leaves this file alone.")
        }
        try writeJSON(others + [question], to: questionsFileURL)
    }

    public func forgetOrderQuestion(_ id: String, of account: AccountNumber) throws(StorageError) {
        let all = try allOrderQuestions()
        let left = all.filter { !($0.id == id && $0.account == account) }
        guard left.count != all.count else { return }
        try writeJSON(left, to: questionsFileURL)
    }

    public func allOrderQuestions() throws(StorageError) -> [OrderQuestion] {
        try readKept([OrderQuestion].self, at: questionsFileURL, defaults: []) ?? []
    }

    /// Reset Keel takes it with the other things of an account.
    private nonisolated var questionsFileURL: URL {
        configDirectory.appendingPathComponent("unanswered-orders.json", isDirectory: false)
    }

    // MARK: - Exercises That Were Sent (`config/sent-exercises.json`)

    /// Those of every account: the store keeps them all and writes the whole list again.
    public func sentExercises() throws(StorageError) -> [SentExercise] {
        try readKept([SentExercise].self, at: exercisesFileURL, defaults: []) ?? []
    }

    public func saveSentExercises(_ list: [SentExercise]) throws(StorageError) { try writeJSON(list, to: exercisesFileURL) }

    private nonisolated var exercisesFileURL: URL {
        configDirectory.appendingPathComponent("sent-exercises.json", isDirectory: false)
    }

    // MARK: - When Orders Were Sent (`config/sent-orders.json`)

    /// Those of every account, by IBKR's permanent number (A95).
    public func sentOrderTimes() throws(StorageError) -> [SentOrderTime] {
        try readKept([SentOrderTime].self, at: sentTimesFileURL, defaults: []) ?? []
    }

    public func saveSentOrderTimes(_ times: [SentOrderTime]) throws(StorageError) { try writeJSON(times, to: sentTimesFileURL) }

    private nonisolated var sentTimesFileURL: URL {
        configDirectory.appendingPathComponent("sent-orders.json", isDirectory: false)
    }

    // MARK: - Protective Stops Last Seen (`config/watched-stops.json`)

    /// The protective stops last seen working for `account`, kept across runs (A220).
    /// A file that cannot be read counts as no record, and nothing else fails because of it.
    public func watchedStops(of account: AccountNumber) throws(StorageError) -> [WatchedStop] {
        try allWatchedStops().filter { $0.account == account }
    }

    public func saveWatchedStops(_ stops: [WatchedStop], for account: AccountNumber) throws(StorageError) {
        let others = (try? allWatchedStops().filter { $0.account != account }) ?? []
        try writeJSON(others + stops, to: watchedStopsFileURL)
    }

    public func allWatchedStops() throws(StorageError) -> [WatchedStop] {
        try readKept([WatchedStop].self, at: watchedStopsFileURL, defaults: []) ?? []
    }

    public nonisolated var watchedStopsFileURL: URL {
        configDirectory.appendingPathComponent("watched-stops.json", isDirectory: false)
    }

    // MARK: - The Folder Itself

    /// Whether Keel can keep anything at all: makes its folder when it is not there, and writes, reads and deletes a file in it. The error has
    /// the words of macOS.
    public func proveUsable() throws(StorageError) {
        let probe = rootDirectory.appendingPathComponent(".keel-probe", isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            try Data("Keel".utf8).write(to: probe)
            _ = try Data(contentsOf: probe)
            try FileManager.default.removeItem(at: probe)
        } catch {
            // A disk that is full still gives what stands on it, and Keel starts with that.
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return }
            throw .ioFailure(path: rootDirectory.path(percentEncoded: false), detail: error.localizedDescription)
        }
    }

    // MARK: - Alerts & Lock Symbols Persistence (`data/`)

    /// Alerts on a position of before `A49` name no account: they go to the first one that connects.
    public func claimAlerts(for account: AccountNumber) throws(StorageError) {
        guard let kept = try readAlertsFile(), kept.contains(where: { $0.rule.belongsToAccount && $0.account == nil }) else { return }
        let claimed = kept.map { KeptAlert(account: $0.rule.belongsToAccount ? $0.account ?? account : nil, rule: $0.rule) }
        try writeAlerts(claimed)
    }

    /// The common alerts and those of `account` from `data/alerts.json`, or `nil` when no alerts file exists yet.
    public func loadAlerts(for account: AccountNumber?) throws(StorageError) -> [AlertRule]? {
        guard let kept = try readAlertsFile() else { return nil }
        return kept.filter { !$0.rule.belongsToAccount || (account != nil && $0.account == account) }.map(\.rule)
    }

    /// Atomically persists the alerts that Keel watches while `account` is on show. Those of other accounts, and those that nobody has
    /// claimed yet, stay in the file as they are.
    public func saveAlerts(_ rules: [AlertRule], for account: AccountNumber?) throws(StorageError) {
        let others = try alertsInFile().filter { saved in
            saved.rule.belongsToAccount && (account == nil || saved.account != account)
        }
        let own = rules.compactMap { rule -> KeptAlert? in
            guard rule.belongsToAccount else { return KeptAlert(account: nil, rule: rule) }
            return account.map { KeptAlert(account: $0, rule: rule) }
        }
        try writeAlerts(own + others)
    }

    /// What stands in the file before it is written again, read once when the file is whole. One that cannot be read at this moment is an
    /// error the person hears of. Reading it as a kept file would leave it alone from here on, and the alert would seem to be saved.
    private func alertsInFile() throws(StorageError) -> [KeptAlert] {
        guard !isLeftAlone(alertsFileURL) else { return try readAlertsFile() ?? [] }
        guard let data = try readData(at: alertsFileURL) else { return [] }
        if let file = try? Self.makeJSONDecoder().decode(AlertsFile.self, from: data), file.schemaVersion <= AlertsFile.version {
            return file.alerts
        }
        return try readAlertsFile() ?? []
    }

    /// The Gateway's alerts begin with a file that the app of before the two markets leaves alone: that one would put its samples there,
    /// for good, and measure them on real prices (`A74`).
    func beginAlertsOfGateway() {
        guard !FileManager.default.fileExists(atPath: alertsFileURL.path(percentEncoded: false)) else { return }
        do { try writeJSON(AlertsFile(alerts: []), to: alertsFileURL) } catch { log.failed("write a file", error) }
    }

    func writeAlerts(_ kept: [KeptAlert]) throws(StorageError) {
        try writeJSON(AlertsFile(alerts: kept), to: alertsFileURL)
        note(.alerts, PersonData(alerts: kept.compactMap(\.personAlert)))
    }

    func readAlertsFile() throws(StorageError) -> [KeptAlert]? {
        if holdsPlainList(at: alertsFileURL) {
            return try readKept([AlertRule].self, at: alertsFileURL, defaults: [])?.map { KeptAlert(account: nil, rule: $0) }
        }
        return try readKept(
            AlertsFile.self, at: alertsFileURL, defaults: AlertsFile(alerts: []), newestVersion: AlertsFile.version
        )?.alerts
    }

    // MARK: - Contract Cache (`caches/contracts.json`)

    /// What a cache holds before a write. A damaged one counts as empty: the write replaces it, and the broker fills it again.
    private func heldForRewriting<Record>(_ read: () throws(StorageError) -> [Record]) throws(StorageError) -> [Record] {
        do {
            return try read()
        } catch {
            guard case .corruptedData = error else { throw error }
            return []
        }
    }

    /// Loads all cached contracts from `caches/contracts.json`.
    public func allCachedContracts() throws(StorageError) -> [CachedContractRecord] {
        guard let envelope = try readJSON(ContractCacheEnvelope.self, at: contractsCacheFileURL) else {
            return []
        }
        return envelope.records
    }

    /// Caches or updates a single US stock, ETF, option, or index contract under `caches/contracts.json`.
    public func cacheContract(
        _ contract: Contract,
        timeZoneId: String? = nil,
        at now: Date
    ) throws(StorageError) {
        try cacheContracts([CachedContractRecord(contract: contract, timeZoneId: timeZoneId, cachedAt: now)])
    }

    /// How long a record stays that nobody asked for again.
    private static let contractsAreKept: TimeInterval = 60 * 86_400

    /// Caches or updates a batch of contract records under `caches/contracts.json`, deduplicating by exact contract identity and `conId`.
    public func cacheContracts(_ incoming: [CachedContractRecord]) throws(StorageError) {
        guard !incoming.isEmpty else { return }
        var existing = try heldForRewriting { () throws(StorageError) in try allCachedContracts() }
        for record in incoming {
            existing.removeAll { candidate in
                if Self.sameContractCacheIdentity(candidate.contract, record.contract) {
                    return true
                }
                if let lhsConId = candidate.contract.conId, let rhsConId = record.contract.conId, lhsConId == rhsConId {
                    return true
                }
                return false
            }
            existing.append(record)
        }
        // What nobody needs any more goes with this write: options that have expired, and records that were not renewed for long.
        if let now = incoming.map(\.cachedAt).max() {
            let today = TradeDate(easternCalendarDateOf: now), new = Set(incoming.map(\.contract.id))
            existing.removeAll { record in
                guard !new.contains(record.contract.id) else { return false }
                if let expiry = record.contract.option.flatMap({ TradeDate(yyyymmdd: $0.expiry) }), expiry < today { return true }
                return now.timeIntervalSince(record.cachedAt) > Self.contractsAreKept
            }
        }
        existing.sort { $0.contract.id < $1.contract.id }
        try writeJSON(ContractCacheEnvelope(records: existing), to: contractsCacheFileURL)
    }

    private static func sameContractCacheIdentity(_ lhs: Contract, _ rhs: Contract) -> Bool {
        guard lhs.id == rhs.id else { return false }
        if lhs.kind == .option || rhs.kind == .option {
            return lhs.multiplier == rhs.multiplier
                && (lhs.option?.tradingClass ?? lhs.symbol) == (rhs.option?.tradingClass ?? rhs.symbol)
        }
        return true
    }

    /// Looks up a cached contract by canonical `Contract.id` (e.g. `"stock:NVDA"` or `"TSLA-20261218-340-P"`).
    public func cachedContract(id: String) throws(StorageError) -> CachedContractRecord? {
        try allCachedContracts().first { $0.contract.id == id }
    }

    /// Looks up a cached contract by IB `conId`.
    public func cachedContract(conId: Int) throws(StorageError) -> CachedContractRecord? {
        try allCachedContracts().first { $0.contract.conId == conId }
    }

    /// Looks up a cached stock/ETF/index contract by symbol (normalizing `BRK.B` -> `BRK B`).
    /// When `kind` is `nil`, option contracts sharing the underlying `symbol` are excluded so `"TSLA-..."` options never shadow `"stock:TSLA"`.
    public func cachedContract(symbol: String, kind: AssetKind? = nil) throws(StorageError) -> CachedContractRecord? {
        let normalized = (try? Contract.normalizeUSSymbol(symbol))
            ?? symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return try allCachedContracts().first { record in
            guard record.contract.symbol == normalized else { return false }
            if let kind {
                return record.contract.kind == kind
            }
            return record.contract.kind != .option
        }
    }

    // MARK: - Market-Rule Cache (`caches/market-rules.json`)

    /// Loads all cached `PriceIncrementRule`s from `caches/market-rules.json`.
    public func allCachedMarketRules() throws(StorageError) -> [CachedMarketRuleRecord] {
        guard let envelope = try readJSON(MarketRuleCacheEnvelope.self, at: marketRulesCacheFileURL) else {
            return []
        }
        return envelope.records
    }

    /// Caches or updates an IB `PriceIncrementRule` under `caches/market-rules.json`.
    public func cacheMarketRule(_ rule: PriceIncrementRule, at now: Date) throws(StorageError) {
        try cacheMarketRules([CachedMarketRuleRecord(rule: rule, cachedAt: now)])
    }

    public func cacheMarketRules(_ incoming: [CachedMarketRuleRecord]) throws(StorageError) {
        guard !incoming.isEmpty else { return }
        let rules = Dictionary(incoming.map { ($0.rule.ruleId, $0) }) { _, last in last }
        var existing = try heldForRewriting { () throws(StorageError) in try allCachedMarketRules() }
        existing.removeAll { rules[$0.rule.ruleId] != nil }
        existing.append(contentsOf: rules.values)
        existing.sort { $0.rule.ruleId < $1.rule.ruleId }
        try writeJSON(MarketRuleCacheEnvelope(records: existing), to: marketRulesCacheFileURL)
    }

    /// Looks up a cached `PriceIncrementRule` by `ruleId`.
    public func cachedMarketRule(ruleId: Int) throws(StorageError) -> PriceIncrementRule? {
        try allCachedMarketRules().first { $0.rule.ruleId == ruleId }?.rule
    }

    // MARK: - Lock-Screen Pre-Login Candle Cache (`caches/lock-bars.json`)

    /// Caches 15-minute lock-screen candles for `symbol` under `caches/lock-bars.json` (wiped on `Reset Keel`).
    public func cacheLockBars(symbol: String, bars: [Bar], at now: Date) throws(StorageError) {
        let record: CachedLockBarsRecord
        do {
            record = try CachedLockBarsRecord(symbol: symbol, bars: bars, cachedAt: now)
        } catch {
            throw .validationFailed(error.description)
        }
        var records = try heldForRewriting { () throws(StorageError) in
            try readJSON(LockBarsCacheEnvelope.self, at: lockBarsCacheFileURL)?.records ?? []
        }
        records.removeAll { $0.symbol == record.symbol }
        records.append(record)
        records.sort { $0.symbol < $1.symbol }
        try writeJSON(LockBarsCacheEnvelope(records: records), to: lockBarsCacheFileURL)
    }

    /// Reads cached lock-screen candles for `symbol`, if present.
    public func cachedLockBars(symbol: String) throws(StorageError) -> CachedLockBarsRecord? {
        let normalized = (try? Contract.normalizeUSSymbol(symbol))
            ?? symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let envelope = try readJSON(LockBarsCacheEnvelope.self, at: lockBarsCacheFileURL) else {
            return nil
        }
        return envelope.records.first { $0.symbol == normalized }
    }

    // MARK: - Held-Option Bar Cache (`data/ledger/held-option-bars/`)

    /// Merges and records historical bars for a held option contract under `data/ledger/held-option-bars/`.
    ///
    /// Existing bars at matching timestamps are updated in place and sorted chronologically, surviving both option expiration and `Reset Keel`.
    @discardableResult
    public func recordHeldOptionBars(
        contract: Contract,
        interval: BarInterval,
        bars: [Bar],
        at now: Date
    ) throws(StorageError) -> HeldOptionBarSeries {
        guard contract.kind == .option else {
            throw .expectedOptionContract(contract.displayLabel)
        }
        let fileURL = try heldOptionBarsFileURL(contract: contract, interval: interval)
        let priorBars = (try readJSON(HeldOptionBarSeries.self, at: fileURL))?.bars ?? []
        var mergedByTimestamp: [Date: Bar] = [:]
        for bar in priorBars {
            mergedByTimestamp[bar.timestamp] = bar
        }
        for bar in bars {
            mergedByTimestamp[bar.timestamp] = bar
        }
        let series = try HeldOptionBarSeries(
            contract: contract,
            interval: interval,
            bars: Array(mergedByTimestamp.values),
            updatedAt: now
        )
        try writeJSON(series, to: fileURL)
        return series
    }

    /// Loads recorded bars for a held (or formerly held/expired) option contract and interval, if any.
    public func heldOptionBars(
        contract: Contract,
        interval: BarInterval
    ) throws(StorageError) -> HeldOptionBarSeries? {
        guard contract.kind == .option else {
            throw .expectedOptionContract(contract.displayLabel)
        }
        let fileURL = try heldOptionBarsFileURL(contract: contract, interval: interval)
        return try readJSON(HeldOptionBarSeries.self, at: fileURL)
    }

    /// Lists all recorded held-option bar series stored under `data/ledger/held-option-bars/`.
    public func allHeldOptionBarSeries() throws(StorageError) -> [HeldOptionBarSeries] {
        try assertInsideRoot(heldOptionBarsDirectory)
        let dirPath = heldOptionBarsDirectory.path(percentEncoded: false)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dirPath) else { return [] }
        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(
                at: heldOptionBarsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw .ioFailure(path: dirPath, detail: error.localizedDescription)
        }
        var results: [HeldOptionBarSeries] = []
        for entry in entries where entry.pathExtension == "json" {
            if let series = try readJSON(HeldOptionBarSeries.self, at: entry) {
                results.append(series)
            }
        }
        return results.sorted { $0.id < $1.id }
    }

    /// Removes recorded held-option bar files for `contract` (either one interval or all intervals).
    public func removeHeldOptionBars(
        contract: Contract,
        interval: BarInterval? = nil
    ) throws(StorageError) {
        guard contract.kind == .option else {
            throw .expectedOptionContract(contract.displayLabel)
        }
        if let interval {
            let fileURL = try heldOptionBarsFileURL(contract: contract, interval: interval)
            try removeFileIfExists(at: fileURL)
        } else {
            for candidate in BarInterval.allCases {
                let fileURL = try heldOptionBarsFileURL(contract: contract, interval: candidate)
                try removeFileIfExists(at: fileURL)
            }
        }
    }

    // MARK: - Internal Helpers

    private nonisolated func heldOptionBarsFileURL(
        contract: Contract,
        interval: BarInterval
    ) throws(StorageError) -> URL {
        let rawName = HeldOptionBarSeries.storageKey(for: contract, interval: interval)
        let sanitized = try Self.sanitizeFilenameComponent(rawName)
        return heldOptionBarsDirectory.appendingPathComponent("\(sanitized).json", isDirectory: false)
    }

    private static func sanitizeFilenameComponent(_ raw: String) throws(StorageError) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/") else {
            throw .invalidPathComponent(raw)
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        var output = ""
        output.reserveCapacity(trimmed.count)
        for scalar in trimmed.unicodeScalars {
            if allowed.contains(scalar) {
                output.unicodeScalars.append(scalar)
            } else {
                output.append("_")
            }
        }
        guard !output.isEmpty, output != ".", output != ".." else {
            throw .invalidPathComponent(raw)
        }
        return output
    }

    nonisolated func assertInsideRoot(_ url: URL) throws(StorageError) {
        let candidatePath = url.standardizedFileURL.path(percentEncoded: false)
        let rootPath = rootDirectory.path(percentEncoded: false)
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : (rootPath + "/")
        guard candidatePath == rootPath || candidatePath.hasPrefix(rootPrefix) else {
            throw .pathOutsideRoot(candidatePath)
        }

        let resolvedRootPath = try Self.canonicalResolvedPath(rootDirectory, reportedPath: rootPath)
        let resolvedRootPrefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : (resolvedRootPath + "/")
        let resolvedCandidatePath = try Self.canonicalResolvedPath(url, reportedPath: candidatePath)
        guard resolvedCandidatePath == resolvedRootPath || resolvedCandidatePath.hasPrefix(resolvedRootPrefix) else {
            throw .pathOutsideRoot(candidatePath)
        }
    }

    private static func canonicalResolvedPath(
        _ url: URL,
        reportedPath: String,
        depth: Int = 0
    ) throws(StorageError) -> String {
        guard depth <= 16 else {
            throw .pathOutsideRoot(reportedPath)
        }
        let standardized = url.standardizedFileURL
        let fm = FileManager.default
        var current = standardized
        var trailingComponents: [String] = []

        while true {
            let path = current.path(percentEncoded: false)
            if path == "/" || path.isEmpty {
                break
            }
            if let attrs = try? fm.attributesOfItem(atPath: path) {
                if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink,
                   let destination = try? fm.destinationOfSymbolicLink(atPath: path) {
                    let linkTarget: URL
                    if destination.hasPrefix("/") {
                        linkTarget = URL(fileURLWithPath: destination)
                    } else {
                        linkTarget = current.deletingLastPathComponent().appendingPathComponent(destination)
                    }
                    var combined = linkTarget.standardizedFileURL
                    for component in trailingComponents.reversed() {
                        combined.appendPathComponent(component, isDirectory: false)
                    }
                    return try canonicalResolvedPath(combined, reportedPath: reportedPath, depth: depth + 1)
                }
                break
            }
            trailingComponents.append(current.lastPathComponent)
            let parent = current.deletingLastPathComponent()
            if parent.path(percentEncoded: false) == path {
                break
            }
            current = parent
        }

        var resolved = current.resolvingSymlinksInPath().standardizedFileURL
        for component in trailingComponents.reversed() {
            resolved.appendPathComponent(component, isDirectory: false)
        }
        return resolved.standardizedFileURL.path(percentEncoded: false)
    }

    func writeDataAtomically(_ data: Data, to destinationURL: URL, onlyForOwner: Bool = false) throws(StorageError) {
        let writeToken = beginWriteScope()
        defer { endWriteScope(writeToken) }

        try assertInsideRoot(destinationURL)
        if let refusal = refusal(of: destinationURL) { throw refusal }
        guard !isLeftAlone(destinationURL) else {
            log.write(.data, "not-written", ["file": nameInLog(destinationURL), "why": "it is left alone"])
            return
        }
        let start = ContinuousClock.now
        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try assertInsideRoot(parentDir)
        let parentPath = parentDir.path(percentEncoded: false)
        let destinationPath = destinationURL.path(percentEncoded: false)
        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        } catch {
            log.write(.data, "not-written", ["file": nameInLog(destinationURL), "error": LogFields(error: error)])
            throw .ioFailure(path: parentPath, detail: error.localizedDescription)
        }

        let tempFilename = ".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp"
        let tempURL = parentDir.appendingPathComponent(tempFilename, isDirectory: false)
        try assertInsideRoot(tempURL)
        defer {
            let tempPath = tempURL.path(percentEncoded: false)
            if fm.fileExists(atPath: tempPath) {
                try? fm.removeItem(at: tempURL)
            }
        }

        do {
            let tempPath = tempURL.path(percentEncoded: false)
            if onlyForOwner {
                // Closed to others before a byte is in it.
                guard fm.createFile(atPath: tempPath, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                let handle = try FileHandle(forWritingTo: tempURL)
                defer { try? handle.close() }
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: tempURL, options: [])
            }
            let fd = Darwin.open(tempPath, O_RDONLY)
            if fd >= 0 {
                _ = Darwin.fsync(fd)
                _ = Darwin.close(fd)
            }
            if Darwin.rename(tempPath, destinationPath) != 0 {
                let code = errno
                let message = String(cString: strerror(code))
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: message])
            }
            log.write(.data, "written", [
                "file": nameInLog(destinationURL), "bytes": data.count, "took": start.duration(to: .now)
            ], atMostPerMinute: 5, per: nameInLog(destinationURL))
        } catch {
            log.write(.data, "not-written", ["file": nameInLog(destinationURL), "error": LogFields(error: error)])
            throw .ioFailure(path: destinationPath, detail: error.localizedDescription)
        }
    }

    /// The path from the folder of Keel on.
    nonisolated func nameInLog(_ url: URL) -> String {
        let root = rootDirectory.path(percentEncoded: false)
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)).trimmingCharacters(in: ["/"]) : url.lastPathComponent
    }

    // MARK: - A16 Sample-Day Isolation, Crash Staging Cleanup, & Graceful Quit Write Drain

    /// Resets `sample-day/` inside `rootDirectory` so every simulated start begins cleanly with canonical sample fills and notifications
    /// without touching `config/` or `data/` (`settings`, `lists`, `layouts`, `alerts`, `lock-symbols`; `PLAN.md` A16).
    public func resetSampleDayDirectory() throws(StorageError) {
        let token = beginWriteScope()
        defer { endWriteScope(token) }

        try assertInsideRoot(sampleDayDirectory)
        let fm = FileManager.default
        let path = sampleDayDirectory.path(percentEncoded: false)
        if fm.fileExists(atPath: path) {
            do {
                try fm.removeItem(at: sampleDayDirectory)
            } catch {
                throw .ioFailure(path: path, detail: error.localizedDescription)
            }
        }
        do {
            try fm.createDirectory(at: sampleDayDirectory, withIntermediateDirectories: true)
        } catch {
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
    }

    /// Removes any orphaned `.<filename>.<uuid>.tmp` staging files left behind if a previous process crashed in the middle of writing,
    /// leaving all committed JSON and JSONL files intact (`PLAN.md` A16).
    @discardableResult
    public func cleanupInterruptedWrites() throws(StorageError) -> Int {
        try assertInsideRoot(rootDirectory)
        let fm = FileManager.default
        let rootPath = rootDirectory.path(percentEncoded: false)
        guard fm.fileExists(atPath: rootPath) else { return 0 }
        guard let enumerator = fm.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return 0
        }
        var removed = 0
        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            guard name.hasPrefix("."), name.hasSuffix(".tmp") else { continue }
            try assertInsideRoot(fileURL)
            if (try? fm.removeItem(at: fileURL)) != nil {
                removed += 1
            }
        }
        return removed
    }

    /// Number of tracked write scopes currently in flight against this `DiskStore`.
    public nonisolated var pendingWriteCount: Int {
        writeTracker.withLock { $0.activeIds.count }
    }

    /// Marks the beginning of an asynchronous or synchronous write scope that graceful quit must wait for.
    public nonisolated func beginWriteScope() -> WriteScopeToken {
        writeTracker.withLock { state in
            let id = state.nextId
            state.nextId &+= 1
            state.activeIds.insert(id)
            return WriteScopeToken(id: id)
        }
    }

    /// Completes a tracked write scope started by `beginWriteScope()`, waking any quit waiters once the count reaches zero.
    public nonisolated func endWriteScope(_ token: WriteScopeToken) {
        let waiters: [CheckedContinuation<Void, Never>] = writeTracker.withLock { state in
            state.activeIds.remove(token.id)
            guard state.activeIds.isEmpty, !state.idleWaiters.isEmpty else {
                return []
            }
            let ready = Array(state.idleWaiters.values)
            state.idleWaiters.removeAll()
            return ready
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Executes `operation` inside a tracked write scope so graceful quit waits until `operation` finishes.
    public nonisolated func withTrackedWrite<T>(
        _ operation: () async throws -> T
    ) async rethrows -> T {
        let token = beginWriteScope()
        defer { endWriteScope(token) }
        return try await operation()
    }

    /// Launches `operation` in a `Task` whose tracked write scope is registered synchronously before returning,
    /// so `waitForPendingWrites()` sees it even if shutdown begins on the very next instruction (`A247`).
    @discardableResult
    public nonisolated func trackWrite(
        _ operation: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        let token = beginWriteScope()
        return Task {
            defer { endWriteScope(token) }
            await operation()
        }
    }

    /// Drains any actor-queued mutations on `DiskStore`.
    public func flush() {}

    /// Suspends without polling until all tracked write scopes and actor-queued writes on this `DiskStore` have completed,
    /// returning early if the waiting task is cancelled (e.g. when the 2-second graceful-quit cap elapses).
    public func waitForPendingWrites() async {
        while !Task.isCancelled {
            let waiterId: UInt64? = writeTracker.withLock { state in
                if state.activeIds.isEmpty {
                    return nil
                }
                let wid = state.nextWaiterId
                state.nextWaiterId &+= 1
                state.pendingWaiterRegistrations.insert(wid)
                return wid
            }
            if let waiterId {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                        let resumeNow = writeTracker.withLock { state -> Bool in
                            guard state.pendingWaiterRegistrations.remove(waiterId) != nil,
                                  !Task.isCancelled,
                                  !state.activeIds.isEmpty else {
                                return true
                            }
                            state.idleWaiters[waiterId] = continuation
                            return false
                        }
                        if resumeNow {
                            continuation.resume()
                        }
                    }
                } onCancel: {
                    let cancelledCont: CheckedContinuation<Void, Never>? = writeTracker.withLock { state in
                        if state.pendingWaiterRegistrations.remove(waiterId) != nil {
                            return nil
                        }
                        return state.idleWaiters.removeValue(forKey: waiterId)
                    }
                    cancelledCont?.resume()
                }
            }
            if Task.isCancelled {
                return
            }
            flush()
            if Task.isCancelled || writeTracker.withLock({ $0.activeIds.isEmpty }) {
                return
            }
        }
    }

    private static let fractionalISOStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSecondISOStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    private static func formatISO8601Milliseconds(_ date: Date) -> String {
        date.formatted(fractionalISOStyle)
    }

    /// Checks whether a file or directory exists at `url` off the main thread (`A138`).
    public func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Removes `url` if present off the main thread, serialized on `DiskStore` (`A138`).
    public func removeItemIfPresent(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Schedules removal of `url` on `DiskStore`, registering the tracked write scope synchronously so
    /// `waitForPendingWrites()` and subsequent `DiskStore` operations observe it without a race (`A138`).
    @discardableResult
    public nonisolated func scheduleRemoveItemIfPresent(at url: URL) -> Task<Void, Never> {
        let token = beginWriteScope()
        return Task {
            defer { endWriteScope(token) }
            await self.removeItemIfPresent(at: url)
        }
    }

    /// Atomically writes `data` to `url` with `0o600` permissions from the first byte, serialized on `DiskStore` (`A138`, `A233`).
    public func writeProtectedData(_ data: Data, to url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return false
        }
        // Nobody else who uses this Mac reads the account numbers, not even while the file is being written.
        let tempURL = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp", isDirectory: false)
        let tempPath = tempURL.path(percentEncoded: false)
        let destinationPath = url.path(percentEncoded: false)
        let descriptor = Darwin.open(tempPath, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        var problem: Int32 = 0
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            var remaining = rawBuffer.count
            while remaining > 0 {
                let written = Darwin.write(descriptor, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    problem = errno
                    return
                }
                if written == 0 {
                    problem = ENOSPC
                    return
                }
                offset += written
                remaining -= written
            }
        }
        if problem == 0, Darwin.fsync(descriptor) != 0 {
            problem = errno
        }
        if Darwin.close(descriptor) != 0, problem == 0 {
            problem = errno
        }
        if problem == 0, Darwin.rename(tempPath, destinationPath) != 0 {
            problem = errno
        }
        guard problem == 0 else {
            Darwin.unlink(tempPath)
            return false
        }
        return true
    }

    internal static func makeJSONEncoder(prettyPrinted: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        var formatting: JSONEncoder.OutputFormatting = [.sortedKeys]
        if prettyPrinted {
            formatting.insert(.prettyPrinted)
        }
        encoder.outputFormatting = formatting
        encoder.dateEncodingStrategy = .custom { date, nestedEncoder in
            var container = nestedEncoder.singleValueContainer()
            try container.encode(Self.formatISO8601Milliseconds(date))
        }
        return encoder
    }

    internal static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { nestedDecoder in
            let container = try nestedDecoder.singleValueContainer()
            if let stringValue = try? container.decode(String.self) {
                if let parsed = try? Self.fractionalISOStyle.parse(stringValue) {
                    return parsed
                }
                if let parsed = try? Self.wholeSecondISOStyle.parse(stringValue) {
                    return parsed
                }
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 timestamp '\(stringValue)'."
                )
            }
            if let seconds = try? container.decode(Double.self), seconds.isFinite {
                return Date(timeIntervalSince1970: seconds)
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected ISO-8601 timestamp string or epoch seconds."
            )
        }
        return decoder
    }
}

/// `data/alerts.json` since `A49`. Before it was the list of the alerts alone. Version 3 has the same contents as 2: the app of before the
/// two markets knows only 2 and leaves a newer file alone (`A74`).
private struct AlertsFile: Sendable, Codable {
    static let version = 3
    var schemaVersion = AlertsFile.version
    var alerts: [KeptAlert]
}

/// An alert, and the account it belongs to when it is one on a position or on a figure of the account.
struct KeptAlert: Sendable, Codable {
    let account: AccountNumber?
    let rule: AlertRule

    /// `nil` for one of before `A49` whose account nobody knows yet.
    var personAlert: PersonAlert? {
        rule.belongsToAccount && account == nil ? nil : PersonAlert(rule, account: rule.belongsToAccount ? account : nil)
    }
}
