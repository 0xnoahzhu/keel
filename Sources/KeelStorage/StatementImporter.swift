import Foundation
import KeelDomain

/// Detected IB statement file syntax.
public enum StatementFormat: String, Sendable, Hashable, Codable, CaseIterable {
    case flexXML = "xml"
    case csv = "csv"
}

/// Policy controlling how `StatementImporter` handles out-of-scope rows (e.g. FX `CASH` conversions, futures, non-USD rows) inside an IB statement.
public enum OutOfScopeImportPolicy: String, Sendable, Hashable, Codable, CaseIterable {
    /// Skips out-of-scope rows (preventing them from entering `OrderLedger`) and records them in `StatementImportResult.skippedRows`.
    case skipAndRecord
    /// Aborts the entire import by throwing `StorageError` on the first out-of-scope trade row.
    case rejectStrict
}

/// Diagnostic record for a non-imported trade row encountered in a Flex XML or CSV statement.
public struct StatementSkippedRow: Sendable, Hashable, Codable {
    public let rowNumber: Int
    public let symbol: String
    public let reason: String

    public init(rowNumber: Int, symbol: String, reason: String) {
        self.rowNumber = rowNumber
        self.symbol = symbol
        self.reason = reason
    }
}

/// Parsed output from `StatementImporter` before or after merging into `OrderLedger`.
public struct StatementParseResult: Sendable, Hashable, Codable {
    public let format: StatementFormat
    public let detectedAccountId: String?
    public let executions: [OrderExecution]
    public let skippedSummaryRowCount: Int
    public let skippedRows: [StatementSkippedRow]

    public init(
        format: StatementFormat,
        detectedAccountId: String?,
        executions: [OrderExecution],
        skippedSummaryRowCount: Int,
        skippedRows: [StatementSkippedRow]
    ) {
        self.format = format
        self.detectedAccountId = detectedAccountId
        self.executions = executions
        self.skippedSummaryRowCount = skippedSummaryRowCount
        self.skippedRows = skippedRows
    }
}

/// End-to-end result of parsing an IB Flex XML or CSV statement and merging its fills into `OrderLedger`.
public struct StatementImportResult: Sendable, Hashable, Codable {
    public let parseResult: StatementParseResult
    public let mergeReport: LedgerStatementMergeReport

    public init(parseResult: StatementParseResult, mergeReport: LedgerStatementMergeReport) {
        self.parseResult = parseResult
        self.mergeReport = mergeReport
    }

    public var importedCount: Int { mergeReport.importedCount }
    public var deduplicatedCount: Int { mergeReport.deduplicatedCount }
    public var upgradedFromLocalRecordCount: Int { mergeReport.upgradedFromLocalRecordCount }
    public var coveredTradeDates: [TradeDate] { mergeReport.coveredTradeDates }
}

/// Clean-room parser and `OrderLedger` importer for IB Flex Query XML, IB Flex Query CSV, and IB Activity Statement CSV files (`FEATURE-SPEC.md` §2, §9.3).
///
/// - Enforces Keel's US stocks, ETFs, and listed options (`USD`) scope (`RULES.md` Rule 4).
/// - Normalizes share-class tickers (`BRK.B` -> `BRK B`) and both explicit Flex option fields and 21-char OCC option symbols (`TSLA  261218P00340000`).
/// - Parses IB Eastern (`America/New_York`) timestamps (`20261202;201400`, `2026-12-02, 20:14:00`, ISO-8601) so post-`8:00 PM` ET fills roll to the next `TradeDate`.
/// - Stamps every imported execution with `DataSourceTag.ibStatement` (`"IB statement"`) and deduplicates cleanly on `OrderLedger`.
public enum StatementImporter {

    // MARK: - High-Level Parse & Import API

    /// Auto-detects Flex XML vs CSV from `text`, parses US stock/ETF/option executions, and merges them into `ledger`.
    @discardableResult
    public static func importStatement(
        _ text: String,
        into ledger: OrderLedger,
        outOfScopePolicy: OutOfScopeImportPolicy = .skipAndRecord
    ) async throws(StorageError) -> StatementImportResult {
        let parsed = try parse(
            text,
            defaultAccountId: ledger.accountId,
            filterAccountId: ledger.accountId,
            outOfScopePolicy: outOfScopePolicy
        )
        let mergeReport = try await ledger.mergeStatementExecutions(parsed.executions)
        return StatementImportResult(parseResult: parsed, mergeReport: mergeReport)
    }

    /// Reads an IB Flex XML or CSV file from `fileURL`, parses its executions, and merges them into `ledger`.
    @discardableResult
    public static func importStatementFile(
        at fileURL: URL,
        into ledger: OrderLedger,
        outOfScopePolicy: OutOfScopeImportPolicy = .skipAndRecord
    ) async throws(StorageError) -> StatementImportResult {
        let path = fileURL.path(percentEncoded: false)
        let text: String
        do {
            text = try String(contentsOf: fileURL, encoding: .utf8)
        } catch {
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
        return try await importStatement(text, into: ledger, outOfScopePolicy: outOfScopePolicy)
    }

    /// Auto-detects Flex XML vs CSV and parses `OrderExecution`s stamped with `DataSourceTag.ibStatement`.
    public static func parse(
        _ text: String,
        defaultAccountId: String = AccountFigures.defaultMockAccountId,
        filterAccountId: String? = nil,
        outOfScopePolicy: OutOfScopeImportPolicy = .skipAndRecord
    ) throws(StorageError) -> StatementParseResult {
        let trimmed = stripBOM(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .statementParseFailed("Statement content is empty.")
        }
        if trimmed.hasPrefix("<") {
            return try parseFlexXML(
                trimmed,
                defaultAccountId: defaultAccountId,
                filterAccountId: filterAccountId,
                outOfScopePolicy: outOfScopePolicy
            )
        }
        return try parseCSV(
            trimmed,
            defaultAccountId: defaultAccountId,
            filterAccountId: filterAccountId,
            outOfScopePolicy: outOfScopePolicy
        )
    }

    // MARK: - IB Flex XML Parser

    public static func parseFlexXML(
        _ xmlText: String,
        defaultAccountId: String = AccountFigures.defaultMockAccountId,
        filterAccountId: String? = nil,
        outOfScopePolicy: OutOfScopeImportPolicy = .skipAndRecord
    ) throws(StorageError) -> StatementParseResult {
        let cleanedXML = stripBOM(xmlText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let xmlData = cleanedXML.data(using: .utf8) else {
            throw .statementParseFailed("Invalid UTF-8 in Flex XML.")
        }
        let collector = FlexXMLCollector()
        let parser = XMLParser(data: xmlData)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = collector
        let ok = parser.parse()
        if !ok {
            let detail = collector.parseErrorMessage
                ?? parser.parserError?.localizedDescription
                ?? "Malformed XML document."
            throw .statementParseFailed(detail)
        }
        guard collector.sawFlexOrTradeRoot else {
            throw .statementParseFailed("XML document contains no IB FlexQueryResponse, FlexStatement, or Trade elements.")
        }

        return try buildExecutions(
            fromRawRows: collector.rawTradeRows,
            format: .flexXML,
            detectedAccountId: collector.statementAccountId,
            defaultAccountId: defaultAccountId,
            filterAccountId: filterAccountId,
            outOfScopePolicy: outOfScopePolicy
        )
    }

    // MARK: - IB Flex CSV & IB Activity Statement CSV Parser

    public static func parseCSV(
        _ csvText: String,
        defaultAccountId: String = AccountFigures.defaultMockAccountId,
        filterAccountId: String? = nil,
        outOfScopePolicy: OutOfScopeImportPolicy = .skipAndRecord
    ) throws(StorageError) -> StatementParseResult {
        let rows = parseRFC4180Rows(stripBOM(csvText))
        let nonEmptyRows = rows.filter { row in
            row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        guard !nonEmptyRows.isEmpty else {
            throw .statementParseFailed("CSV content contains no rows.")
        }

        var detectedAccountId: String?
        var currentSectionAccountId: String?
        var extractedRawRows: [(rowNumber: Int, fields: [String: String])] = []
        var activeFlatHeader: [String]?
        var activeTradesSectionHeader: [String]?
        var sawRecognizedHeader = false

        func stampScopedAccount(_ dict: inout [String: String]) {
            if dict["accountid"] == nil,
               dict["clientaccountid"] == nil,
               dict["account"] == nil,
               let scoped = currentSectionAccountId {
                dict["accountid"] = scoped
            }
        }

        for (idx, rawCells) in nonEmptyRows.enumerated() {
            let rowNumber = idx + 1
            let cells = rawCells.map { Self.stripBOM($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let first = cells.first else { continue }
            let firstLower = first.lowercased()

            // IB Multi-section Flex CSV envelope markers (`BOF`, `EOF`, `BOA`, `EOA`, `BOS`, `EOS`).
            if ["bof", "eof", "boa", "eoa", "bos", "eos"].contains(firstLower) {
                if firstLower == "boa", cells.count >= 2, !cells[1].isEmpty {
                    currentSectionAccountId = cells[1]
                    if detectedAccountId == nil {
                        detectedAccountId = cells[1]
                    }
                } else if firstLower == "eoa" {
                    currentSectionAccountId = nil
                }
                activeFlatHeader = nil
                continue
            }

            // Standard IB Activity Statement CSV (`Account Information,Data,Account,DU0000000` and `Trades,Header,...` / `Trades,Data,...`).
            if cells.count >= 4,
               (firstLower == "account information" || firstLower == "statement"),
               cells[1].lowercased() == "data",
               cells[2].lowercased() == "account",
               !cells[3].isEmpty {
                currentSectionAccountId = cells[3]
                if detectedAccountId == nil {
                    detectedAccountId = cells[3]
                }
                continue
            }

            if firstLower == "trades" && cells.count >= 3 {
                let recordKind = cells[1].lowercased()
                if recordKind == "header" {
                    activeTradesSectionHeader = Array(cells.dropFirst(2)).map(Self.normalizeFieldKey)
                    sawRecognizedHeader = true
                    continue
                }
                if recordKind == "data", let header = activeTradesSectionHeader {
                    let payload = Array(cells.dropFirst(2))
                    var dict: [String: String] = [:]
                    for (colIndex, key) in header.enumerated() where colIndex < payload.count && !key.isEmpty {
                        dict[key] = payload[colIndex]
                    }
                    stampScopedAccount(&dict)
                    // In IB Activity CSV, `DataDiscriminator` is `"Order"` / `"Trade"` vs `"SubTotal"` / `"Total"` / `"ClosedLot"`.
                    if let disc = dict["datadiscriminator"]?.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: " ", with: ""),
                       ["subtotal", "total", "closedlot", "washsale"].contains(disc) {
                        dict["levelofdetail"] = "SUMMARY"
                    }
                    extractedRawRows.append((rowNumber: rowNumber, fields: dict))
                    continue
                }
                if recordKind == "subtotal" || recordKind == "total" || recordKind == "notes" {
                    continue
                }
            }

            // Other non-trade sections in multi-section IB Activity CSV (e.g., `Dividends,Data,...`, `Open Positions,Header,...`).
            if cells.count >= 2, ["header", "data", "subtotal", "total", "notes"].contains(cells[1].lowercased()), firstLower != "trades" {
                continue
            }

            // Flat Flex Query CSV header detection (first row or section header containing `symbol` + price/quantity columns).
            let normalizedCandidateKeys = cells.map(Self.normalizeFieldKey)
            if Self.looksLikeTradeHeaderRow(normalizedCandidateKeys) {
                activeFlatHeader = normalizedCandidateKeys
                sawRecognizedHeader = true
                continue
            }

            if let header = activeFlatHeader {
                var dict: [String: String] = [:]
                for (colIndex, key) in header.enumerated() where colIndex < cells.count && !key.isEmpty {
                    dict[key] = cells[colIndex]
                }
                stampScopedAccount(&dict)
                extractedRawRows.append((rowNumber: rowNumber, fields: dict))
            }
        }

        guard sawRecognizedHeader else {
            throw .statementParseFailed("CSV does not contain a recognized IB Flex Query or IB Activity Statement Trades header.")
        }

        return try buildExecutions(
            fromRawRows: extractedRawRows,
            format: .csv,
            detectedAccountId: detectedAccountId,
            defaultAccountId: defaultAccountId,
            filterAccountId: filterAccountId,
            outOfScopePolicy: outOfScopePolicy
        )
    }

    // MARK: - Normalized Row -> `OrderExecution` Conversion

    private static func buildExecutions(
        fromRawRows rawRows: [(rowNumber: Int, fields: [String: String])],
        format: StatementFormat,
        detectedAccountId: String?,
        defaultAccountId: String,
        filterAccountId: String?,
        outOfScopePolicy: OutOfScopeImportPolicy
    ) throws(StorageError) -> StatementParseResult {
        var executions: [OrderExecution] = []
        var skippedSummaryCount = 0
        var skippedRows: [StatementSkippedRow] = []
        var syntheticOccurrenceCounts: [String: Int] = [:]

        let normalizedFilterAccount: String?
        if let filterAccountId {
            do {
                normalizedFilterAccount = try AccountMode.validateAccountId(filterAccountId)
            } catch {
                throw .invalidAccountId(filterAccountId)
            }
        } else {
            normalizedFilterAccount = nil
        }

        for entry in rawRows {
            let f = entry.fields
            // 1. Skip summary / subtotal / closed-lot / wash-sale / order-aggregate rows in multi-level Flex exports.
            if let lod = Self.firstValue(in: f, keys: ["levelofdetail", "datadiscriminator"])?.lowercased() {
                let compactLod = lod
                    .replacingOccurrences(of: "_", with: "")
                    .replacingOccurrences(of: " ", with: "")
                if ["summary", "symbolsummary", "assetsummary", "subtotal", "total", "closedlot", "washsale"].contains(compactLod) {
                    skippedSummaryCount += 1
                    continue
                }
                // Note: In IB Activity Statement CSV, `DataDiscriminator` is `"Order"` or `"Execution"` or `"Trade"` for actual trade rows;
                // in Flex XML/CSV, `levelOfDetail="ORDER"` is an order rollup when `levelOfDetail="EXECUTION"` rows also exist.
                if format == .flexXML && compactLod == "order" {
                    skippedSummaryCount += 1
                    continue
                }
                if format == .csv && f["levelofdetail"]?.lowercased() == "order" {
                    skippedSummaryCount += 1
                    continue
                }
            }

            // 2. Account ID check.
            let rawAccount = Self.firstValue(in: f, keys: ["accountid", "clientaccountid", "account"])
                ?? detectedAccountId
                ?? defaultAccountId
            let validatedAccount: String
            do {
                validatedAccount = try AccountMode.validateAccountId(rawAccount)
            } catch {
                throw .invalidAccountId(rawAccount)
            }
            if let normalizedFilterAccount, validatedAccount != normalizedFilterAccount {
                skippedRows.append(
                    StatementSkippedRow(
                        rowNumber: entry.rowNumber,
                        symbol: Self.firstValue(in: f, keys: ["symbol"]) ?? "",
                        reason: "Row belongs to account \(AccountMode.redactAccountId(validatedAccount))."
                    )
                )
                continue
            }

            // 3. Asset scope & contract construction (US stocks, ETFs, and listed options in USD only).
            let rawSymbol = Self.firstValue(in: f, keys: ["symbol", "tickersymbol"]) ?? ""
            if let commCurrency = Self.firstValue(in: f, keys: ["ibcommissioncurrency", "commissioncurrency"])?.uppercased(),
               commCurrency != "USD" {
                let err = DomainScopeError.unsupportedCurrency(commCurrency)
                if outOfScopePolicy == .rejectStrict {
                    throw .validationFailed("Row \(entry.rowNumber) (\(rawSymbol)): \(err.description)")
                }
                skippedRows.append(StatementSkippedRow(rowNumber: entry.rowNumber, symbol: rawSymbol, reason: err.description))
                continue
            }

            let rawCodes = Self.firstValue(in: f, keys: ["notes", "code", "codes", "open/closeindicator", "opencloseindicator"]) ?? ""
            let codeTokens = Set(
                rawCodes
                    .uppercased()
                    .split { $0 == ";" || $0 == "," || $0.isWhitespace }
                    .map(String.init)
            )
            let rawSideField = Self.firstValue(in: f, keys: ["buysell", "buy/sell", "side"])
            let upperSideField = rawSideField?.uppercased() ?? ""
            if codeTokens.contains("CA") || upperSideField.contains("(CA.)") || upperSideField.contains("(CA)") {
                let reason = "Cancelled/busted execution reversal ('\(rawSideField ?? rawCodes)') is excluded from live fill history."
                if outOfScopePolicy == .rejectStrict {
                    throw .validationFailed("Row \(entry.rowNumber) (\(rawSymbol)): \(reason)")
                }
                skippedRows.append(StatementSkippedRow(rowNumber: entry.rowNumber, symbol: rawSymbol, reason: reason))
                continue
            }

            let contractResult = parseContract(from: f)
            let contract: Contract
            switch contractResult {
            case .success(let parsedContract):
                contract = parsedContract
            case .failure(let scopeError):
                if outOfScopePolicy == .rejectStrict {
                    throw .validationFailed("Row \(entry.rowNumber) (\(rawSymbol)): \(scopeError.description)")
                }
                skippedRows.append(
                    StatementSkippedRow(
                        rowNumber: entry.rowNumber,
                        symbol: rawSymbol,
                        reason: scopeError.description
                    )
                )
                continue
            }

            // 4. Side & Quantity (`quantity` on SELL rows in IB Flex/Activity statements is often negative, e.g. `-50`).
            guard let rawQtyText = Self.firstValue(in: f, keys: ["quantity", "qty", "shares"]),
                  let parsedQtyDouble = Self.parseNumber(rawQtyText) else {
                throw .statementParseFailed("Row \(entry.rowNumber) (\(contract.displayLabel)): missing or invalid quantity.")
            }
            guard abs(parsedQtyDouble) < Double(Int.max / 2) else {
                throw .statementParseFailed("Row \(entry.rowNumber) (\(contract.displayLabel)): quantity '\(rawQtyText)' is out of range.")
            }
            let roundedQtyDouble = parsedQtyDouble.rounded()
            guard abs(parsedQtyDouble - roundedQtyDouble) < 1e-6,
                  Int(roundedQtyDouble) != 0 else {
                // Fractional shares are out of scope (`RULES.md` Rule 4, `IB-INTERFACES.md` §6).
                let reason = "Fractional or zero quantity '\(rawQtyText)' is outside Keel's whole-unit US scope."
                if outOfScopePolicy == .rejectStrict {
                    throw .validationFailed("Row \(entry.rowNumber): \(reason)")
                }
                skippedRows.append(StatementSkippedRow(rowNumber: entry.rowNumber, symbol: contract.symbol, reason: reason))
                continue
            }
            let roundedSignedQty = Int(roundedQtyDouble)

            let side: OrderSide
            if let rawSide = rawSideField {
                guard let parsedSide = OrderSide(executionCode: rawSide) else {
                    throw .statementParseFailed("Row \(entry.rowNumber): unrecognized side '\(rawSide)'.")
                }
                if parsedSide == .buy && roundedSignedQty < 0 {
                    throw .statementParseFailed("Row \(entry.rowNumber): BUY row carries contradictory negative quantity '\(rawQtyText)'.")
                }
                side = parsedSide
            } else {
                side = (roundedSignedQty >= 0) ? .buy : .sell
            }
            let absQuantity = abs(roundedSignedQty)

            // 5. Price.
            guard let rawPriceText = Self.firstValue(in: f, keys: ["tradeprice", "t.price", "tprice", "price"]),
                  let price = Self.parseNumber(rawPriceText),
                  price > 0 else {
                throw .statementParseFailed("Row \(entry.rowNumber) (\(contract.displayLabel)): missing or invalid trade price.")
            }

            // 6. Eastern timestamp (`America/New_York`).
            let timestamp = try parseStatementTimestamp(from: f, rowNumber: entry.rowNumber)

            // 7. Commission (IB Flex reports fee expenses as negative numbers such as `-2.40`; preserve sub-cent Decimal fees up to 6 places so partial fills sum accurately without binary64 drift).
            let commission: Double? = {
                guard let rawComm = Self.firstValue(in: f, keys: ["ibcommission", "comm/fee", "commfee", "commission", "commissionandtax"]),
                      !rawComm.isEmpty,
                      let parsedDec = Self.parseDecimal(rawComm) else {
                    return nil
                }
                let absDec = parsedDec < .zero ? -parsedDec : parsedDec
                return OrderLedger.roundDecimal(absDec, scale: 6)
            }()

            // 8. Realized P&L & Codes (`O` = opening, `C` = closing, `L`/`LIQ` = IB liquidation).
            let isOpeningOnly = codeTokens.contains("O") && !codeTokens.contains("C")
            let isLiquidation = codeTokens.contains("L") || codeTokens.contains("LIQ")

            let realizedPnL: Double? = {
                guard let rawRealized = Self.firstValue(
                    in: f,
                    keys: ["fifopnlrealized", "realizedp/l", "realizedpl", "realizedpnl"]
                ),
                !rawRealized.isEmpty,
                let parsedDec = Self.parseDecimal(rawRealized),
                let parsedDouble = Self.parseNumber(rawRealized) else {
                    return nil
                }
                if isOpeningOnly && abs(parsedDouble) < 1e-9 {
                    return nil
                }
                return OrderLedger.roundCentsToDouble(parsedDec)
            }()

            // 9. Venue, Order ID, and Execution ID (with deterministic 1-based occurrence key when Activity CSV omits `IBExecID`).
            let rawVenue = Self.firstValue(in: f, keys: ["exchange", "listingexchange", "venue"]) ?? "SMART"
            let venue = rawVenue.isEmpty ? "SMART" : rawVenue.uppercased()
            let orderId = Self.firstValue(in: f, keys: ["iborderid", "orderid", "origorderid"])
                .flatMap { Int($0) } ?? 0

            let explicitExecId = Self.firstValue(
                in: f,
                keys: ["ibexecid", "execid", "tradeid", "transactionid"]
            )
            let resolvedExecId: String
            if let explicitExecId, !explicitExecId.isEmpty {
                resolvedExecId = explicitExecId
            } else {
                let priceKey = String(format: "%.4f", price)
                let epochMillis = Int64((timestamp.timeIntervalSince1970 * 1_000.0).rounded())
                let baseFingerprint = "\(validatedAccount)|\(contract.id)|\(side.rawValue)|\(absQuantity)|\(priceKey)|\(epochMillis)"
                let occurrence = (syntheticOccurrenceCounts[baseFingerprint] ?? 0) + 1
                syntheticOccurrenceCounts[baseFingerprint] = occurrence
                resolvedExecId = "stmt-\(baseFingerprint)#\(occurrence)"
            }

            let session = OrderLedger.session(for: contract, at: timestamp).rawValue
            let execution: OrderExecution
            do {
                execution = try OrderExecution(
                    id: resolvedExecId,
                    execId: resolvedExecId,
                    orderId: orderId,
                    clientId: 0,
                    accountId: validatedAccount,
                    contract: contract,
                    side: side,
                    quantity: absQuantity,
                    price: price,
                    venue: venue,
                    timestamp: timestamp,
                    session: session,
                    commission: commission,
                    realizedPnL: realizedPnL,
                    isLiquidation: isLiquidation,
                    pendingPriceRevision: false,
                    source: .ibStatement
                )
            } catch {
                if outOfScopePolicy == .rejectStrict {
                    throw .validationFailed("Row \(entry.rowNumber): \(error.description)")
                }
                skippedRows.append(
                    StatementSkippedRow(rowNumber: entry.rowNumber, symbol: contract.symbol, reason: error.description)
                )
                continue
            }
            executions.append(execution)
        }

        return StatementParseResult(
            format: format,
            detectedAccountId: detectedAccountId,
            executions: executions,
            skippedSummaryRowCount: skippedSummaryCount,
            skippedRows: skippedRows
        )
    }

    // MARK: - Contract & OCC Option Parsing

    private static func parseContract(from fields: [String: String]) -> Result<Contract, DomainScopeError> {
        let rawCurrency = (Self.firstValue(in: fields, keys: ["currency", "currencyprimary"]) ?? "USD")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard rawCurrency == "USD" else {
            return .failure(.unsupportedCurrency(rawCurrency))
        }

        let rawAsset = (Self.firstValue(in: fields, keys: ["assetcategory", "assetclass", "sectype"]) ?? "STK")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let secType: String
        switch rawAsset {
        case "STK", "STOCKS", "EQUITY":
            secType = "STK"
        case "ETF", "ETFS":
            secType = "ETF"
        case "OPT", "OPTIONS", "EQUITY AND INDEX OPTIONS":
            secType = "OPT"
        default:
            return .failure(.unsupportedAssetClass(rawAsset))
        }

        let subCategory = Self.firstValue(in: fields, keys: ["subcategory", "stocktype"])
        let conId = Self.firstValue(in: fields, keys: ["conid", "contractid"]).flatMap { Int($0) }
        let description = Self.firstValue(in: fields, keys: ["description"])
        let rawExchange = Self.firstValue(in: fields, keys: ["exchange"])
        let rawPrimaryExchange = Self.firstValue(in: fields, keys: ["listingexchange", "primaryexchange"])
        let rawSymbol = Self.firstValue(in: fields, keys: ["symbol", "tickersymbol"]) ?? ""

        if secType == "OPT" {
            let explicitUnderlying = Self.firstValue(in: fields, keys: ["underlyingsymbol", "underlying"])
            let explicitExpiry = Self.firstValue(in: fields, keys: ["expiry", "lasttradedate", "expiration"])
                .map { $0.replacingOccurrences(of: "-", with: "") }
            let explicitStrike = Self.firstValue(in: fields, keys: ["strike"]).flatMap(Self.parseNumber)
            let explicitRight = Self.firstValue(in: fields, keys: ["putcall", "put/call", "right"])
            let explicitMult = Self.firstValue(in: fields, keys: ["multiplier"])

            if let underlying = explicitUnderlying, !underlying.isEmpty,
               let expiry = explicitExpiry, !expiry.isEmpty,
               let strike = explicitStrike,
               let right = explicitRight, !right.isEmpty {
                do {
                    let c = try Contract.fromIB(
                        conId: conId,
                        symbol: underlying,
                        secType: "OPT",
                        name: description,
                        currency: rawCurrency,
                        exchange: rawExchange ?? "SMART",
                        primaryExchange: rawPrimaryExchange,
                        lastTradeDateOrContractMonth: expiry,
                        strike: strike,
                        right: right,
                        multiplier: explicitMult
                    )
                    return .success(c)
                } catch {
                    return .failure(error)
                }
            }

            // Fallback: parse OCC option symbol (`"TSLA  261218P00340000"` or `"TSLA 18DEC26 340 P"`).
            if let occ = parseOptionSymbolText(rawSymbol) {
                do {
                    let c = try Contract.fromIB(
                        conId: conId,
                        symbol: explicitUnderlying ?? occ.underlying,
                        secType: "OPT",
                        name: description,
                        currency: rawCurrency,
                        exchange: rawExchange ?? "SMART",
                        primaryExchange: rawPrimaryExchange,
                        lastTradeDateOrContractMonth: explicitExpiry ?? occ.expiryYYYYMMDD,
                        strike: explicitStrike ?? occ.strike,
                        right: explicitRight ?? occ.right,
                        multiplier: explicitMult
                    )
                    return .success(c)
                } catch {
                    return .failure(error)
                }
            }

            // Last-chance explicit fields using `symbol` as underlying when `underlyingSymbol` was omitted.
            if let expiry = explicitExpiry, let strike = explicitStrike, let right = explicitRight {
                do {
                    let c = try Contract.fromIB(
                        conId: conId,
                        symbol: rawSymbol,
                        secType: "OPT",
                        name: description,
                        currency: rawCurrency,
                        exchange: rawExchange ?? "SMART",
                        primaryExchange: rawPrimaryExchange,
                        lastTradeDateOrContractMonth: expiry,
                        strike: strike,
                        right: right,
                        multiplier: explicitMult
                    )
                    return .success(c)
                } catch {
                    return .failure(error)
                }
            }
            return .failure(.invalidOptionSpecification("Cannot parse option contract from symbol '\(rawSymbol)'."))
        }

        do {
            let c = try Contract.fromIB(
                conId: conId,
                symbol: rawSymbol,
                secType: secType,
                stockType: subCategory,
                name: description,
                currency: rawCurrency,
                exchange: rawExchange ?? "SMART",
                primaryExchange: rawPrimaryExchange
            )
            return .success(c)
        } catch {
            return .failure(error)
        }
    }

    private struct ParsedOptionSymbol {
        let underlying: String
        let expiryYYYYMMDD: String
        let right: String
        let strike: Double
    }

    /// Parses OCC (`"TSLA  261218P00340000"`, `"BRK B 261218C00450000"`) and IB Activity Statement (`"TSLA 18DEC26 340 P"`, `"TSLA Dec 18 2026 340 P"`) option descriptions.
    private static func parseOptionSymbolText(_ raw: String) -> ParsedOptionSymbol? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return nil }

        // Pattern 1: OCC 21-char / compact tail `<ROOT><spaces?><YYMMDD><C|P><8-digit strike * 1000>`.
        // Slice the 15-character tail BEFORE collapsing spaces so share-class roots like `"BRK B 261218C00450000"` keep `"BRK B"`.
        if trimmed.count >= 16 {
            let tail = String(trimmed.suffix(15))
            let rawRoot = String(trimmed.dropLast(15)).trimmingCharacters(in: .whitespaces)
            let yyMMdd = String(tail.prefix(6))
            let rightChar = String(tail.dropFirst(6).prefix(1))
            let strikeDigits = String(tail.suffix(8))
            if !tail.contains(" "),
               !rawRoot.isEmpty,
               yyMMdd.allSatisfy(\.isNumber),
               (rightChar == "C" || rightChar == "P"),
               strikeDigits.allSatisfy(\.isNumber),
               let strikeMillis = Int(strikeDigits),
               strikeMillis > 0 {
                return ParsedOptionSymbol(
                    underlying: rawRoot,
                    expiryYYYYMMDD: "20" + yyMMdd,
                    right: rightChar,
                    strike: Double(strikeMillis) / 1_000.0
                )
            }
        }

        // Pattern 2: IB Activity CSV single-token date format (`"TSLA 18DEC26 340 P"` or `"BRK B 18DEC26 450 C"`).
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.count >= 4 {
            let rightToken = tokens[tokens.count - 1]
            let strikeToken = tokens[tokens.count - 2]
            let dateToken = tokens[tokens.count - 3]
            let rootTokens = tokens.dropLast(3)
            if (rightToken == "C" || rightToken == "P" || rightToken == "CALL" || rightToken == "PUT"),
               let strike = Double(strikeToken),
               let expiry = parseDDMMMYY(dateToken) {
                return ParsedOptionSymbol(
                    underlying: rootTokens.joined(separator: " "),
                    expiryYYYYMMDD: expiry,
                    right: String(rightToken.prefix(1)),
                    strike: strike
                )
            }
        }

        // Pattern 3: IB Activity CSV 3-token date format (`"TSLA Dec 18 2026 340 P"`, `"TSLA Dec 18 2026 340 Put"`, `"BRK B 18 Dec 2026 450 Call"`).
        if tokens.count >= 6 {
            let rightToken = tokens[tokens.count - 1]
            let strikeToken = tokens[tokens.count - 2]
            let d1 = tokens[tokens.count - 5].replacingOccurrences(of: ",", with: "")
            let d2 = tokens[tokens.count - 4].replacingOccurrences(of: ",", with: "")
            let d3 = tokens[tokens.count - 3].replacingOccurrences(of: ",", with: "")
            let rootTokens = tokens.dropLast(5)
            if !rootTokens.isEmpty,
               (rightToken == "C" || rightToken == "P" || rightToken == "CALL" || rightToken == "PUT"),
               let strike = Double(strikeToken) {
                let expiry = parseThreeTokenDate(d1, d2, d3)
                if let expiry {
                    return ParsedOptionSymbol(
                        underlying: rootTokens.joined(separator: " "),
                        expiryYYYYMMDD: expiry,
                        right: String(rightToken.prefix(1)),
                        strike: strike
                    )
                }
            }
        }
        return nil
    }

    private static let monthMap: [String: Int] = [
        "JAN": 1, "FEB": 2, "MAR": 3, "APR": 4, "MAY": 5, "JUN": 6,
        "JUL": 7, "AUG": 8, "SEP": 9, "OCT": 10, "NOV": 11, "DEC": 12
    ]

    private static func parseThreeTokenDate(_ t1: String, _ t2: String, _ t3: String) -> String? {
        let cleanedYear = t3.replacingOccurrences(of: "'", with: "")
        guard let rawYear = Int(cleanedYear) else { return nil }
        let year = (rawYear < 100) ? (2_000 + rawYear) : rawYear
        if let month = monthMap[t1], let day = Int(t2),
           TradeDate(validatingYear: year, month: month, day: day) != nil {
            return String(format: "%04d%02d%02d", year, month, day)
        }
        if let day = Int(t1), let month = monthMap[t2],
           TradeDate(validatingYear: year, month: month, day: day) != nil {
            return String(format: "%04d%02d%02d", year, month, day)
        }
        return nil
    }

    private static func parseDDMMMYY(_ token: String) -> String? {
        let compact = token.replacingOccurrences(of: "-", with: "")
        guard (7...9).contains(compact.count) else { return nil }
        let dayPart = String(compact.prefix(2))
        let monPart = String(compact.dropFirst(2).prefix(3))
        let yearPart = String(compact.dropFirst(5))
        guard let day = Int(dayPart),
              let month = monthMap[monPart],
              let rawYear = Int(yearPart) else {
            return nil
        }
        let year = (rawYear < 100) ? (2_000 + rawYear) : rawYear
        guard TradeDate(validatingYear: year, month: month, day: day) != nil else { return nil }
        return String(format: "%04d%02d%02d", year, month, day)
    }

    // MARK: - Timestamp Parsing (Eastern Time `America/New_York` + ISO-8601)

    private static let isoFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoWhole = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    private static func parseStatementTimestamp(
        from fields: [String: String],
        rowNumber: Int
    ) throws(StorageError) -> Date {
        if let combined = Self.firstValue(in: fields, keys: ["datetime", "date/time", "tradedatetime", "orderTime".lowercased()]) {
            if let date = parseFlexibleEasternOrISOTimestamp(combined) {
                return date
            }
            throw .statementParseFailed("Row \(rowNumber): unrecognized dateTime '\(combined)'.")
        }
        if let datePart = Self.firstValue(in: fields, keys: ["tradedate", "date"]) {
            let timePart = Self.firstValue(in: fields, keys: ["tradetime", "time"]) ?? "16:00:00"
            if let date = parseFlexibleEasternOrISOTimestamp("\(datePart);\(timePart)") {
                return date
            }
            throw .statementParseFailed("Row \(rowNumber): unrecognized tradeDate/tradeTime '\(datePart) \(timePart)'.")
        }
        throw .statementParseFailed("Row \(rowNumber): missing dateTime or tradeDate.")
    }

    private static func parseFlexibleEasternOrISOTimestamp(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Explicit ISO-8601 with `Z` or `±HH:MM` offset.
        if trimmed.contains("T") && (trimmed.hasSuffix("Z") || trimmed.dropFirst(11).contains("+") || trimmed.dropFirst(11).contains("-")) {
            if let parsed = try? isoFractional.parse(trimmed) { return parsed }
            if let parsed = try? isoWhole.parse(trimmed) { return parsed }
        }

        // 2. Strip optional trailing timezone token (`EST`, `EDT`, `ET`, `America/New_York`, `US/Eastern`), retaining explicit `EDT`/`EST` offset to disambiguate DST fall-back hours.
        var cleaned = trimmed
        var explicitEasternOffsetSeconds: Int?
        for suffix in [" AMERICA/NEW_YORK", " US/EASTERN", " EDT", " EST", " ET"] {
            if cleaned.uppercased().hasSuffix(suffix) {
                if suffix == " EDT" {
                    explicitEasternOffsetSeconds = -4 * 3_600
                } else if suffix == " EST" {
                    explicitEasternOffsetSeconds = -5 * 3_600
                }
                cleaned = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        // Split into date and time around `;`, `,`, `T`, or whitespace.
        let parts = cleaned
            .split { $0 == ";" || $0 == "," || $0 == "T" || $0.isWhitespace }
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }

        guard let ymd = parseYMD(parts[0]) else { return nil }
        let hms: (hour: Int, minute: Int, second: Int)
        if parts.count >= 2 {
            guard let parsedHMS = parseHMS(parts[1]) else { return nil }
            hms = parsedHMS
        } else {
            hms = (16, 0, 0)
        }

        if let fixedSeconds = explicitEasternOffsetSeconds,
           let fixedTZ = TimeZone(secondsFromGMT: fixedSeconds) {
            var fixedCal = Calendar(identifier: .gregorian)
            fixedCal.timeZone = fixedTZ
            var fixedComps = DateComponents()
            fixedComps.timeZone = fixedTZ
            fixedComps.year = ymd.year
            fixedComps.month = ymd.month
            fixedComps.day = ymd.day
            fixedComps.hour = hms.hour
            fixedComps.minute = hms.minute
            fixedComps.second = hms.second
            if let candidate = fixedCal.date(from: fixedComps) {
                let wall = EasternWallTime(date: candidate)
                if wall.calendarDate == TradeDate(year: ymd.year, month: ymd.month, day: ymd.day),
                   wall.minuteOfDay == hms.hour * 60 + hms.minute,
                   wall.second == hms.second {
                    return candidate
                }
            }
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TradeDate.easternTimeZone
        var comps = DateComponents()
        comps.timeZone = TradeDate.easternTimeZone
        comps.year = ymd.year
        comps.month = ymd.month
        comps.day = ymd.day
        comps.hour = hms.hour
        comps.minute = hms.minute
        comps.second = hms.second
        return calendar.date(from: comps)
    }

    private static func parseYMD(_ token: String) -> (year: Int, month: Int, day: Int)? {
        let upper = token.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !upper.isEmpty else { return nil }

        if upper.contains("-") || upper.contains("/") {
            let separator: Character = upper.contains("-") ? "-" : "/"
            let segs = upper.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard segs.count == 3 else { return nil }
            let year: Int
            let month: Int
            let day: Int
            if segs[0].count == 4, segs[0].allSatisfy(\.isNumber) {
                guard let y = Int(segs[0]), let m = Int(segs[1]), let d = Int(segs[2]) else { return nil }
                year = y; month = m; day = d
            } else if segs[1].count == 3, let m = monthMap[segs[1]] {
                guard let d = Int(segs[0]), let rawY = Int(segs[2]) else { return nil }
                year = (rawY < 100) ? (2_000 + rawY) : rawY
                month = m; day = d
            } else if segs[2].count == 4, segs[2].allSatisfy(\.isNumber) {
                guard let m = Int(segs[0]), let d = Int(segs[1]), let y = Int(segs[2]) else { return nil }
                year = y; month = m; day = d
            } else {
                return nil
            }
            guard (1990...2100).contains(year),
                  TradeDate(validatingYear: year, month: month, day: day) != nil else {
                return nil
            }
            return (year, month, day)
        }

        if upper.count == 8, upper.allSatisfy(\.isNumber) {
            guard let year = Int(upper.prefix(4)),
                  let month = Int(upper.dropFirst(4).prefix(2)),
                  let day = Int(upper.suffix(2)),
                  (1990...2100).contains(year),
                  TradeDate(validatingYear: year, month: month, day: day) != nil else {
                return nil
            }
            return (year, month, day)
        }

        if let ddmmmyy = parseDDMMMYY(upper), ddmmmyy.count == 8 {
            return parseYMD(ddmmmyy)
        }
        return nil
    }

    private static func parseHMS(_ token: String) -> (hour: Int, minute: Int, second: Int)? {
        let mainPart = token.split(separator: ".").first.map(String.init) ?? token
        let digits = mainPart.replacingOccurrences(of: ":", with: "")
        let hour: Int
        let minute: Int
        let second: Int
        if digits.count == 6, digits.allSatisfy(\.isNumber) {
            hour = Int(digits.prefix(2)) ?? -1
            minute = Int(digits.dropFirst(2).prefix(2)) ?? -1
            second = Int(digits.suffix(2)) ?? -1
        } else if digits.count == 4, digits.allSatisfy(\.isNumber) {
            hour = Int(digits.prefix(2)) ?? -1
            minute = Int(digits.suffix(2)) ?? -1
            second = 0
        } else {
            return nil
        }
        guard (0...23).contains(hour), (0...59).contains(minute), (0...59).contains(second) else {
            return nil
        }
        return (hour, minute, second)
    }

    // MARK: - RFC-4180 CSV & Field Helpers

    private static func parseRFC4180Rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                        i += 1
                        continue
                    }
                } else {
                    currentField.append(ch)
                    i += 1
                    continue
                }
            } else {
                if ch == "\"" && currentField.isEmpty {
                    inQuotes = true
                    i += 1
                    continue
                } else if ch == "," {
                    currentRow.append(currentField)
                    currentField = ""
                    i += 1
                    continue
                } else if ch == "\r" {
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                    if i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 2
                    } else {
                        i += 1
                    }
                    continue
                } else if ch == "\n" {
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                    i += 1
                    continue
                } else {
                    currentField.append(ch)
                    i += 1
                    continue
                }
            }
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }

    fileprivate static func stripBOM(_ raw: String) -> String {
        if raw.hasPrefix("\u{FEFF}") {
            return String(raw.dropFirst())
        }
        return raw
    }

    fileprivate static func normalizeFieldKey(_ raw: String) -> String {
        stripBOM(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "_", with: "")
    }

    private static func looksLikeTradeHeaderRow(_ normalizedKeys: [String]) -> Bool {
        let keySet = Set(normalizedKeys)
        let hasSymbol = keySet.contains("symbol") || keySet.contains("tickersymbol")
        let hasQty = keySet.contains("quantity") || keySet.contains("qty") || keySet.contains("shares")
        let hasPrice = keySet.contains("tradeprice") || keySet.contains("t.price") || keySet.contains("tprice") || keySet.contains("price")
        return hasSymbol && hasQty && hasPrice
    }

    private static func firstValue(in dict: [String: String], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func parseNumber(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "\u{2212}", with: "-")
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    private static func parseDecimal(_ raw: String) -> Decimal? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "\u{2212}", with: "-")
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value)
    }
}

// MARK: - SAX XML Delegate Supporting Attribute-Based & Child-Element IB Flex XML

private final class FlexXMLCollector: NSObject, XMLParserDelegate {
    var sawFlexOrTradeRoot: Bool = false
    var statementAccountId: String?
    var rawTradeRows: [(rowNumber: Int, fields: [String: String])] = []
    var parseErrorMessage: String?

    private var currentStatementAccountId: String?
    private var activeTradeFields: [String: String]?
    private var activeTradeLineNumber: Int = 0
    private var activeChildKey: String?
    private var activeChildBuffer: String = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        if ["flexqueryresponse", "flexstatements", "flexstatement", "trades", "tradeconfirms", "trade", "tradeconfirm"].contains(lower) {
            sawFlexOrTradeRoot = true
        }
        if lower == "flexstatement" {
            currentStatementAccountId = nil
            for (k, v) in attributeDict where StatementImporter.normalizeFieldKey(k) == "accountid" {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    currentStatementAccountId = trimmed
                    if statementAccountId == nil {
                        statementAccountId = trimmed
                    }
                }
            }
        }
        if lower == "trade" || lower == "tradeconfirm" {
            var normalized: [String: String] = [:]
            for (k, v) in attributeDict {
                normalized[StatementImporter.normalizeFieldKey(k)] = v.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            activeTradeFields = normalized
            activeTradeLineNumber = max(1, parser.lineNumber)
            activeChildKey = nil
            activeChildBuffer = ""
            return
        }
        if activeTradeFields != nil {
            activeChildKey = StatementImporter.normalizeFieldKey(elementName)
            activeChildBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeChildKey != nil {
            activeChildBuffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        if lower == "flexstatement" {
            currentStatementAccountId = nil
            return
        }
        if lower == "trade" || lower == "tradeconfirm" {
            if var fields = activeTradeFields {
                if fields["accountid"] == nil,
                   fields["clientaccountid"] == nil,
                   fields["account"] == nil,
                   let scoped = currentStatementAccountId {
                    fields["accountid"] = scoped
                }
                rawTradeRows.append((rowNumber: activeTradeLineNumber, fields: fields))
            }
            activeTradeFields = nil
            activeChildKey = nil
            activeChildBuffer = ""
            return
        }
        if let childKey = activeChildKey, activeTradeFields != nil {
            let trimmed = activeChildBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                activeTradeFields?[childKey] = trimmed
            }
            activeChildKey = nil
            activeChildBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        parseErrorMessage = "XML line \(parser.lineNumber): \(parseError.localizedDescription)"
    }
}
