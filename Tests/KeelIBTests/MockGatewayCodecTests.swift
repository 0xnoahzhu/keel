import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// The client's codec against the mock's own dictionary, field by field.
///
/// Both were written from IB's documents, apart from each other. Every message is filled with values that are all different, and what
/// the client reads is looked up by the names of its properties: a wrong number, a wrong type, a field left out and two fields taken
/// for each other all show here.
@Suite("T12: the client's codec against the mock's own dictionary", .timeLimit(.minutes(1)))
struct MockGatewayCodecTests {
    /// Where the client calls a field something else than IB does.
    static let otherNames = [
        "ExecutionRequest.executionFilter": "filter", "ScannerSubscriptionRequest.scannerSubscription": "subscription",
        "TickPrice.price": "rawPrice", "MarketDepth.marketDepthData": "row", "MarketDepthL2.marketDepthData": "row",
        "HistoricalData.historicalDataBars": "bars", "HistoricalDataUpdate.historicalDataBar": "bar", "HistoricalDataBar.WAP": "wap",
        "RealTimeBarTick.WAP": "wap", "HistogramData.histogramDataEntries": "entries", "HistoricalSchedule.historicalSessions": "sessions",
        "HistoricalTicks.historicalTicks": "ticks", "HistoricalTicksBidAsk.historicalTicksBidAsk": "ticks",
        "HistoricalTicksLast.historicalTicksLast": "ticks", "HistoricalTickLast.tickAttribLast": "attrib",
        "HistoricalTickBidAsk.tickAttribBidAsk": "attrib", "ScannerData.scannerDataElement": "elements",
        "MarketDepthExchanges.depthMarketDataDescriptions": "descriptions", "SmartComponents.smartComponents": "components",
        "NewsProviders.newsProviders": "providers"
    ]
    /// The first is three flags in the client, tested below. The second the client does not keep.
    static let absent: Set = ["TickPrice.attrMask", "ContractDetails.settlementMethod"]

    // MARK: - Every field

    @Test("Every field of every request, both ways", arguments: [200, 228])
    func requestFields(serverVersion: Int) throws {
        var filler = Filler()
        var checked = 0
        for name in Self.names(WireDictionary.requestNames, at: serverVersion) {
            let message = try filler.message(name, at: serverVersion)
            var faults: [String] = []
            let bytes = try #require(WireCoder.payload(message, serverVersion: serverVersion, faults: &faults))
            let version = IBServerVersion(rawValue: serverVersion)
            let request = try IBMessageCodec.decodeRequest(fromFramePayload: Data(bytes), serverVersion: version)
            #expect(WireDictionary.requestNames[request.messageId.rawValue] == name)
            let differences = Self.differences(message, Mirror(reflecting: request).children.first?.value)
            let written = try IBMessageCodec.encodeRequestPayload(request, serverVersion: version)
            let again = WireCoder.request([UInt8](written), serverVersion: serverVersion, faults: &faults)
            #expect(differences == [], "\(name)")
            #expect(again == message, "\(name)")
            #expect(faults == [], "\(name)")
            checked += 1
        }
        #expect(checked == (serverVersion == 200 ? 34 : 68))
    }

    /// The details of a bond: a message a Gateway sends and Keel does not know (`IBBrokerTruthTests` sends it).
    private static let unknownToKeel = "BondContractData"

    @Test("Every field of every event", arguments: [200, 228])
    func eventFields(serverVersion: Int) throws {
        var filler = Filler()
        var checked = 0
        for name in Self.names(WireDictionary.eventNames, at: serverVersion) where name != "TickByTickData" && name != Self.unknownToKeel {
            let message = try filler.message(name, at: serverVersion)
            let event = try Self.read(message, at: serverVersion)
            #expect(WireDictionary.eventNames[event.messageId.rawValue] == name)
            var value = Mirror(reflecting: event).children.first?.value
            if case .commissionAndFeesReport(let whole) = event { value = whole.report }
            #expect(Self.differences(message, value) == [], "\(name)")
            checked += 1
        }
        #expect(checked == (serverVersion == 200 ? 37 : 70))
    }

    /// One message for three things: which part is in it follows from its type.
    @Test("The tape: last, all last, bid and ask, midpoint")
    func tapeFields() throws {
        for (type, part) in [(1, "historicalTickLast"), (2, "historicalTickLast"), (3, "historicalTickBidAsk"), (4, "historicalTickMidPoint")] {
            var filler = Filler()
            let full = try filler.message("TickByTickData", at: 228)
            let message = WireMessage("TickByTickData", ["reqId": 77, "tickType": type, part: full[part]])
            guard case .tickByTick(let event) = try Self.read(message, at: 228), let tick = message.group(part) else {
                Issue.record("Type \(type) is no tape event")
                continue
            }
            #expect(event.reqId == 77 && event.payload.numericTickType == Int32(type))
            let value: Any = switch event.payload {
            case .trade(_, let tick): tick
            case .bidAsk(let tick): tick
            case .midPoint(let tick): tick
            }
            #expect(Self.differences(tick, value) == [])
        }
    }

    @Test("The three flags of a price", arguments: [200, 228])
    func priceFlags(serverVersion: Int) throws {
        for (mask, expected) in [
            (0, IBTickAttrib()), (1, IBTickAttrib(canAutoExecute: true)), (2, IBTickAttrib(pastLimit: true)), (4, IBTickAttrib(preOpen: true)),
            (7, IBTickAttrib(canAutoExecute: true, pastLimit: true, preOpen: true))
        ] {
            let message = WireMessage("TickPrice", ["reqId": 1, "tickType": 1, "price": 221.25, "size": "300", "attrMask": mask])
            guard case .tickPrice(let tick) = try Self.read(message, at: serverVersion) else {
                Issue.record("No price")
                continue
            }
            #expect(tick.attrib == expected && tick.rawPrice == 221.25 && tick.size == 300)
        }
    }

    /// "Not sent" is something else than zero: for a margin, a limit price or a profit the difference matters.
    @Test("A message without its fields: nothing turns into a number")
    func emptyMessages() throws {
        guard case .openOrder(let order) = try Self.read(WireMessage("OpenOrder", [
            "orderId": 5, "contract": WireMessage("Contract"), "order": WireMessage("Order"), "orderState": WireMessage("OrderState")
        ]), at: 228) else {
            Issue.record("No order")
            return
        }
        #expect(order.order.lmtPrice == nil && order.order.auxPrice == nil && order.order.totalQuantity == nil && order.order.permId == nil)
        #expect(!order.orderState.hasMarginFigures && order.orderState.commissionAndFees == nil && order.orderState.suggestedSize == nil)
        // The Gateway's own mark for "no value".
        guard case .pnlSingle(let single) = try Self.read(WireMessage("PnLSingle", [
            "reqId": 1, "position": "100", "dailyPnL": WireNumber.unset, "unrealizedPnL": 12.5, "realizedPnL": WireNumber.unset, "value": 0.0
        ]), at: 228) else {
            Issue.record("No profit")
            return
        }
        #expect(single.dailyPnL == nil && single.unrealizedPnL == 12.5 && single.realizedPnL == nil && single.value == 0)
        guard case .commissionAndFeesReport(let costs) = try Self.read(WireMessage("CommissionAndFeesReport", [
            "execId": "0000e0d5.1.01", "commissionAndFees": 1.0, "currency": "USD", "realizedPNL": WireNumber.unset
        ]), at: 228) else {
            Issue.record("No report")
            return
        }
        #expect(costs.report.realizedPNL == nil && costs.report.commissionAndFees == 1)
    }

    // MARK: - Every message in a session

    /// The client asks everything it can ask, and hears everything it can hear.
    @Test("Every request is answered and every event comes, at both ends of the versions", arguments: [221, 228])
    func everyMessage(serverVersion: Int) async throws {
        let rig = await MockGatewayRig(serverVersion: serverVersion)
        try await rig.client.connect()
        let heard = try await rig.heard {
            for request in Self.questions { try await rig.client.send(request) }
            // The last question that opens a line; from here on the market moves.
            await rig.gateway.waitForRequest("TickByTickRequest")
            await rig.gateway.trade("AAPL", price: 221.30)
            await rig.gateway.endFiveSeconds()
            await rig.gateway.publish(WireHeadline(
                at: rig.clock.now, provider: "BRFG", article: "BRFG$2", text: "{A:800015:L:en}Apple news", symbols: ["AAPL"], body: ""
            ))
            await rig.gateway.publish(WireBulletin(number: 1, text: "A bulletin.", exchange: "IEX"))
            for name in ["RerouteMarketDataRequest", "RerouteMarketDepthRequest"] {
                await rig.gateway.say(WireMessage(name, ["reqId": 1, "conId": 8_314, "exchange": "NYSE"]))
            }
            await rig.gateway.say(WireMessage("OrderBound", ["permId": 1_234_567_890, "clientId": 0, "orderId": -7]))
            // Only a question that is still open is ended (A99).
            await rig.gateway.interruptNext("ContractDataRequest", .silence)
            for case .reqContractData(let ask) in Self.questions where ask.reqId == 103 { try await rig.client.send(.reqContractData(ask)) }
            for request in Self.farewells { try await rig.client.send(request) }
        }
        // Beside the notes of the farms: a cancelled order, a short option that cannot lapse, the end of a scan, the four working orders
        // that the global cancel took, the end of the account's figures.
        #expect(heard.errors.map(\.errorCode).filter { !(2_103...2_158).contains($0) } == [202, 322, 162, 202, 202, 202, 202, 2_100])

        let asked = Set(await rig.gateway.requests.map(\.message.name))
        #expect(Set(WireDictionary.requestNames.values).subtracting(asked).sorted() == [])
        var numbers: Set<Int> = []
        for case .wireEvent(let event) in await rig.log.all { numbers.insert(event.messageId.rawValue) }
        #expect(WireDictionary.eventNames.filter { !numbers.contains($0.key) && $0.value != Self.unknownToKeel }.values.sorted() == [])
        #expect(await rig.gateway.openLines == [], "Every line was given back.")
        await rig.end()
    }

    private static let apple = IBWireContract(conId: 265_598, symbol: "AAPL")
    private static let call = MockGatewayMarketTests.option("AAPL", "20270115", 220, "C")

    private static let news = WireScenarioBuilder.paperDay().headlines[0]

    /// Everything but the start, which the client asks by itself.
    private static let questions: [IBRequest] = [
        .setServerLogLevel(IBSetServerLogLevelRequest(logLevel: 2)), .reqIds(IBIdsRequest(numIds: 1)), .reqCurrentTime, .reqManagedAccts,
        .reqUserInfo(IBUserInfoRequest(reqId: 100)), .reqConfig(IBConfigRequest(reqId: 101)),
        .updateConfig(IBUpdateConfigRequest(reqId: 102, lockAndExit: IBLockAndExitConfig(autoLogoffTime: "11:30"))),
        .reqMarketDataType(IBMarketDataTypeRequest(marketDataType: 1)),
        .reqContractData(IBContractDataRequest(reqId: 103, contract: apple)),
        .reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: 104, pattern: "AAP")),
        .reqSecDefOptParams(IBSecDefOptParamsRequest(reqId: 105, underlyingSymbol: "AAPL", underlyingConId: 265_598)),
        .reqMarketRule(IBMarketRuleRequest(marketRuleId: 26)), .reqMktDepthExchanges,
        .reqSmartComponents(IBSmartComponentsRequest(reqId: 106, bboExchange: "9c0001")), .reqFamilyCodes,
        .calculateOptionPrice(IBCalculateOptionPriceRequest(reqId: 107, contract: call, volatility: 0.3, underPrice: 221)),
        .calculateImpliedVolatility(IBCalculateImpliedVolatilityRequest(reqId: 108, contract: call, optionPrice: 11, underPrice: 221)),
        .reqHistoricalData(IBHistoricalDataRequest(
            reqId: 109, contract: apple, barSizeSetting: "1 min", duration: "1800 S", keepUpToDate: true
        )),
        .reqHistoricalData(IBHistoricalDataRequest(
            reqId: 110, contract: apple, barSizeSetting: "1 day", duration: "5 D", useRTH: true, whatToShow: "SCHEDULE"
        )),
        .reqHeadTimestamp(IBHeadTimestampRequest(reqId: 111, contract: apple)),
        .reqHistogramData(IBHistogramDataRequest(reqId: 112, contract: apple)),
        .reqHistoricalTicks(IBHistoricalTicksRequest(reqId: 113, contract: apple, endDateTime: "20261204-18:00:00", numberOfTicks: 2)),
        .reqHistoricalTicks(IBHistoricalTicksRequest(
            reqId: 114, contract: apple, endDateTime: "20261204-18:00:00", numberOfTicks: 2, whatToShow: "TRADES"
        )),
        .reqHistoricalTicks(IBHistoricalTicksRequest(
            reqId: 115, contract: apple, endDateTime: "20261204-18:00:00", numberOfTicks: 2, whatToShow: "MIDPOINT"
        )),
        .reqScannerParameters, .reqScannerSubscription(IBScannerSubscriptionRequest(reqId: 116, subscription: IBScannerSubscription(scanCode: "MOST_ACTIVE"))),
        .reqNewsProviders, .reqNewsArticle(IBNewsArticleRequest(reqId: 117, providerCode: news.provider, articleId: news.article)),
        .reqHistoricalNews(IBHistoricalNewsRequest(reqId: 118, conId: 265_598, providerCodes: "BRFG")),
        .reqNewsBulletins(IBNewsBulletinsRequest(allMessages: true)),
        .placeOrder(IBPlaceOrderRequest(orderId: 6_000, contract: apple, order: MockGatewayOrderTests.limit("BUY", 1, 200))),
        .cancelOrder(IBCancelOrderRequest(orderId: 6_000)), .reqOpenOrders, .reqAllOpenOrders,
        .reqAutoOpenOrders(IBAutoOpenOrdersRequest(autoBind: true)), .reqCompletedOrders(IBCompletedOrdersRequest()),
        .reqExecutions(IBExecutionRequest(reqId: 119)),
        .exerciseOptions(IBExerciseOptionsRequest(
            orderId: 6_001, contract: IBWireContract(conId: 767_929_910, symbol: "AAPL"), exerciseAction: 2, exerciseQuantity: 1, account: "DU0000000"
        )),
        .reqAcctData(IBAccountDataRequest(subscribe: true, acctCode: "DU0000000")), .reqPositions,
        .reqPositionsMulti(IBPositionsMultiRequest(reqId: 120, account: "DU0000000")),
        .reqAccountSummary(IBAccountSummaryRequest(reqId: 121, tags: "NetLiquidation,BuyingPower")),
        .reqAccountUpdatesMulti(IBAccountUpdatesMultiRequest(reqId: 122, account: "DU0000000")),
        .reqPnL(IBPnLRequest(reqId: 123, account: "DU0000000")),
        .reqPnLSingle(IBPnLSingleRequest(reqId: 124, account: "DU0000000", conId: 265_598)),
        .reqMktData(IBMarketDataRequest(reqId: 125, contract: call, genericTickList: "106", snapshot: true)),
        .reqMktData(IBMarketDataRequest(reqId: 126, contract: apple, genericTickList: "292:BRFG,236")),
        .reqMktDepth(IBMarketDepthRequest(reqId: 127, contract: apple, numRows: 5)),
        .reqMktDepth(IBMarketDepthRequest(reqId: 128, contract: MockGatewayMarketTests.at("IEX"), numRows: 5, isSmartDepth: false)),
        .reqRealTimeBars(IBRealTimeBarsRequest(reqId: 129, contract: apple)),
        .reqTickByTickData(IBTickByTickRequest(reqId: 130, contract: apple))
    ]

    /// What gives every line back.
    private static let farewells: [IBRequest] = [
        .cancelContractData(IBCancelContractDataRequest(reqId: 103)),
        .cancelCalculateOptionPrice(IBCancelCalculateOptionPriceRequest(reqId: 107)),
        .cancelCalculateImpliedVolatility(IBCancelCalculateImpliedVolatilityRequest(reqId: 108)),
        .cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: 109)), .cancelHeadTimestamp(IBCancelHeadTimestampRequest(reqId: 111)),
        .cancelHistogramData(IBCancelHistogramDataRequest(reqId: 112)), .cancelHistoricalTicks(IBCancelHistoricalTicksRequest(reqId: 113)),
        .cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: 116)), .cancelNewsBulletins, .cancelPositions,
        .reqGlobalCancel(IBGlobalCancelRequest()), .cancelPositionsMulti(IBCancelPositionsMultiRequest(reqId: 120)),
        .cancelAccountSummary(IBCancelAccountSummaryRequest(reqId: 121)),
        .cancelAccountUpdatesMulti(IBCancelAccountUpdatesMultiRequest(reqId: 122)), .cancelPnL(IBCancelPnLRequest(reqId: 123)),
        .cancelPnLSingle(IBCancelPnLSingleRequest(reqId: 124)), .cancelMktData(IBCancelMarketDataRequest(reqId: 126)),
        .cancelMktDepth(IBCancelMarketDepthRequest(reqId: 127)), .cancelMktDepth(IBCancelMarketDepthRequest(reqId: 128, isSmartDepth: false)),
        .cancelRealTimeBars(IBCancelRealTimeBarsRequest(reqId: 129)), .cancelTickByTickData(IBCancelTickByTickRequest(reqId: 130)),
        .reqAcctData(IBAccountDataRequest(subscribe: false, acctCode: "DU0000000"))
    ]

    // MARK: - Filling and comparing

    /// The messages that have a form at this version.
    private static func names(_ names: [Int: String], at serverVersion: Int) -> [String] {
        names.sorted { $0.key < $1.key }.map(\.value).filter { serverVersion > 200 || WireDictionary.textForms[$0] != nil }
    }

    private static func read(_ message: WireMessage, at serverVersion: Int) throws -> IBEvent {
        var faults: [String] = []
        let bytes = try #require(WireCoder.payload(message, serverVersion: serverVersion, faults: &faults))
        #expect(faults == [])
        return try IBMessageCodec.decodeEvent(fromFramePayload: Data(bytes), serverVersion: IBServerVersion(rawValue: serverVersion))
    }

    /// Fills messages with values that are all different.
    private struct Filler {
        private var last = 10

        /// Only the fields that the form of this version carries.
        mutating func message(_ name: String, at serverVersion: Int) throws -> WireMessage {
            let full = try message(name)
            guard serverVersion <= 200, let places = WireDictionary.textForms[name] else { return full }
            return Self.carried(full, places)
        }

        private static func carried(_ message: WireMessage, _ places: [WireDictionary.Place]) -> WireMessage {
            var result = WireMessage(message.name)
            for place in places {
                switch place {
                case .constant, .blank: continue
                case .legs:
                    let legs = message.group("contract")?.groups("comboLegs") ?? []
                    result.set(legs.map { leg in
                        carried(leg, ["conId", "ratio", "action", "exchange"].map { .field($0) })
                    }.wireValue, at: "contract.comboLegs")
                case .field(let path), .values(let path):
                    if let value = message.value(at: path) { result.set(value, at: path) }
                case .groups(let path, let inner):
                    guard case .many(let values)? = message.value(at: path) else { continue }
                    result.set(.many(values.map { value in
                        if case .group(let group) = value { .group(carried(group, inner)) } else { value }
                    }), at: path)
                }
            }
            return result
        }

        private mutating func message(_ name: String) throws -> WireMessage {
            let layout = try #require(WireDictionary.layouts[name])
            var message = WireMessage(name)
            for field in layout.byNumber.sorted(by: { $0.key < $1.key }).map(\.value) {
                message[field.name] = field.isRepeated ? .many([try value(field, in: name), try value(field, in: name)]) : try value(field, in: name)
            }
            return message
        }

        private mutating func value(_ field: WireDictionary.Field, in owner: String) throws -> WireValue {
            last += 1
            // The only number the client turns into a kind while it reads: 3 a time, 6 a volume, 7 a change in percent.
            if owner == "OrderCondition", field.name == "type" { return .integer([3, 6, 7][last % 3]) }
            // The legs of a combination travel only with this kind of contract.
            if owner == "Contract", field.name == "secType" { return .text("BAG") }
            return switch field.kind {
            case .int32: .integer(Int64(last))
            case .int64: .integer(5_000_000_000 + Int64(last))
            case .flag: .flag(true)
            case .real: .real(Double(last) + 0.25)
            case .text: .text(String(last))
            case .pairs: .pairs(["key\(last)": "value\(last)"])
            case .group(let part): .group(try message(part))
            }
        }
    }

    /// What of `message` is not found in the client's value, by the names of its properties.
    private static func differences(_ message: WireMessage, _ value: Any?) -> [String] {
        let mirror = value.map { Mirror(reflecting: $0) }
        var properties: [String: Any] = [:]
        for case let (name?, value) in mirror?.children ?? .init([]) { properties[name] = value }
        return message.fields.sorted { $0.key < $1.key }.flatMap { field, wire -> [String] in
            let name = "\(message.name).\(field)"
            guard let property = properties[otherNames[name] ?? field] else { return absent.contains(name) ? [] : ["\(name) is not there"] }
            return differences(wire, property).map { "\(name): \($0)" }
        }
    }

    private static func differences(_ wire: WireValue, _ value: Any) -> [String] {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            guard let inner = mirror.children.first?.value else { return ["\(wire) is not set"] }
            return differences(wire, inner)
        }
        let expected: String
        switch wire {
        case .group(let group): return differences(group, value)
        case .many(let values):
            let children = mirror.children.map(\.value)
            guard children.count == values.count else { return ["\(children.count) instead of \(values.count)"] }
            return zip(values, children).flatMap { differences($0, $1) }
        case .text(let text): expected = text
        case .pairs(let pairs): expected = "\(pairs)"
        case .integer, .flag, .real: expected = wire.description
        }
        let found = (value as? any RawRepresentable).map { "\($0.rawValue)" } ?? "\(value)"
        return found == expected ? [] : ["\(found) instead of \(expected)"]
    }
}
