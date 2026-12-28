import Foundation
import KeelDomain

/// One answer for each request a client can send.
extension MockGateway {
    /// Requests the Gateway answers by itself, also without a connection to IB's servers.
    private static let local: Set<String> = [
        "StartApiRequest", "ManagedAccountsRequest", "IdsRequest", "CurrentTimeRequest", "CurrentTimeInMillisRequest", "MarketDataTypeRequest",
        "SetServerLogLevelRequest", "ConfigRequest", "UpdateConfigRequest", "OpenOrdersRequest", "AllOpenOrdersRequest", "AutoOpenOrdersRequest"
    ]

    func answer(_ request: WireMessage, to id: Int) {
        let reqId = request.integer("reqId") ?? request.integer("orderId") ?? -1
        if let place = scripted.firstIndex(where: { $0.name == request.name }) {
            let refusal = scripted.remove(at: place)
            refuse(id, reqId, refusal.code, refusal.text)
            return
        }
        guard request.name == "StartApiRequest" || sessions[id]?.clientId != nil else {
            wireFaults.append("\(request.name) came before StartApiRequest")
            return
        }
        // Without IB's servers a request about the market or the account gets no answer at all.
        if isServerLost, !Self.local.contains(request.name) { return }
        if takesItsTime(request, reqId, on: id) { return }
        answerAtOnce(request, to: id)
    }

    static let contractsBeforeItHangs = 60

    /// Questions about options are answered after the pauses of the real Gateway, when `timing` has them.
    private func takesItsTime(_ request: WireMessage, _ reqId: Int, on id: Int) -> Bool {
        let contract = request.group("contract") ?? WireMessage("Contract")
        let pause: Double
        switch request.name {
        case "SecDefOptParamsRequest": pause = timing.optionParameters
        case "ContractDataRequest" where contract.text("secType") == "OPT":
            let symbol = contract.text("symbol").uppercased()
            if let end = optionsHangUntil[symbol], end > clock.now {
                pause = end.timeIntervalSince(clock.now) + timing.optionStrike
            } else if timing.wholeExpiration > 0, contract.integer("conId") ?? 0 == 0, contract.real("strike") ?? 0 == 0 {
                optionsHangUntil[symbol] = clock.now.addingTimeInterval(timing.wholeExpiration)
                contractDetails(request, reqId, on: id, upTo: Self.contractsBeforeItHangs)
                later(timing.wholeExpiration, .restOfExpiration(session: id, request: request))
                return true
            } else {
                pause = exists(contract, on: id) ? timing.optionStrike : timing.optionRefusal
            }
        case "MarketDataRequest" where contract.text("secType") == "OPT":
            pause = exists(contract, on: id) ? timing.optionQuote : timing.optionRefusal
            if pause > 0 { quotesToCome.insert([id, reqId]) }
        default: return false
        }
        guard pause > 0 else { return false }
        later(pause, .option(session: id, request: request))
        return true
    }

    private func exists(_ contract: WireMessage, on id: Int) -> Bool {
        if case .found = market.find(contract, serverVersion: sessions[id]?.version ?? 0, at: clock.now) { true } else { false }
    }

    func answerAtOnce(_ request: WireMessage, to id: Int) {
        let reqId = request.integer("reqId") ?? request.integer("orderId") ?? -1
        switch request.name {
        case "StartApiRequest": start(request.integer("clientId") ?? 0, on: id)
        case "ManagedAccountsRequest": send(WireMessage("ManagedAccounts", ["accountsList": accountsList]), to: id)
        case "IdsRequest": send(WireMessage("NextValidId", ["orderId": nextOrderId(for: sessions[id]?.clientId ?? 0)]), to: id)
        case "CurrentTimeRequest": send(WireMessage("CurrentTime", ["currentTime": Int(clock.now.timeIntervalSince1970)]), to: id)
        case "CurrentTimeInMillisRequest":
            send(WireMessage("CurrentTimeInMillis", ["currentTimeInMillis": Int(clock.now.timeIntervalSince1970 * 1_000)]), to: id)
        case "MarketDataTypeRequest": sessions[id]?.marketDataType = request.integer("marketDataType") ?? 1
        // TWS has no settings of IB Gateway to give: it says nothing at all (`A201`).
        case "ConfigRequest" where program != .gateway, "UpdateConfigRequest" where program != .gateway: break
        case "ConfigRequest": send(market.settings.setting("reqId", reqId), to: id)
        case "UpdateConfigRequest": updateSettings(request, reqId, on: id)
        case "UserInfoRequest": send(WireMessage("UserInfo", ["reqId": reqId, "whiteBrandingId": ""]), to: id)
        case "FamilyCodesRequest":
            send(WireMessage("FamilyCodes", ["familyCodes": [WireMessage("FamilyCode", ["accountId": market.accountId, "familyCode": ""])]]), to: id)

        case "MarketDataRequest": openQuote(request, on: id)
        case "CancelMarketData" where quotesToCome.remove([id, reqId]) != nil: break
        case "CancelMarketData": if sessions[id]?.quotes.removeValue(forKey: reqId) == nil { unknown(reqId, on: id) }
        case "MarketDepthRequest": openDepth(request, on: id)
        case "CancelMarketDepth": closeDepth(reqId, on: id)
        case "TickByTickRequest": openTape(request, on: id)
        case "CancelTickByTick": if sessions[id]?.tapes.removeValue(forKey: reqId) == nil { unknown(reqId, on: id) }
        case "RealTimeBarsRequest": openFiveSeconds(request, on: id)
        case "CancelRealTimeBars": if sessions[id]?.fiveSeconds.removeValue(forKey: reqId) == nil { unknown(reqId, on: id) }

        case "ContractDataRequest": contractDetails(request, reqId, on: id)
        case "SecDefOptParamsRequest": optionParameters(request, reqId, on: id)
        case "MatchingSymbolsRequest": search(request.text("pattern"), reqId, on: id)
        case "MarketRuleRequest": priceSteps(request.integer("marketRuleId") ?? 0, on: id)
        case "MarketDepthExchangesRequest": depthExchanges(on: id)
        case "SmartComponentsRequest":
            // The map of an option's exchanges is refused. The words of the real Gateway were not written down.
            guard request.text("bboExchange") != Self.exchangesOfOptions else {
                refuse(id, reqId, 321, "Error validating request.-'bZ' : cause - Invalid BBO exchange")
                return
            }
            smartComponents(reqId, on: id)
        case "CalculateImpliedVolatilityRequest", "CalculateOptionPriceRequest": calculate(request, reqId, on: id)

        case "HistoricalDataRequest": history(request, reqId, on: id)
        case "CancelHistoricalData":
            // A chart that is kept up to date just stops; a query that has been answered is not known any more.
            if sessions[id]?.bars.removeValue(forKey: reqId) == nil {
                refuse(id, reqId, 366, "No historical data query found for ticker id:\(reqId)")
            }
        case "HeadTimestampRequest":
            guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
            send(WireMessage("HeadTimestamp", ["reqId": reqId, "headTimestamp": instrument.firstTrade]), to: id)
        case "HistogramDataRequest": histogram(request, reqId, on: id)
        case "HistoricalTicksRequest":
            guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
            answerHistory(WireHistory(market: market, now: clock.now).ticks(for: request, of: instrument), reqId, on: id)

        case "ScannerParametersRequest": send(WireMessage("ScannerParameters", ["xml": scannerParameters]), to: id)
        case "ScannerSubscriptionRequest": if !isHistoryMute { openScan(request, reqId, on: id) }
        case "CancelScannerSubscription":
            sessions[id]?.scans[reqId] = nil
            refuse(id, reqId, 162, "Historical Market Data Service error message:API scanner subscription cancelled: \(reqId)")

        case "NewsProvidersRequest":
            send(WireMessage("NewsProviders", ["newsProviders": market.newsProviders.map {
                WireMessage("NewsProvider", ["providerCode": $0.code, "providerName": $0.name])
            }]), to: id)
        case "HistoricalNewsRequest": if !isHistoryMute { headlines(request, reqId, on: id) }
        case "NewsArticleRequest": article(request, reqId, on: id)
        case "NewsBulletinsRequest":
            sessions[id]?.followsBulletins = true
            if request.flag("allMessages") { market.bulletins.forEach { send(bulletin($0), to: id) } }
        case "CancelNewsBulletins": sessions[id]?.followsBulletins = false

        case "AccountDataRequest": followAccount(request.flag("subscribe"), request.text("acctCode"), on: id)
        case "AccountSummaryRequest":
            sessions[id]?.summaries[reqId] = request.text("tags").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            sendSummary(reqId, to: id)
        case "CancelAccountSummary": sessions[id]?.summaries[reqId] = nil
        case "AccountUpdatesMultiRequest":
            sessions[id]?.accountGroups.insert(reqId)
            sendAccountGroup(reqId, to: id, isLedgerOnly: request.flag("ledgerAndNLV"))
        case "CancelAccountUpdatesMulti": sessions[id]?.accountGroups.remove(reqId)
        case "PositionsRequest":
            sessions[id]?.followsPositions = true
            for position in book.positions { send(self.position(position), to: id) }
            for bond in bonds.keys.sorted() { if let position = bonds[bond] { send(position, to: id) } }
            send(WireMessage("PositionEnd"), to: id)
        case "CancelPositions": sessions[id]?.followsPositions = false
        case "PositionsMultiRequest":
            sessions[id]?.positionGroups.insert(reqId)
            for position in book.positions { send(groupPosition(position, reqId), to: id) }
            send(WireMessage("PositionMultiEnd", ["reqId": reqId]), to: id)
        case "CancelPositionsMulti": sessions[id]?.positionGroups.remove(reqId)
        case "PnLRequest" where market.cashAccounts.contains { $0.number == request.text("account") }:
            send(WireMessage("PnL", ["reqId": reqId, "dailyPnL": 0.0, "unrealizedPnL": 0.0, "realizedPnL": 0.0]), to: id)
        case "PnLRequest":
            sessions[id]?.profits.insert(reqId)
            sendProfit(reqId, to: id)
        case "CancelPnL": sessions[id]?.profits.remove(reqId)
        case "PnLSingleRequest":
            sessions[id]?.singleProfits[reqId] = request.integer("conId") ?? 0
            sendSingleProfit(reqId, request.integer("conId") ?? 0, to: id)
        case "CancelPnLSingle": sessions[id]?.singleProfits[reqId] = nil

        case "PlaceOrderRequest": placeOrder(request, on: id)
        case "CancelOrderRequest": cancelOrder(reqId, on: id)
        case "GlobalCancelRequest": cancelEverything(on: id)
        case "OpenOrdersRequest": sendOwnOrders(to: id)
        case "AllOpenOrdersRequest": sendAllOrders(to: id)
        case "AutoOpenOrdersRequest", "SetServerLogLevelRequest": break
        case "CompletedOrdersRequest": sendFinishedOrders(to: id)
        case "ExecutionRequest": sendExecutions(request.group("executionFilter"), reqId, to: id)
        case "ExerciseOptionsRequest": exercise(request, on: id)

        case "CancelContractData", "CancelHistoricalTicks", "CancelHeadTimestamp", "CancelHistogramData",
             "CancelCalculateImpliedVolatility", "CancelCalculateOptionPrice":
            break
        default:
            wireFaults.append("The mock gateway has no answer to \(request.name)")
        }
    }

    private func unknown(_ reqId: Int, on id: Int) {
        refuse(id, reqId, 300, "Can't find EId with tickerId:\(reqId)")
    }

    // MARK: - Settings

    /// Whether the Gateway is in Read-Only mode.
    var isReadOnly: Bool {
        market.settings.group("api")?.group("settings")?.flag("readOnlyApi") ?? false
    }

    private func updateSettings(_ request: WireMessage, _ reqId: Int, on id: Int) {
        guard !isReadOnly else {
            refuse(id, reqId, 321, Self.readOnlyText)
            return
        }
        func merged(_ old: WireMessage?, _ new: WireMessage, _ path: String, _ changed: inout [String]) -> WireMessage {
            var result = old ?? WireMessage(new.name)
            for field in new.fields.keys.sorted() where field != "reqId" {
                if let part = new.group(field) {
                    result.set(field, merged(result.group(field), part, "\(path)\(field).", &changed))
                } else if result[field] != new[field] {
                    result[field] = new[field]
                    changed.append(path + field)
                }
            }
            return result
        }
        var changed: [String] = []
        for part in ["lockAndExit", "api", "orders"] {
            guard let wanted = request.group(part) else { continue }
            market.settings.set(part, merged(market.settings.group(part), wanted, "\(part).", &changed))
        }
        send(WireMessage("UpdateConfigResponse", ["reqId": reqId, "status": "SUCCESS", "message": "", "changedFields": changed]), to: id)
    }

    static let readOnlyText = "Error validating request.-'bW' : cause - API interface is currently in Read-Only mode."

    // MARK: - Contracts

    /// `from` and `upTo`: a whole expiration comes in two parts, and only the last one has an end.
    func contractDetails(_ request: WireMessage, _ reqId: Int, on id: Int, from first: Int = 0, upTo last: Int = .max) {
        let contract = request.group("contract") ?? WireMessage("Contract")
        if let bond = bonds[contract.integer("conId") ?? 0]?.group("contract") {
            send(WireMessage("BondContractData", ["reqId": reqId, "contract": bond, "contractDetails": WireMessage("ContractDetails")]), to: id)
            send(WireMessage("ContractDataEnd", ["reqId": reqId]), to: id)
            return
        }
        switch market.find(contract, serverVersion: sessions[id]?.version ?? 0, at: clock.now) {
        case .refused(let code, let text):
            refuse(id, reqId, code, text)
        case .found(let found):
            for instrument in found.dropFirst(first).prefix(last) { send(details(instrument, contract.text("exchange"), reqId), to: id) }
            if last == .max { send(WireMessage("ContractDataEnd", ["reqId": reqId]), to: id) }
        }
    }

    private func details(_ instrument: WireInstrument, _ asked: String, _ reqId: Int) -> WireMessage {
        let venue = asked.isEmpty ? (instrument.kind == .index ? instrument.listing : "SMART") : asked
        var contract = instrument.contract(exchange: venue)
        let calendar = market.calendar
        var details = WireMessage("ContractDetails", [
            "marketName": instrument.tradingClass, "minTick": "0.01",
            "orderTypes": "ACTIVETIM,AD,ADJUST,ALERT,ALGO,ALLOC,AVGCOST,BASKET,COND,CONDORDER,DAY,DEACT,DEACTDIS,GAT,GTC,GTD,GTT,HID,IOC,LIT,LMT,"
                + "LOC,MIDPX,MIT,MKT,MOC,MTL,OCA,OUTRTH,REL,SCALE,SNAPMID,SNAPMKT,STP,STPLMT,TRAIL,TRAILLIT,TRAILLMT,TRAILMIT,WHATIF",
            "validExchanges": instrument.venues.joined(separator: ","), "priceMagnifier": 1, "longName": instrument.name,
            "timeZoneId": instrument.hours.zone, "tradingHours": calendar.tradingHours(instrument.hours, at: clock.now, venue: venue),
            "liquidHours": calendar.liquidHours(instrument.hours, at: clock.now, venue: venue), "aggGroup": 1,
            "minSize": "1", "sizeIncrement": "1", "suggestedSizeIncrement": instrument.kind == .stock ? "100" : "1"
        ])
        switch instrument.kind {
        case .stock:
            details.set("industry", instrument.industry)
            details.set("category", instrument.category)
            details.set("subcategory", instrument.subcategory)
            details.set("stockType", instrument.isFund ? "ETF" : (instrument.name.hasSuffix("ADR") ? "ADR" : "COMMON"))
            // One price step rule on every exchange.
            details.set("marketRuleIds", instrument.venues.map { _ in "4563" }.joined(separator: ","))
        case .index:
            details.set("industry", instrument.industry)
            details.set("category", instrument.category)
            details.set("subcategory", instrument.subcategory)
            details.set("marketRuleIds", "26")
        case .option:
            guard let option = instrument.option else { break }
            details.set("underConId", option.underlying)
            details.set("underSymbol", instrument.symbol)
            details.set("underSecType", "STK")
            details.set("contractMonth", String(option.expiry.prefix(6)))
            details.set("settlementMethod", "Physical Delivery")
            details.set("realExpirationDate", option.expiry)
            // Pennies on SMART, five cents from 3 dollars on elsewhere.
            details.set("marketRuleIds", instrument.venues.map { $0 == "SMART" ? "32" : "109" }.joined(separator: ","))
            // The last trade date comes with the time of the last trade.
            contract.set("lastTradeDateOrContractMonth", "\(option.expiry) 16:00:00 US/Eastern")
            contract.set("lastTradeDate", option.expiry)
        }
        if !instrument.ineligibility.isEmpty {
            details.set("ineligibilityReasonList", instrument.ineligibility.keys.sorted().map {
                WireMessage("IneligibilityReason", ["id": $0, "description": instrument.ineligibility[$0]])
            })
        }
        return WireMessage("ContractData", ["reqId": reqId, "contract": contract, "contractDetails": details])
    }

    /// The strikes of all expirations together, once for each exchange. Which of them one date has, only the contract details tell.
    private func optionParameters(_ request: WireMessage, _ reqId: Int, on id: Int) {
        guard let underlying = market.instruments[request.integer("underlyingConId") ?? 0], underlying.symbol == request.text("underlyingSymbol")
        else {
            refuse(id, reqId, 321, "Error validating request.-'bW' : cause - Invalid contract id")
            return
        }
        if let chain = market.chain(ofUnderlying: underlying.id) {
            let strikes = Set(chain.strikes.values.joined()).sorted()
            for venue in ["SMART", "CBOE", "AMEX", "PHLX", "ISE", "NASDAQOM", "BATS", "MIAX"] {
                send(WireMessage("SecDefOptParameter", [
                    "reqId": reqId, "exchange": venue, "underlyingConId": underlying.id, "tradingClass": chain.tradingClass,
                    "multiplier": "100", "expirations": chain.expirations, "strikes": strikes
                ]), to: id)
            }
            // An adjusted class has a part of its own.
            let adjusted = market.instruments.values.filter { $0.option?.underlying == underlying.id && $0.tradingClass != chain.tradingClass }
            for (name, own) in Dictionary(grouping: adjusted, by: \.tradingClass).sorted(by: { $0.key < $1.key }) {
                send(WireMessage("SecDefOptParameter", [
                    "reqId": reqId, "exchange": "SMART", "underlyingConId": underlying.id, "tradingClass": name, "multiplier": "100",
                    "expirations": Set(own.compactMap(\.option?.expiry)).sorted(), "strikes": Set(own.compactMap(\.option?.strike)).sorted()
                ]), to: id)
            }
        }
        send(WireMessage("SecDefOptParameterEnd", ["reqId": reqId]), to: id)
    }

    /// A search finds what begins with the text or has it in the name. `BRK.B` therefore finds only names with BRKB in them.
    private func search(_ pattern: String, _ reqId: Int, on id: Int) {
        let now = heardAt
        if let last = sessions[id]?.lastSearch, now.timeIntervalSince(last) < limits.secondsBetweenSearches {
            living?.note(LivingMarket.searchTooSoon, "A search within a second after another one is never answered.", of: reqId, at: now)
            return
        }
        sessions[id]?.lastSearch = now
        let wanted = pattern.uppercased().filter { !"./-".contains($0) }
        let own = market.instruments.values.filter { $0.kind != .option }.map { instrument in
            WireMessage("ContractDescription", [
                "contract": WireMessage("Contract", [
                    "conId": instrument.id, "symbol": instrument.symbol, "secType": instrument.kind.rawValue, "primaryExch": instrument.listing,
                    "currency": "USD", "description": instrument.name
                ]),
                "derivativeSecTypes": instrument.kind == .stock ? ["CFD", "OPT", "IOPT", "WAR", "BAG"] : ["OPT", "BAG"]
            ])
        }
        func rank(_ row: WireMessage) -> Int? {
            guard let contract = row.group("contract"), !wanted.isEmpty else { return nil }
            let symbol = contract.text("symbol")
            if symbol == wanted { return contract.text("currency") == "USD" ? 0 : 1 }
            if symbol.hasPrefix(wanted) { return 2 }
            return contract.text("description").uppercased().contains(wanted) ? 3 : nil
        }
        let rows = (own + market.otherSearchRows).compactMap { row in rank(row).map { ($0, row) } }.sorted { one, two in
            let (left, right) = (one.1.group("contract")?.integer("conId") ?? 0, two.1.group("contract")?.integer("conId") ?? 0)
            return (one.0, left) < (two.0, right)
        }
        send(WireMessage("SymbolSamples", ["reqId": reqId, "contractDescriptions": rows.prefix(16).map(\.1)]), to: id)
    }

    private func priceSteps(_ rule: Int, on id: Int) {
        let steps: [Int: [(Double, Double)]] = [26: [(0, 0.01)], 32: [(0, 0.01)], 109: [(0, 0.01), (3, 0.05)], 4_563: [(0, 0.01)]]
        guard let rows = steps[rule] else {
            refuse(id, -1, 321, "Error validating request.-'bW' : cause - Invalid market rule id \(rule)")
            return
        }
        send(WireMessage("MarketRule", ["marketRuleId": rule, "priceIncrements": rows.map {
            WireMessage("PriceIncrement", ["lowEdge": $0.0, "increment": $0.1])
        }]), to: id)
    }

    private func depthExchanges(on id: Int) {
        send(WireMessage("MarketDepthExchanges", ["depthMarketDataDescriptions": ["NASDAQ", "ARCA", "BATS", "IEX", "NYSE", "MEMX"].map {
            WireMessage("DepthMarketDataDescription", ["exchange": $0, "secType": "STK", "listingExch": "", "serviceDataType": "Deep2", "aggGroup": 1])
        }]), to: id)
    }

    /// The letters of the ticks 32, 33 and 84.
    static let venueLetters = [
        ("AMEX", "A"), ("NYSE", "N"), ("ARCA", "P"), ("NASDAQ", "Q"), ("BATS", "Z"), ("IEX", "V"), ("MEMX", "U"), ("CBOE", "C"),
        ("EDGEA", "J"), ("DRCTEDGE", "K"), ("BYX", "Y"), ("PHLX", "X"), ("ISE", "I"), ("BOX", "B"), ("PEARL", "H")
    ]

    /// `NASDAQ,IEX` as a Gateway sends it: `QV`.
    static func letters(of venues: String) -> String {
        venues.split(separator: ",").compactMap { venue in venueLetters.first { $0.0 == venue }?.1 }.joined()
    }

    static let exchangesOfOptions = "c70003"

    private func smartComponents(_ reqId: Int, on id: Int) {
        send(WireMessage("SmartComponents", ["reqId": reqId, "smartComponents": Self.venueLetters.enumerated().map { index, venue in
            WireMessage("SmartComponent", ["bitNumber": index, "exchange": venue.0, "exchangeLetter": venue.1])
        }]), to: id)
    }

    /// IB's calculators answer with tick 53.
    private func calculate(_ request: WireMessage, _ reqId: Int, on id: Int) {
        guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
        guard let option = instrument.option, let spot = request.real("underPrice"), spot > 0 else {
            refuse(id, reqId, 321, "Error validating request.-'bW' : cause - Invalid contract or price")
            return
        }
        let years = market.years(until: option.expiry, from: clock.now)
        if let volatility = request.real("volatility") {
            let price = WireOptionMath.figures(spot: spot, strike: option.strike, isCall: option.isCall, years: years, volatility: volatility).price
            send(computation(reqId, 53, price, option, spot, years, volatility), to: id)
        } else if let price = request.real("optionPrice"),
                  let volatility = WireOptionMath.volatility(price: price, spot: spot, strike: option.strike, isCall: option.isCall, years: years) {
            send(computation(reqId, 53, price, option, spot, years, volatility), to: id)
        } else {
            refuse(id, reqId, 2_137, "Can't calculate the implied volatility for this price")
        }
    }

    // MARK: - History

    /// Counts a request for history and says whether it is allowed. In IB's documentation the 60 in ten minutes stand under "Pacing
    /// Violations for Small Bars (30 secs or less)": only such bars, ticks of the past and questions for the earliest date count, unless
    /// `limits.countsEveryHistory`. The other two rules this Gateway applies to every size: Keel keeps them for all.
    func isHistoryAllowed(key: String, target: String, weight: Int, isSmall: Bool = true) -> Bool {
        let weight = isSmall || limits.countsEveryHistory ? weight : 0
        let now = heardAt
        historyTimes.removeAll { now.timeIntervalSince($0.at) >= 600 }
        let isRepeated = historyTimes.contains { $0.key == key && now.timeIntervalSince($0.at) < limits.sameHistorySeconds }
        let burst = historyTimes.count { $0.target == target && now.timeIntervalSince($0.at) < 2 }
        let used = historyTimes.reduce(0) { $0 + $1.weight }
        // A refused request counts as well: asking on and on keeps the door closed.
        historyTimes.append((now, key, target, weight))
        return !isRepeated && burst + 1 < limits.sameContractHistory && (weight == 0 || used + weight <= limits.historyPerTenMinutes)
    }

    private func history(_ request: WireMessage, _ reqId: Int, on id: Int) {
        let contract = request.group("contract") ?? WireMessage("Contract")
        guard let instrument = one(contract, reqId, on: id) else { return }
        let show = request.text("whatToShow")
        let venue = contract.text("exchange")
        let target = "\(instrument.id) \(venue) \(show)"
        let size = request.text("barSizeSetting").split(separator: " ")
        let isSmall = show != "SCHEDULE" && size.last?.hasPrefix("sec") == true && (size.first.flatMap { Int($0) } ?? 0) <= 30
        // A flag has no text: the regular hours and all hours are two questions.
        let key = target + " " + (["endDateTime", "barSizeSetting", "duration", "formatDate"].map(request.text)
            + ["useRTH", "keepUpToDate"].map { String(request.flag($0)) }).joined(separator: "|")
        guard isHistoryAllowed(key: key, target: target, weight: show == "BID_ASK" ? 2 : 1, isSmall: isSmall) else {
            refuse(id, reqId, 162, "Historical Market Data Service error message:Historical data request pacing violation")
            return
        }
        if isHistoryMute { return }
        if historyTaken?(instrument.symbol) == true {
            refuse(id, reqId, 162, Self.historyTakenText)
            return
        }
        if isHistoryLost || venue == "EARLY" && !answersEarlyHistory {
            refuse(id, reqId, 162, "Historical Market Data Service error message:HMDS server disconnect occurred. Attempting reconnection...")
            return
        }
        let end = request.text("endDateTime")
        if WireHistory.hasWrongZone(end, instrumentZone: instrument.hours.zone) {
            refuse(id, reqId, WireHistory.wrongZoneRefusal.code, WireHistory.wrongZoneRefusal.text)
            return
        }
        if !end.isEmpty, WireTime.date(from: end) == nil {
            refuse(id, reqId, 2174, "Warning: You submitted request with date-time attributes without explicit time zone. "
                + "Please switch to use yyyymmdd-hh:mm:ss in UTC or use instrument time zone, like US/Eastern.")
        }
        if request.flag("keepUpToDate"), !end.isEmpty {
            refuse(id, reqId, 321, "Error validating request.-'bP' : cause - End time is not supported for a query that is kept up to date.")
            return
        }
        // Kept up to date from bars of five seconds on (`IB-CAPABILITIES.md`, "Self-updating series").
        if request.flag("keepUpToDate"), request.text("barSizeSetting") == "1 secs" {
            refuse(id, reqId, 321, "Error validating request.-'bP' : cause - The bar size is too small for a query that is kept up to date.")
            return
        }
        let past = WireHistory(market: market, now: clock.now)
        if show == "SCHEDULE" {
            answerHistory(past.schedule(for: request, of: instrument), reqId, on: id)
            return
        }
        switch past.bars(for: request, of: instrument) {
        case .failure(let refusal):
            refuse(id, reqId, refusal.code, refusal.text)
        case .success(let all):
            guard let size = WireHistory.Size(request.text("barSizeSetting")) else { return }
            let bars = lostCandles.map { lost in all.filter { !lost.contains($0.start) } } ?? all
            if instrument.kind == .index, instrument.access != .live {
                refuse(id, reqId, 2188, "Up-to-the-second historical data requires additional subscription for the API.")
            }
            let formatDate = request.integer("formatDate") ?? 1
            let zone = instrument.hours.zone
            send(WireMessage("HistoricalData", ["reqId": reqId, "historicalDataBars": bars.map {
                WireHistory.message($0, size: size, formatDate: formatDate, zone: zone)
            }]), to: id)
            send(WireMessage("HistoricalDataEnd", [
                "reqId": reqId, "startDateStr": WireTime.stamp(bars.first?.start ?? clock.now, zone: zone),
                "endDateStr": WireTime.stamp(past.end(of: request) ?? clock.now, zone: zone)
            ]), to: id)
            if request.flag("keepUpToDate") {
                sessions[id]?.bars[reqId] = BarLine(
                    conId: instrument.id, size: size, formatDate: formatDate, show: show, running: bars.last,
                    isRegularOnly: request.flag("useRTH"), venue: venue.isEmpty ? "SMART" : venue
                )
            }
        }
    }

    private func answerHistory(_ answer: Result<WireMessage, WireHistory.Refusal>, _ reqId: Int, on id: Int) {
        switch answer {
        case .success(let message): send(message.setting("reqId", reqId), to: id)
        case .failure(let refusal): refuse(id, reqId, refusal.code, refusal.text)
        }
    }

    private func histogram(_ request: WireMessage, _ reqId: Int, on id: Int) {
        guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
        let past = WireHistory(market: market, now: clock.now)
        switch past.histogram(of: instrument, days: request.text("timePeriod"), isRegular: request.flag("useRTH")) {
        case .failure(let refusal): refuse(id, reqId, refusal.code, refusal.text)
        case .success(let rows):
            send(WireMessage("HistogramData", ["reqId": reqId, "histogramDataEntries": rows.map {
                WireMessage("HistogramDataEntry", ["price": $0.price, "size": $0.size])
            }]), to: id)
        }
    }

    // MARK: - Scanners

    private func openScan(_ request: WireMessage, _ reqId: Int, on id: Int) {
        let subscription = request.group("scannerSubscription") ?? WireMessage("ScannerSubscription")
        guard sessions.values.reduce(0, { $0 + $1.scans.count }) < limits.scanners else {
            refuse(id, reqId, 162, "Historical Market Data Service error message:Max number of scanner subscriptions has been reached")
            return
        }
        let knowsEarnings = subscription.text("scanCode") == Self.earningsScan && market.instruments.values.contains { $0.earningsAt != nil }
        guard market.scans[subscription.text("scanCode")] != nil || knowsEarnings else {
            refuse(id, reqId, 162, "Historical Market Data Service error message:Scanner type with code \(subscription.text("scanCode")) is disabled")
            return
        }
        sessions[id]?.scans[reqId] = ScanLine(subscription: subscription)
        sendScan(reqId, to: id)
    }

    private static let earningsScan = "SCAN_nextEarningsDateTime_ASC"

    /// Every stock with a date between the two bounds, the earliest first. The bounds are seconds since 1970; a bound does not count itself.
    private func earnings(_ subscription: WireMessage) -> [WireInstrument] {
        let bounds = subscription.pairs("scannerSubscriptionFilterOptions")
        func seconds(_ name: String) -> Double? { bounds[name].flatMap(Double.init) }
        return market.instruments.values.filter { instrument in
            guard instrument.kind == .stock, let at = instrument.earningsAt?.timeIntervalSince1970 else { return false }
            return at > seconds("nextEarningsDateTimeAbove") ?? 0 && at < seconds("nextEarningsDateTimeBelow") ?? .infinity
        }.sorted { ($0.earningsAt ?? .distantFuture, $0.id) < ($1.earningsAt ?? .distantFuture, $1.id) }
    }

    private func sendScan(_ reqId: Int, to id: Int) {
        guard let subscription = sessions[id]?.scans[reqId]?.subscription else { return }
        let ranked = subscription.text("scanCode") == Self.earningsScan
            ? earnings(subscription) : (market.scans[subscription.text("scanCode")] ?? []).compactMap { market.instrument($0) }
        let found = ranked.filter { instrument in
            let price = instrument.quote.last
            let volume = NSDecimalNumber(decimal: instrument.quote.volume).doubleValue
            return price >= (subscription.real("abovePrice") ?? 0) && price <= (subscription.real("belowPrice") ?? .infinity)
                && volume >= (subscription.real("aboveVolume") ?? 0)
        }
        guard !found.isEmpty else {
            // Not an error: an empty list.
            refuse(id, reqId, 165, "Historical Market Data Service query message:no items retrieved")
            return
        }
        let asked = subscription.integer("numberOfRows") ?? -1
        let shown = found.prefix(asked > 0 ? min(asked, 50) : 50)
        if found.count > 50 {
            refuse(id, reqId, 165, "Historical Market Data Service query message:50 out of \(found.count) items retrieved")
        }
        send(WireMessage("ScannerData", ["reqId": reqId, "scannerDataElement": shown.enumerated().map { rank, instrument in
            WireMessage("ScannerDataElement", [
                "rank": rank, "contract": instrument.contract(withListing: false), "marketName": instrument.tradingClass,
                "distance": "", "benchmark": "", "projection": "", "comboKey": ""
            ])
        }]), to: id)
    }

    private var scannerParameters: String {
        let codes = market.scans.keys.sorted().map { "<ScanType><displayName>\($0)</displayName><scanCode>\($0)</scanCode><instruments>STK</instruments></ScanType>" }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><ScanParameterResponse><InstrumentList><Instrument><name>US Stocks</name><type>STK</type>"
            + "</Instrument></InstrumentList><LocationTree><Location><displayName>US Stocks</displayName><locationCode>STK.US.MAJOR</locationCode>"
            + "</Location></LocationTree><ScanTypeList>\(codes.joined())</ScanTypeList></ScanParameterResponse>"
    }

    /// New rows for a scan code, best first. Everybody who runs that scan gets the whole list again.
    public func setScan(_ code: String, symbols: [String]) {
        market.scans[code] = symbols
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.scans ?? [:]).sorted(by: { $0.key < $1.key }) where line.subscription.text("scanCode") == code {
                sendScan(reqId, to: id)
            }
        }
        flush()
    }

    // MARK: - News

    private func headlines(_ request: WireMessage, _ reqId: Int, on id: Int) {
        let symbol = market.instrument(request.integer("conId") ?? 0)?.symbol
        let providers = Set(request.text("providerCodes").split(separator: "+").map(String.init))
        func moment(_ field: String) -> Date? {
            let text = String(request.text(field).prefix(19))
            return WireTime.date(from: text.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "-"))
        }
        let (start, end) = (moment("startDateTime"), moment("endDateTime"))
        let found = market.headlines.filter { headline in
            providers.contains(headline.provider) && symbol.map(headline.symbols.contains) ?? false
                && start.map { headline.at > $0 } ?? true && end.map { headline.at <= $0 } ?? true
        }.sorted { $0.at > $1.at }
        let count = max(0, min(300, request.integer("totalResults") ?? 10))
        for headline in found.prefix(count) {
            send(WireMessage("HistoricalNews", [
                "reqId": reqId, "time": WireTime.text(headline.at, "yyyy-MM-dd HH:mm:ss", "GMT") + ".0", "providerCode": headline.provider,
                "articleId": headline.article, "headline": headline.text
            ]), to: id)
        }
        send(WireMessage("HistoricalNewsEnd", ["reqId": reqId, "hasMore": found.count > count]), to: id)
    }

    private func article(_ request: WireMessage, _ reqId: Int, on id: Int) {
        guard let found = market.headlines.first(where: {
            $0.article == request.text("articleId") && $0.provider == request.text("providerCode")
        }) else {
            refuse(id, reqId, 10172, "Failed to request news article:No data available")
            return
        }
        send(WireMessage("NewsArticle", ["reqId": reqId, "articleType": found.articleType, "articleText": found.body]), to: id)
    }

    private func bulletin(_ bulletin: WireBulletin) -> WireMessage {
        WireMessage("NewsBulletin", [
            "newsMsgId": bulletin.number, "newsMsgType": bulletin.kind, "newsMessage": bulletin.text, "originatingExch": bulletin.exchange
        ])
    }

    /// A new headline: every quote line that asked for news (292) of its symbol and provider hears it.
    public func publish(_ headline: WireHeadline) {
        market.headlines.append(headline)
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard line.extras.contains(292), let symbol = market.instrument(line.conId)?.symbol, headline.symbols.contains(symbol),
                      line.providers.isEmpty || line.providers.contains(headline.provider) else { continue }
                send(WireMessage("TickNews", [
                    "reqId": reqId, "timestamp": Int(headline.at.timeIntervalSince1970 * 1_000), "providerCode": headline.provider,
                    "articleId": headline.article, "headline": headline.text, "extraData": ""
                ]), to: id)
            }
        }
        flush()
    }

    /// A new bulletin of IB or an exchange.
    public func publish(_ new: WireBulletin) {
        market.bulletins.append(new)
        for id in sessions.keys.sorted() where sessions[id]?.followsBulletins == true { send(bulletin(new), to: id) }
        flush()
    }
}
