import Foundation
import Testing
import KeelDomain
import KeelWire
import KeelMock

@Suite("KeelWire T10 — Typed Classic and Protobuf Request and Event Message Schemas")
struct MessageSchemaTests {

    // MARK: - Round-Trip Helpers

    private func assertRequestProtoRoundTrip(
        _ request: IBRequest,
        serverVersion: IBServerVersion = .keelMaximum,
        expectedMessageId: Int? = nil
    ) throws -> IBWireMessageEnvelope {
        let envelope = try IBMessageCodec.encodeRequestEnvelope(request, serverVersion: serverVersion)
        #expect(envelope.encoding == .protobuf)
        if let expectedMessageId {
            #expect(envelope.messageId == expectedMessageId)
            #expect(envelope.rawMessageId == expectedMessageId + IBFrameCodec.protobufMessageIdOffset)
        } else {
            #expect(envelope.rawMessageId == envelope.messageId + IBFrameCodec.protobufMessageIdOffset)
        }
        let decodedFromEnvelope = try IBMessageCodec.decodeRequest(from: envelope, serverVersion: serverVersion)
        #expect(decodedFromEnvelope == request)

        let frame = try IBMessageCodec.encodeRequestFrame(request, serverVersion: serverVersion)
        let decodedFromFrame = try IBMessageCodec.decodeRequestFrame(frame, serverVersion: serverVersion)
        #expect(decodedFromFrame == request)
        return envelope
    }

    private func assertRequestClassicRoundTrip(
        _ request: IBRequest,
        serverVersion: IBServerVersion = IBServerVersion(200),
        requireExactMatch: Bool = true
    ) throws -> IBRequest {
        let frame1 = try IBMessageCodec.encodeRequestFrame(
            request,
            serverVersion: serverVersion,
            encodingOverride: .classic
        )
        let decoded1 = try IBMessageCodec.decodeRequestFrame(frame1, serverVersion: serverVersion)
        if requireExactMatch {
            #expect(decoded1 == request)
        }
        let frame2 = try IBMessageCodec.encodeRequestFrame(
            decoded1,
            serverVersion: serverVersion,
            encodingOverride: .classic
        )
        #expect(frame2 == frame1)
        let decoded2 = try IBMessageCodec.decodeRequestFrame(frame2, serverVersion: serverVersion)
        #expect(decoded2 == decoded1)
        return decoded1
    }

    private func assertEventProtoRoundTrip(
        _ event: IBEvent,
        serverVersion: IBServerVersion = .keelMaximum,
        expectedMessageId: Int? = nil
    ) throws -> IBWireMessageEnvelope {
        let envelope = try IBMessageCodec.encodeEventEnvelope(event, serverVersion: serverVersion)
        #expect(envelope.encoding == .protobuf)
        if let expectedMessageId {
            #expect(envelope.messageId == expectedMessageId)
            #expect(envelope.rawMessageId == expectedMessageId + IBFrameCodec.protobufMessageIdOffset)
        } else {
            #expect(envelope.rawMessageId == envelope.messageId + IBFrameCodec.protobufMessageIdOffset)
        }
        let decodedFromEnvelope = try IBMessageCodec.decodeEvent(from: envelope, serverVersion: serverVersion)
        #expect(decodedFromEnvelope == event)

        let frame = try IBMessageCodec.encodeEventFrame(event, serverVersion: serverVersion)
        let decodedFromFrame = try IBMessageCodec.decodeEventFrame(frame, serverVersion: serverVersion)
        #expect(decodedFromFrame == event)
        return envelope
    }

    private func assertEventClassicRoundTrip(
        _ event: IBEvent,
        serverVersion: IBServerVersion = IBServerVersion(200),
        requireExactMatch: Bool = true
    ) throws -> IBEvent {
        let frame1 = try IBMessageCodec.encodeEventFrame(
            event,
            serverVersion: serverVersion,
            encodingOverride: .classic
        )
        let decoded1 = try IBMessageCodec.decodeEventFrame(frame1, serverVersion: serverVersion)
        if requireExactMatch {
            #expect(decoded1 == event)
        }
        let frame2 = try IBMessageCodec.encodeEventFrame(
            decoded1,
            serverVersion: serverVersion,
            encodingOverride: .classic
        )
        #expect(frame2 == frame1)
        let decoded2 = try IBMessageCodec.decodeEventFrame(frame2, serverVersion: serverVersion)
        #expect(decoded2 == decoded1)
        return decoded1
    }

    // MARK: - 1. Golden Byte-Level Frames & Sparse Protobuf Field Omission

    @Test("Golden byte-level frames, +200 Protobuf rawMsgId offset, sparse field omission, and explicit false transmit")
    func goldenBytesAndSparseOmission() throws {
        // Compact stack layout check: indirect large cases keep IBRequest & IBEvent small for hot-path tick streams
        #expect(MemoryLayout<IBRequest>.size < 256)
        #expect(MemoryLayout<IBEvent>.size < 256)

        // 1. StartApi (msgId 71 -> rawMsgId 271 = 0x0000010F), clientId = 7, optionalCapabilities = nil (zero bytes for tag 2)
        let startReq = IBRequest.startApi(IBStartApiRequest(clientId: 7, optionalCapabilities: nil))
        let startFrame = try IBMessageCodec.encodeRequestFrame(startReq, serverVersion: 228)
        #expect(
            startFrame == Data([
                0x00, 0x00, 0x00, 0x06, // payload length = 6
                0x00, 0x00, 0x01, 0x0F, // rawMsgId = 271
                0x08, 0x07              // field 1 varint = 7
            ])
        )
        #expect(try IBMessageCodec.decodeRequestFrame(startFrame, serverVersion: 228) == startReq)

        // StartApi with optionalCapabilities "+PACEAPI" emits tag 2 (0x12, length 0x08, ASCII)
        let startWithCaps = IBRequest.startApi(IBStartApiRequest(clientId: 7, optionalCapabilities: "+PACEAPI"))
        let startWithCapsFrame = try IBMessageCodec.encodeRequestFrame(startWithCaps, serverVersion: 228)
        #expect(
            startWithCapsFrame == Data([
                0x00, 0x00, 0x00, 0x10, // payload length = 16
                0x00, 0x00, 0x01, 0x0F, // rawMsgId = 271
                0x08, 0x07,             // field 1 varint = 7
                0x12, 0x08,             // field 2 string len = 8
                0x2B, 0x50, 0x41, 0x43, 0x45, 0x41, 0x50, 0x49 // "+PACEAPI"
            ])
        )
        #expect(try IBMessageCodec.decodeRequestFrame(startWithCapsFrame, serverVersion: 228) == startWithCaps)

        // 2. NextValidId (msgId 9 -> rawMsgId 209 = 0x000000D1), orderId = 42 (0x2A)
        let nextValid = IBEvent.nextValidId(IBNextValidIdEvent(orderId: 42))
        let nextValidFrame = try IBMessageCodec.encodeEventFrame(nextValid, serverVersion: 228)
        #expect(
            nextValidFrame == Data([
                0x00, 0x00, 0x00, 0x06,
                0x00, 0x00, 0x00, 0xD1,
                0x08, 0x2A
            ])
        )
        #expect(try IBMessageCodec.decodeEventFrame(nextValidFrame, serverVersion: 228) == nextValid)

        // 3. ManagedAccounts (msgId 15 -> rawMsgId 215 = 0x000000D7), accountsList = "DU0000000"
        let managed = IBEvent.managedAccounts(IBManagedAccountsEvent(accountsList: "DU0000000"))
        let managedFrame = try IBMessageCodec.encodeEventFrame(managed, serverVersion: 228)
        #expect(
            managedFrame == Data([
                0x00, 0x00, 0x00, 0x0F, // 4 + 2 + 9 = 15
                0x00, 0x00, 0x00, 0xD7, // rawMsgId = 215
                0x0A, 0x09,             // field 1 string len = 9
                0x44, 0x55, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30
            ])
        )
        #expect(try IBMessageCodec.decodeEventFrame(managedFrame, serverVersion: 228) == managed)

        // 4. Parameterless messages emit exact 0-byte Protobuf bodies (4-byte length = 4, 4-byte rawMsgId)
        let openEndFrame = try IBMessageCodec.encodeEventFrame(.openOrdersEnd, serverVersion: 228)
        #expect(openEndFrame == Data([0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0xFD])) // 53 + 200 = 253
        #expect(try IBMessageCodec.decodeEventFrame(openEndFrame, serverVersion: 228) == .openOrdersEnd)

        let completedEndFrame = try IBMessageCodec.encodeEventFrame(.completedOrdersEnd, serverVersion: 228)
        #expect(completedEndFrame == Data([0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x01, 0x2E])) // 102 + 200 = 302
        #expect(try IBMessageCodec.decodeEventFrame(completedEndFrame, serverVersion: 228) == .completedOrdersEnd)

        let reqTimeFrame = try IBMessageCodec.encodeRequestFrame(.reqCurrentTime, serverVersion: 228)
        #expect(reqTimeFrame == Data([0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0xF9])) // 49 + 200 = 249
        #expect(try IBMessageCodec.decodeRequestFrame(reqTimeFrame, serverVersion: 228) == .reqCurrentTime)

        // 5. Minimal what-if PlaceOrder: unset optional fields emit zero bytes, while explicit transmit=false
        //    (Order tag 66 -> wire key (66 << 3)|0 = 528 = [0x90, 0x04], value 0x00) MUST be emitted!
        let minimalContract = IBWireContract(symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
        let whatIfOrder = IBWireOrder(
            action: "BUY",
            totalQuantity: Decimal(10),
            orderType: "LMT",
            lmtPrice: 185.50,
            tif: "DAY",
            whatIf: true,
            transmit: false
        )
        let placeWhatIf = IBRequest.placeOrder(
            IBPlaceOrderRequest(orderId: 101, contract: minimalContract, order: whatIfOrder)
        )
        let placeEnvelope = try assertRequestProtoRoundTrip(placeWhatIf, serverVersion: 228, expectedMessageId: 3)
        // Sparse payload stays compact (< 64 bytes despite 147 schema tags on IBWireOrder) and contains [0x90, 0x04, 0x00]
        #expect(placeEnvelope.body.count < 64)
        #expect(placeEnvelope.body.ranges(of: Data([0x90, 0x04, 0x00])).count == 1)
    }

    // MARK: - 2. Session, Handshake, Error Codes, and Config (108..111)

    @Test("Session requests/events, error classifications (165, 2152, 10378, 201, 321), and Config/UpdateConfig version gates")
    func sessionErrorAndConfigSchemas() throws {
        // Outgoing session requests (Protobuf @ 228 & Classic @ 200)
        for req: (IBRequest, Int) in [
            (.startApi(IBStartApiRequest(clientId: 11, optionalCapabilities: "+PACEAPI")), 71),
            (.reqIds(IBIdsRequest(numIds: 1)), 8),
            (.reqCurrentTime, 49),
            (.reqCurrentTimeInMillis, 105),
            (.setServerLogLevel(IBSetServerLogLevelRequest(logLevel: 2)), 14),
            (.reqUserInfo(IBUserInfoRequest(reqId: 901)), 104)
        ] {
            _ = try assertRequestProtoRoundTrip(req.0, serverVersion: 228, expectedMessageId: req.1)
            _ = try assertRequestClassicRoundTrip(req.0, serverVersion: 200)
        }

        // Incoming session events (Protobuf @ 228 & Classic @ 200)
        let managedMulti = IBManagedAccountsEvent(accounts: ["DU0000000", "DU0000001"])
        #expect(managedMulti.accounts == ["DU0000000", "DU0000001"])

        for ev: (IBEvent, Int) in [
            (.nextValidId(IBNextValidIdEvent(orderId: 1_000_000_000)), 9),
            (.managedAccounts(managedMulti), 15),
            (.currentTime(IBCurrentTimeEvent(currentTime: 1_766_400_000)), 49),
            (.currentTimeInMillis(IBCurrentTimeInMillisEvent(currentTimeInMillis: 1_766_400_000_123)), 109),
            (.userInfo(IBUserInfoEvent(reqId: 901, whiteBrandingId: "KEEL")), 107)
        ] {
            _ = try assertEventProtoRoundTrip(ev.0, serverVersion: 228, expectedMessageId: ev.1)
            _ = try assertEventClassicRoundTrip(ev.0, serverVersion: 200)
        }

        // CurrentTimeInMillis server-version gate (sv >= 197)
        #expect(
            throws: IBMessageSchemaError.messageRequiresServerVersion(
                message: "REQ_CURRENT_TIME_IN_MILLIS",
                required: .currentTimeInMillis,
                actual: 196
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(.reqCurrentTimeInMillis, serverVersion: 196)
        }
        #expect(
            throws: IBMessageSchemaError.messageRequiresServerVersion(
                message: "CURRENT_TIME_IN_MILLIS",
                required: .currentTimeInMillis,
                actual: 196
            )
        ) {
            _ = try IBMessageCodec.encodeEventFrame(
                .currentTimeInMillis(IBCurrentTimeInMillisEvent(currentTimeInMillis: 1)),
                serverVersion: 196
            )
        }

        // ErrorMessage (IN 4 / 204): 165 empty scanner, 2152 depth note, 10378 Early+Day, 201 order reject JSON, 321 Read-Only
        let scannerEmptyErr = IBErrorMessageEvent(
            id: 301,
            errorTime: 1_766_400_010_000,
            errorCode: 165,
            errorMsg: "Historical Market Data Service query message:no items retrieved"
        )
        #expect(scannerEmptyErr.isEmptyScannerResult)
        #expect(!scannerEmptyErr.isDepthUnsubscribedExchangeNote)

        let depthNoteErr = IBErrorMessageEvent(
            id: 302,
            errorTime: 1_766_400_011_000,
            errorCode: 2152,
            errorMsg: "Exchanges - Depth: IEX; Top: BYX; PEARL; Need additional market data permissions - Depth: BATS; NYSE; ARCA; "
        )
        #expect(depthNoteErr.isDepthUnsubscribedExchangeNote)
        #expect(!depthNoteErr.isEmptyScannerResult)

        let earlyTifErr = IBErrorMessageEvent(
            id: 303,
            errorTime: 1_766_400_012_000,
            errorCode: 10378,
            errorMsg: "Overnight/Early session orders only support Overnight+Day TIF"
        )
        let rejectWithJsonErr = IBErrorMessageEvent(
            id: 304,
            errorTime: 1_766_400_013_000,
            errorCode: 201,
            errorMsg: "Order rejected - reason:YOUR ORDER IS NOT ACCEPTED.",
            advancedOrderRejectJson: "{\"code\":201,\"account\":\"DU0000000\"}"
        )
        let readOnlyErr = IBErrorMessageEvent(
            id: -1,
            errorTime: 1_766_400_014_000,
            errorCode: 321,
            errorMsg: "Error validating request.-'bS' : cause - API interface is currently in Read-Only mode."
        )

        for err in [scannerEmptyErr, depthNoteErr, earlyTifErr, rejectWithJsonErr, readOnlyErr] {
            _ = try assertEventProtoRoundTrip(.errorMessage(err), serverVersion: 228, expectedMessageId: 4)
            _ = try assertEventClassicRoundTrip(.errorMessage(err), serverVersion: 200)
        }

        // Classic ErrorMessage at sv 190 (< sv 194 MIN_SERVER_VER_ERROR_TIME) omits errorTime cleanly
        let pre194Err = IBErrorMessageEvent(id: 55, errorTime: nil, errorCode: 354, errorMsg: "Requested market data is not subscribed.")
        _ = try assertEventClassicRoundTrip(.errorMessage(pre194Err), serverVersion: 190)

        // ConfigRequest (OUT 108 / 308, sv >= 219) & ConfigResponse (IN 110 / 310, sv >= 219)
        let reqCfg = IBRequest.reqConfig(IBConfigRequest(reqId: 801))
        _ = try assertRequestProtoRoundTrip(reqCfg, serverVersion: 219, expectedMessageId: 108)
        _ = try assertRequestProtoRoundTrip(reqCfg, serverVersion: 228, expectedMessageId: 108)

        let lockCfg = IBLockAndExitConfig(
            autoLogoffTime: "11:45",
            autoLogoffPeriod: "PM",
            autoLogoffType: "restart"
        )
        let msgCfg = IBMessageConfig(id: 12, title: "Confirm Order", message: "Bypass confirmation", enabled: false)
        let settingsCfg = IBApiSettingsConfig(
            readOnlyApi: false,
            totalQuantityForMutualFunds: false,
            downloadOpenOrdersOnConnection: true,
            includeVirtualFxPositions: false,
            prepareDailyPnL: true,
            sendStatusUpdatesForVolatilityOrders: true,
            encodeApiMessages: "osCodepage",
            socketPort: 4011,
            useNegativeAutoRange: false,
            createApiMessageLogFile: true,
            includeMarketDataInLogFile: false,
            exposeTradingScheduleToApi: true,
            splitInsuredDepositFromCashBalance: true,
            sendZeroPositionsForTodayOnly: false,
            letApiAccountRequestsSwitchSubscription: true,
            useAccountGroupsWithAllocationMethods: true,
            loggingLevel: "error",
            masterClientId: 0,
            bulkDataTimeout: 30,
            componentExchSeparator: "/",
            roundAccountValuesToNearestWholeNumber: false,
            showAdvancedOrderRejectInUi: true,
            rejectMessagesAboveMaxRate: true,
            maintainConnectionOnIncorrectFields: true,
            compatibilityModeNasdaqStocks: false,
            sendInstrumentTimezone: "utc",
            sendForexDataInCompatibilityMode: false,
            maintainAndResubmitOrdersOnReconnect: true,
            historicalDataMaxSize: 500,
            autoReportNettingEventContractTrades: false,
            optionExerciseRequestType: "final",
            allowLocalhostOnly: true,
            trustedIPs: ["127.0.0.1"]
        )
        let precautionsCfg = IBApiPrecautionsConfig(
            bypassOrderPrecautions: false,
            bypassBondWarning: false,
            bypassNegativeYieldConfirmation: false,
            bypassCalledBondWarning: false,
            bypassSameActionPairTradeWarning: false,
            bypassFlaggedAccountsWarning: false,
            bypassRedirectOrderWarning: false,
            bypassNoOverfillProtection: false
        )
        let smartRoutingCfg = IBOrdersSmartRoutingConfig(
            seekPriceImprovement: true,
            preOpenReroute: false,
            doNotRouteToDarkPools: false,
            defaultAlgorithm: "Adaptive"
        )
        let cfgResp = IBEvent.configResponse(
            IBConfigResponseEvent(
                reqId: 801,
                lockAndExit: lockCfg,
                messages: [msgCfg],
                api: IBApiConfig(precautions: precautionsCfg, settings: settingsCfg),
                orders: IBOrdersConfig(smartRouting: smartRoutingCfg)
            )
        )
        _ = try assertEventProtoRoundTrip(cfgResp, serverVersion: 219, expectedMessageId: 110)
        _ = try assertEventProtoRoundTrip(cfgResp, serverVersion: 228, expectedMessageId: 110)

        // UpdateConfigRequest (OUT 109 / 309, sv >= 221) & UpdateConfigResponse (IN 111 / 311, sv >= 221)
        let warning = IBUpdateConfigWarning(messageId: 12, title: "Precaution", message: "Requires confirmation")
        let updateReq = IBRequest.updateConfig(
            IBUpdateConfigRequest(
                reqId: 802,
                lockAndExit: lockCfg,
                messages: [msgCfg],
                api: IBApiConfig(
                    precautions: precautionsCfg,
                    settings: IBApiSettingsConfig(
                        readOnlyApi: false,
                        prepareDailyPnL: true,
                        exposeTradingScheduleToApi: true,
                        maintainAndResubmitOrdersOnReconnect: true
                    )
                ),
                orders: IBOrdersConfig(smartRouting: smartRoutingCfg),
                acceptedWarnings: [warning],
                resetAPIOrderSequence: false
            )
        )
        _ = try assertRequestProtoRoundTrip(updateReq, serverVersion: 221, expectedMessageId: 109)
        _ = try assertRequestProtoRoundTrip(updateReq, serverVersion: 228, expectedMessageId: 109)

        let updateResp = IBEvent.updateConfigResponse(
            IBUpdateConfigResponseEvent(
                reqId: 802,
                status: "success",
                message: "Configuration updated",
                changedFields: ["api.settings.prepareDailyPnL", "api.settings.exposeTradingScheduleToApi"],
                errors: [],
                warnings: [warning]
            )
        )
        _ = try assertEventProtoRoundTrip(updateResp, serverVersion: 221, expectedMessageId: 111)
        _ = try assertEventProtoRoundTrip(updateResp, serverVersion: 228, expectedMessageId: 111)

        // Version & Classic-rejection gates for Config (sv 219) and UpdateConfig (sv 221)
        #expect(
            throws: IBMessageSchemaError.messageRequiresServerVersion(
                message: "REQ_CONFIG",
                required: .config,
                actual: 218
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(reqCfg, serverVersion: 218)
        }
        #expect(throws: IBMessageSchemaError.protobufOnlyMessage(message: "REQ_CONFIG", messageId: 108)) {
            _ = try IBMessageCodec.encodeRequestFrame(reqCfg, serverVersion: 228, encodingOverride: .classic)
        }
        #expect(
            throws: IBMessageSchemaError.messageRequiresServerVersion(
                message: "UPDATE_CONFIG",
                required: .updateConfig,
                actual: 220
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(updateReq, serverVersion: 220)
        }
        #expect(throws: IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG", messageId: 109)) {
            _ = try IBMessageCodec.encodeRequestFrame(updateReq, serverVersion: 228, encodingOverride: .classic)
        }
        #expect(throws: IBMessageSchemaError.protobufOnlyMessage(message: "CONFIG_RESPONSE", messageId: 110)) {
            _ = try IBMessageCodec.encodeEventFrame(cfgResp, serverVersion: 228, encodingOverride: .classic)
        }
        #expect(throws: IBMessageSchemaError.protobufOnlyMessage(message: "UPDATE_CONFIG_RESPONSE", messageId: 111)) {
            _ = try IBMessageCodec.encodeEventFrame(updateResp, serverVersion: 228, encodingOverride: .classic)
        }
    }

    // MARK: - 3. Contracts, Search, Option Chains (Packed Strikes), and Market Rules

    @Test("Contract requests/events, domain Contract bridge, packed/unpacked SecDefOptParameter strikes, and MarketRule")
    func contractSchemas() throws {
        // Domain Contract -> IBWireContract conversion across Stock, ETF, Option, Index, and BAG
        let domainStock = try Contract.stock("AAPL", conId: 265598, name: "Apple Inc.", primaryExchange: "NASDAQ")
        let wireStock = IBWireContract(domainContract: domainStock)
        #expect(wireStock.conId == 265598)
        #expect(wireStock.symbol == "AAPL")
        #expect(wireStock.secType == "STK")
        #expect(wireStock.primaryExch == "NASDAQ")

        let domainEtf = try Contract.etf("SPY", conId: 756733, name: "SPDR S&P 500 ETF Trust", primaryExchange: "ARCA")
        let wireEtf = IBWireContract(domainContract: domainEtf)
        #expect(wireEtf.secType == "STK") // IB encodes US ETFs as STK on the wire

        let domainOption = try Contract.option(
            underlying: "AAPL",
            expiry: "20270115",
            strike: 190.0,
            right: .call,
            conId: 68123456
        )
        let wireOption = IBWireContract(domainContract: domainOption)
        #expect(wireOption.secType == "OPT")
        #expect(wireOption.lastTradeDateOrContractMonth == "20270115")
        #expect(wireOption.strike == 190.0)
        #expect(wireOption.right == "C")
        #expect(wireOption.multiplier == 100.0)

        let domainIndex = try Contract.index("SPX", conId: 416904, name: "S&P 500 Stock Index", exchange: "CBOE")
        let wireIndex = IBWireContract(domainContract: domainIndex)
        #expect(wireIndex.secType == "IND")
        #expect(wireIndex.exchange == "CBOE")

        let domainComboLegs = [
            try ComboOrderLeg(conId: 68123456, ratio: 1, side: .buy, exchange: "SMART"),
            try ComboOrderLeg(conId: 68123499, ratio: 1, side: .sell, exchange: "SMART")
        ]
        let wireBag = IBWireContract(domainContract: domainStock, comboLegs: domainComboLegs)
        #expect(wireBag.secType == "BAG")
        #expect(wireBag.comboLegs.count == 2)
        #expect(wireBag.comboLegs[0].action == "BUY")
        #expect(wireBag.comboLegs[1].action == "SELL")

        // Contract requests (Protobuf @ 228 & Classic @ 200 / 215)
        let reqContract = IBRequest.reqContractData(
            IBContractDataRequest(reqId: 401, contract: wireOption)
        )
        _ = try assertRequestProtoRoundTrip(reqContract, serverVersion: 228, expectedMessageId: 9)
        _ = try assertRequestClassicRoundTrip(reqContract, serverVersion: 200)

        let cancelContract = IBRequest.cancelContractData(IBCancelContractDataRequest(reqId: 401))
        _ = try assertRequestProtoRoundTrip(cancelContract, serverVersion: 228, expectedMessageId: 106)
        _ = try assertRequestProtoRoundTrip(cancelContract, serverVersion: 215, expectedMessageId: 106)
        #expect(
            throws: IBMessageSchemaError.messageRequiresServerVersion(
                message: "CANCEL_CONTRACT_DATA",
                required: .cancelContractData,
                actual: 214
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(cancelContract, serverVersion: 214)
        }

        let reqSymbols = IBRequest.reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: 402, pattern: "AAP"))
        _ = try assertRequestProtoRoundTrip(reqSymbols, serverVersion: 228, expectedMessageId: 81)
        _ = try assertRequestClassicRoundTrip(reqSymbols, serverVersion: 200)

        let reqOptParams = IBRequest.reqSecDefOptParams(
            IBSecDefOptParamsRequest(reqId: 403, underlyingSymbol: "AAPL", futFopExchange: "", underlyingSecType: "STK", underlyingConId: 265598)
        )
        _ = try assertRequestProtoRoundTrip(reqOptParams, serverVersion: 228, expectedMessageId: 78)
        _ = try assertRequestClassicRoundTrip(reqOptParams, serverVersion: 200)

        let reqRule = IBRequest.reqMarketRule(IBMarketRuleRequest(marketRuleId: 26))
        _ = try assertRequestProtoRoundTrip(reqRule, serverVersion: 228, expectedMessageId: 91)
        _ = try assertRequestClassicRoundTrip(reqRule, serverVersion: 200)

        // ContractData (IN 10 / 210) with recorded GATEWAY-FACTS.md US stock & option hours and decimal increments
        let stockDetails = IBWireContractDetails(
            marketName: "NMS",
            minTick: Decimal(string: "0.01"),
            orderTypes: "ACTIVETIM,AD,ADJUST,ALERT,ALLOC,DAY,GAT,GTC,GTD,LMT,LIT,LOC,MIT,MKT,MOC,MTL,NGARK,REL,SNAPMID,SNAPMKT,STP,STPLMT,TRAIL,TRAILLIT,TRAILLMT,TRAILMIT,WHATIF",
            validExchanges: "SMART,AMEX,NYSE,CBOE,PHLX,ISE,CHX,ARCA,NASDAQ,BATS,IEX,MEMX,OVERNIGHT",
            priceMagnifier: 1,
            underConId: 0,
            longName: "APPLE INC",
            contractMonth: nil,
            industry: "Technology",
            category: "Computers",
            subcategory: "Computers",
            timeZoneId: "US/Eastern",
            tradingHours: "20261221:0400-20261221:2000;20261222:0400-20261222:2000",
            liquidHours: "20261221:0930-20261221:1600;20261222:0930-20261222:1600",
            aggGroup: 1,
            marketRuleIds: "26,26,26",
            stockType: "COMMON",
            minSize: Decimal(string: "0.0001"),
            sizeIncrement: Decimal(string: "0.0001"),
            suggestedSizeIncrement: Decimal(100),
            ineligibilityReasonList: [IBWireIneligibilityReason(id: "INFO1", description: "Eligibility note")]
        )
        let contractDataEvent = IBEvent.contractData(
            IBContractDataEvent(reqId: 401, contract: wireStock, contractDetails: stockDetails)
        )
        _ = try assertEventProtoRoundTrip(contractDataEvent, serverVersion: 228, expectedMessageId: 10)
        _ = try assertEventClassicRoundTrip(contractDataEvent, serverVersion: 200)

        let contractEndEvent = IBEvent.contractDataEnd(IBContractDataEndEvent(reqId: 401))
        _ = try assertEventProtoRoundTrip(contractEndEvent, serverVersion: 228, expectedMessageId: 52)
        _ = try assertEventClassicRoundTrip(contractEndEvent, serverVersion: 200)

        // SymbolSamples (IN 79 / 279)
        let samplesEvent = IBEvent.symbolSamples(
            IBSymbolSamplesEvent(
                reqId: 402,
                contractDescriptions: [
                    IBWireContractDescription(
                        contract: IBWireContract(
                            conId: 265598,
                            symbol: "AAPL",
                            secType: "STK",
                            primaryExch: "NASDAQ",
                            currency: "USD",
                            description: "APPLE INC",
                            issuerId: "ISS1"
                        ),
                        derivativeSecTypes: ["OPT", "WAR"]
                    )
                ]
            )
        )
        _ = try assertEventProtoRoundTrip(samplesEvent, serverVersion: 228, expectedMessageId: 79)
        let classicSamples = try assertEventClassicRoundTrip(samplesEvent, serverVersion: 200, requireExactMatch: false)
        if case .symbolSamples(let decodedSamples) = classicSamples {
            #expect(decodedSamples.contractDescriptions.first?.contract.symbol == "AAPL")
            #expect(decodedSamples.contractDescriptions.first?.contract.primaryExch == "NASDAQ")
            #expect(decodedSamples.contractDescriptions.first?.derivativeSecTypes == ["OPT", "WAR"])
        } else {
            Issue.record("Expected symbolSamples")
        }

        // SecDefOptParameter (IN 75 / 275): packed strikes tag 7 + unpacked fallback decode
        let secDefEvent = IBSecDefOptParameterEvent(
            reqId: 403,
            exchange: "SMART",
            underlyingConId: 265598,
            tradingClass: "AAPL",
            multiplier: "100",
            expirations: ["20270115", "20270219"],
            strikes: [180.0, 185.0, 190.0, 195.0]
        )
        _ = try assertEventProtoRoundTrip(.secDefOptParameter(secDefEvent), serverVersion: 228, expectedMessageId: 75)
        _ = try assertEventClassicRoundTrip(.secDefOptParameter(secDefEvent), serverVersion: 200)

        // Verify unpacked repeated double strikes (wireType .fixed64 on field 7) also decode cleanly
        var unpackedWriter = ProtoWriter()
        unpackedWriter.writeInt32(fieldNumber: 1, 403)
        unpackedWriter.writeString(fieldNumber: 2, "SMART")
        unpackedWriter.writeInt32(fieldNumber: 3, 265598)
        unpackedWriter.writeString(fieldNumber: 4, "AAPL")
        unpackedWriter.writeString(fieldNumber: 5, "100")
        unpackedWriter.writeString(fieldNumber: 6, "20270115")
        unpackedWriter.writeDouble(fieldNumber: 7, 182.5)
        unpackedWriter.writeDouble(fieldNumber: 7, 187.5)
        var unpackedReader = ProtoReader(data: unpackedWriter.data)
        let decodedUnpacked = try IBSecDefOptParameterEvent.decodeProto(from: &unpackedReader)
        #expect(decodedUnpacked.strikes == [182.5, 187.5])

        let secDefEnd = IBEvent.secDefOptParameterEnd(IBSecDefOptParameterEndEvent(reqId: 403))
        _ = try assertEventProtoRoundTrip(secDefEnd, serverVersion: 228, expectedMessageId: 76)
        _ = try assertEventClassicRoundTrip(secDefEnd, serverVersion: 200)

        // MarketRule (IN 93 / 293)
        let ruleEvent = IBEvent.marketRule(
            IBMarketRuleEvent(
                marketRuleId: 26,
                priceIncrements: [
                    IBWirePriceIncrement(lowEdge: 0.0, increment: 0.01)
                ]
            )
        )
        _ = try assertEventProtoRoundTrip(ruleEvent, serverVersion: 228, expectedMessageId: 93)
        _ = try assertEventClassicRoundTrip(ruleEvent, serverVersion: 200)
    }

    // MARK: - 4. Market Data, Sentinels, Fractional Sizes, Depth, Tick-by-Tick, and Option Calc

    @Test("Market data requests/events, -1 no-quote sentinel, fractional TickSize, -2/DBL_MAX uncomputed greeks, depth, and TickByTick")
    func marketDataSchemas() throws {
        let aapl = IBWireContract(conId: 265598, symbol: "AAPL", secType: "STK", exchange: "SMART", primaryExch: "NASDAQ", currency: "USD")
        let aaplCall = IBWireContract(
            conId: 68123456,
            symbol: "AAPL",
            secType: "OPT",
            lastTradeDateOrContractMonth: "20270115",
            strike: 190.0,
            right: "C",
            multiplier: 100.0,
            exchange: "SMART",
            currency: "USD"
        )
        let bagContract = IBWireContract(
            symbol: "AAPL",
            secType: "BAG",
            exchange: "SMART",
            currency: "USD",
            comboLegs: [
                IBWireComboLeg(conId: 68123456, ratio: 1, action: "BUY", exchange: "SMART"),
                IBWireComboLeg(conId: 68123499, ratio: 1, action: "SELL", exchange: "SMART")
            ]
        )

        // Outgoing market data requests
        for req: (IBRequest, Int) in [
            (.reqMarketDataType(IBMarketDataTypeRequest(marketDataType: IBMarketDataType.delayed.rawValue)), 59),
            (.reqMktData(IBMarketDataRequest(reqId: 501, contract: aapl, genericTickList: "100,101,106,233,292", snapshot: false, regulatorySnapshot: false, marketDataOptions: ["XYZ": "1"])), 1),
            (.reqMktData(IBMarketDataRequest(reqId: 502, contract: bagContract, genericTickList: "", snapshot: false)), 1),
            (.cancelMktData(IBCancelMarketDataRequest(reqId: 501)), 2),
            (.reqMktDepth(IBMarketDepthRequest(reqId: 503, contract: aapl, numRows: 10, isSmartDepth: true, marketDepthOptions: ["SMART": "1"])), 10),
            (.cancelMktDepth(IBCancelMarketDepthRequest(reqId: 503, isSmartDepth: true)), 11),
            (.reqMktDepthExchanges, 82),
            (.reqSmartComponents(IBSmartComponentsRequest(reqId: 504, bboExchange: "a6")), 83),
            (.reqTickByTickData(IBTickByTickRequest(reqId: 505, contract: aapl, tickType: "AllLast", numberOfTicks: 0, ignoreSize: false)), 97),
            (.cancelTickByTickData(IBCancelTickByTickRequest(reqId: 505)), 98),
            (.calculateImpliedVolatility(IBCalculateImpliedVolatilityRequest(reqId: 506, contract: aaplCall, optionPrice: 6.20, underPrice: 185.40, impliedVolatilityOptions: ["IV": "1"])), 54),
            (.cancelCalculateImpliedVolatility(IBCancelCalculateImpliedVolatilityRequest(reqId: 506)), 56),
            (.calculateOptionPrice(IBCalculateOptionPriceRequest(reqId: 507, contract: aaplCall, volatility: 0.31, underPrice: 185.40, optionPriceOptions: ["OP": "1"])), 55),
            (.cancelCalculateOptionPrice(IBCancelCalculateOptionPriceRequest(reqId: 507)), 57)
        ] {
            _ = try assertRequestProtoRoundTrip(req.0, serverVersion: 228, expectedMessageId: req.1)
            _ = try assertRequestClassicRoundTrip(req.0, serverVersion: 200)
        }

        // TickPrice: normal live quote vs recorded GATEWAY-FACTS.md `-1` with `size == 0` ("no quote")
        let liveTickPrice = IBTickPriceEvent(
            reqId: 501,
            tickType: 1, // BID
            rawPrice: 185.42,
            size: Decimal(300),
            attrib: IBTickAttrib(canAutoExecute: true, pastLimit: false, preOpen: false)
        )
        #expect(liveTickPrice.tickKind == .bid)
        #expect(liveTickPrice.price == 185.42)
        #expect(!liveTickPrice.isNoQuote)
        _ = try assertEventProtoRoundTrip(.tickPrice(liveTickPrice), serverVersion: 228, expectedMessageId: 1)
        _ = try assertEventClassicRoundTrip(.tickPrice(liveTickPrice), serverVersion: 200)

        let noQuoteTick = IBTickPriceEvent(
            reqId: 501,
            tickType: 2, // ASK
            rawPrice: -1.0,
            size: Decimal(0),
            attrib: IBTickAttrib()
        )
        #expect(noQuoteTick.isNoQuote)
        #expect(noQuoteTick.price == nil)
        #expect(noQuoteTick.rawPrice == -1.0)
        _ = try assertEventProtoRoundTrip(.tickPrice(noQuoteTick), serverVersion: 228, expectedMessageId: 1)
        _ = try assertEventClassicRoundTrip(.tickPrice(noQuoteTick), serverVersion: 200)

        // Note: negative raw prices (such as `-1.0`) normalize to `nil` in `price` while preserving `rawPrice` on wire
        let negativeRawTick = IBTickPriceEvent(
            reqId: 502,
            tickType: 1,
            rawPrice: -1.25,
            size: Decimal(10),
            attrib: IBTickAttrib(canAutoExecute: true)
        )
        #expect(!negativeRawTick.isNoQuote)
        #expect(negativeRawTick.rawPrice == -1.25)

        // TickSize with fractional decimal volume ("93378.555271", GATEWAY-FACTS.md)
        let fractionalVol = try #require(Decimal(string: "93378.555271"))
        let tickSizeEv = IBTickSizeEvent(reqId: 501, tickType: IBTickType.volume.rawValue, size: fractionalVol)
        #expect(tickSizeEv.tickKind == .volume)
        #expect(IBTickType.delayedBid.isDelayed)
        #expect(!IBTickType.bid.isDelayed)
        _ = try assertEventProtoRoundTrip(.tickSize(tickSizeEv), serverVersion: 228, expectedMessageId: 2)
        _ = try assertEventClassicRoundTrip(.tickSize(tickSizeEv), serverVersion: 200)

        // TickOptionComputation: valid negative delta (-0.45) & theta (-0.08) preserved; -1, -2, DBL_MAX normalized to nil
        let validGreeks = IBTickOptionComputationEvent(
            reqId: 501,
            tickType: IBTickType.modelOption.rawValue,
            tickAttrib: 1,
            impliedVol: 0.3125,
            delta: -0.4512,
            optPrice: 5.25,
            pvDividend: 0.12,
            gamma: 0.041,
            vega: 0.189,
            theta: -0.083,
            undPrice: 185.40
        )
        _ = try assertEventProtoRoundTrip(.tickOptionComputation(validGreeks), serverVersion: 228, expectedMessageId: 21)
        _ = try assertEventClassicRoundTrip(.tickOptionComputation(validGreeks), serverVersion: 200)

        // Construct raw Protobuf & Classic payloads containing IB's -1, -2, and DBL_MAX uncomputed sentinels
        var uncomputedProto = ProtoWriter()
        uncomputedProto.writeInt32(fieldNumber: 1, 501)
        uncomputedProto.writeInt32(fieldNumber: 2, IBTickType.bidOptionComputation.rawValue)
        uncomputedProto.writeInt32(fieldNumber: 3, 0)
        uncomputedProto.writeDouble(fieldNumber: 4, -1.0) // impliedVol uncomputed
        uncomputedProto.writeDouble(fieldNumber: 5, -2.0) // delta uncomputed
        uncomputedProto.writeDouble(fieldNumber: 6, -1.0) // optPrice uncomputed
        uncomputedProto.writeDouble(fieldNumber: 7, Double.greatestFiniteMagnitude) // pvDividend DBL_MAX
        uncomputedProto.writeDouble(fieldNumber: 8, -2.0) // gamma uncomputed
        uncomputedProto.writeDouble(fieldNumber: 9, -2.0) // vega uncomputed
        uncomputedProto.writeDouble(fieldNumber: 10, -2.0) // theta uncomputed
        uncomputedProto.writeDouble(fieldNumber: 11, Double.greatestFiniteMagnitude) // undPrice DBL_MAX
        var uncomputedProtoReader = ProtoReader(data: uncomputedProto.data)
        let decodedProtoUncomputed = try IBTickOptionComputationEvent.decodeProto(from: &uncomputedProtoReader)
        #expect(decodedProtoUncomputed.impliedVol == nil)
        #expect(decodedProtoUncomputed.delta == nil)
        #expect(decodedProtoUncomputed.optPrice == nil)
        #expect(decodedProtoUncomputed.pvDividend == nil)
        #expect(decodedProtoUncomputed.gamma == nil)
        #expect(decodedProtoUncomputed.vega == nil)
        #expect(decodedProtoUncomputed.theta == nil)
        #expect(decodedProtoUncomputed.undPrice == nil)

        let unsetDblStr = String(IBWireSentinels.unsetDouble)
        let uncomputedClassicData = try ClassicFieldCodec.encodeFields([
            "501", "10", "0",
            "-1.0", "-2.0", "-1.0", unsetDblStr,
            "-2.0", "-2.0", "-2.0", unsetDblStr
        ])
        var uncomputedClassicReader = ClassicFieldReader(data: uncomputedClassicData)
        let decodedClassicUncomputed = try IBTickOptionComputationEvent.decodeClassic(from: &uncomputedClassicReader)
        #expect(decodedClassicUncomputed == decodedProtoUncomputed)

        // Remaining market data events (Generic, String, ReqParams, SnapshotEnd, MarketDataType, Depth L1/L2, DepthExchanges, SmartComponents, TickByTick, Reroute)
        let depthRow = IBMarketDepthRow(
            position: 0,
            operation: IBDepthOperation.insert.rawValue,
            side: IBDepthSide.bid.rawValue,
            price: 185.41,
            size: Decimal(200),
            marketMaker: "NSDQ",
            isSmartDepth: true
        )
        for ev: (IBEvent, Int) in [
            (.marketDataType(IBMarketDataTypeEvent(reqId: 501, marketDataType: IBMarketDataType.delayed.rawValue)), 58),
            (.tickGeneric(IBTickGenericEvent(reqId: 501, tickType: IBTickType.halted.rawValue, value: 0.0)), 45),
            (.tickString(IBTickStringEvent(reqId: 501, tickType: IBTickType.lastTimestamp.rawValue, value: "1766400000")), 46),
            (.tickReqParams(IBTickReqParamsEvent(reqId: 501, minTick: Decimal(string: "0.01"), bboExchange: "a6", snapshotPermissions: 3)), 81),
            (.tickSnapshotEnd(IBTickSnapshotEndEvent(reqId: 501)), 57),
            (.marketDepth(IBMarketDepthEvent(reqId: 503, isLevel2: false, row: IBMarketDepthRow(position: 1, operation: IBDepthOperation.update.rawValue, side: IBDepthSide.ask.rawValue, price: 185.43, size: Decimal(500), marketMaker: nil, isSmartDepth: nil))), 12),
            (.marketDepth(IBMarketDepthEvent(reqId: 503, isLevel2: true, row: depthRow)), 13),
            (.marketDepthExchanges(IBMarketDepthExchangesEvent(descriptions: [IBDepthMarketDataDescription(exchange: "NASDAQ", secType: "STK", listingExch: "NASDAQ", serviceDataType: "Deep2", aggGroup: 1)])), 80),
            (.smartComponents(IBSmartComponentsEvent(reqId: 504, components: [IBSmartComponent(bitNumber: 1, exchange: "NYSE", exchangeLetter: "N")])), 82),
            (.tickByTick(IBTickByTickEvent(reqId: 505, payload: .trade(tickType: 2, tick: IBHistoricalTickLast(time: 1_766_400_000, attrib: IBTickAttribLast(pastLimit: true, unreported: false), price: 185.42, size: Decimal(string: "12.5"), exchange: "NASDAQ", specialConditions: "F")))), 99),
            (.tickByTick(IBTickByTickEvent(reqId: 505, payload: .bidAsk(IBHistoricalTickBidAsk(time: 1_766_400_001, attrib: IBTickAttribBidAsk(bidPastLow: true, askPastHigh: false), priceBid: 185.41, priceAsk: 185.43, sizeBid: Decimal(100), sizeAsk: Decimal(200))))), 99),
            (.tickByTick(IBTickByTickEvent(reqId: 505, payload: .midPoint(IBHistoricalTickMidPoint(time: 1_766_400_002, price: 185.42)))), 99),
            (.rerouteRequest(IBRerouteRequestEvent(reqId: 501, conId: 265598, exchange: "ISLAND", isDepth: false)), 91),
            (.rerouteRequest(IBRerouteRequestEvent(reqId: 503, conId: 265598, exchange: "ISLAND", isDepth: true)), 92)
        ] {
            _ = try assertEventProtoRoundTrip(ev.0, serverVersion: 228, expectedMessageId: ev.1)
            _ = try assertEventClassicRoundTrip(ev.0, serverVersion: 200)
        }
    }

    // MARK: - 5. History, Schedule, Scanners, and News (Headline Prefix Cleaning)

    @Test("Historical bars, schedule, real-time bars, histogram, historical ticks, scanners, and news headline metadata stripping")
    func historyScannerNewsSchemas() throws {
        let spy = IBWireContract(conId: 756733, symbol: "SPY", secType: "STK", exchange: "SMART", primaryExch: "ARCA", currency: "USD")

        var scannerSub = IBScannerSubscription(
            numberOfRows: 25,
            instrument: "STK",
            locationCode: "STK.US.MAJOR",
            scanCode: "TOP_PERC_GAIN",
            abovePrice: 5.0,
            belowPrice: 2000.0,
            aboveVolume: 100_000,
            marketCapAbove: 1_000_000_000.0
        )
        scannerSub.scannerSubscriptionOptions = ["SO": "1"]
        scannerSub.scannerSubscriptionFilterOptions = ["FO": "1"]

        // Outgoing history, scanner & news requests
        for req: (IBRequest, Int) in [
            (.reqHistoricalData(IBHistoricalDataRequest(reqId: 601, contract: spy, endDateTime: "20261222-16:00:00", barSizeSetting: "5 mins", duration: "5 D", useRTH: false, whatToShow: "TRADES", formatDate: 1, keepUpToDate: false, chartOptions: ["CH": "1"])), 20),
            (.cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: 601)), 25),
            (.reqRealTimeBars(IBRealTimeBarsRequest(reqId: 602, contract: spy, barSize: 5, whatToShow: "TRADES", useRTH: false, realTimeBarsOptions: ["RT": "1"])), 50),
            (.cancelRealTimeBars(IBCancelRealTimeBarsRequest(reqId: 602)), 51),
            (.reqHeadTimestamp(IBHeadTimestampRequest(reqId: 603, contract: spy, useRTH: true, whatToShow: "TRADES", formatDate: 1)), 87),
            (.cancelHeadTimestamp(IBCancelHeadTimestampRequest(reqId: 603)), 90),
            (.reqHistogramData(IBHistogramDataRequest(reqId: 604, contract: spy, useRTH: true, timePeriod: "3 days")), 88),
            (.cancelHistogramData(IBCancelHistogramDataRequest(reqId: 604)), 89),
            (.reqHistoricalTicks(IBHistoricalTicksRequest(reqId: 605, contract: spy, startDateTime: "20261222 09:30:00 US/Eastern", endDateTime: "", numberOfTicks: 100, whatToShow: "TRADES", useRTH: true, ignoreSize: false, miscOptions: ["HT": "1"])), 96),
            (.reqScannerParameters, 24),
            (.reqScannerSubscription(IBScannerSubscriptionRequest(reqId: 606, subscription: scannerSub)), 22),
            (.cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: 606)), 23),
            (.reqNewsProviders, 85),
            (.reqNewsArticle(IBNewsArticleRequest(reqId: 607, providerCode: "BRFG", articleId: "BRFG$19eb8b93", newsArticleOptions: ["NA": "1"])), 84),
            (.reqHistoricalNews(IBHistoricalNewsRequest(reqId: 608, conId: 756733, providerCodes: "BRFG+DJNL", startDateTime: "2026-12-20 00:00:00.0", endDateTime: "2026-12-22 23:59:59.0", totalResults: 20, historicalNewsOptions: ["HN": "1"])), 86),
            (.reqNewsBulletins(IBNewsBulletinsRequest(allMessages: true)), 12),
            (.cancelNewsBulletins, 13)
        ] {
            _ = try assertRequestProtoRoundTrip(req.0, serverVersion: 228, expectedMessageId: req.1)
            _ = try assertRequestClassicRoundTrip(req.0, serverVersion: 200)
        }

        // CancelHistoricalTicks (OUT 107 / 307) server-version gate (sv >= 215)
        let cancelHistTicks = IBRequest.cancelHistoricalTicks(IBCancelHistoricalTicksRequest(reqId: 605))
        _ = try assertRequestProtoRoundTrip(cancelHistTicks, serverVersion: 228, expectedMessageId: 107)
        _ = try assertRequestProtoRoundTrip(cancelHistTicks, serverVersion: 215, expectedMessageId: 107)
        #expect(
            throws: IBMessageSchemaError.messageRequiresServerVersion(
                message: "CANCEL_HISTORICAL_TICKS",
                required: .cancelContractData,
                actual: 214
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(cancelHistTicks, serverVersion: 214)
        }

        // Headline prefix cleaning (GATEWAY-FACTS.md: `{A:800015:L:en}!...` and `{K:1.00}!...`)
        let rawTickHeadline = "{A:800015:L:en}!Apple announces next-generation silicon roadmap"
        let rawHistHeadline = "{A:800015:L:en:K:1.00:C:0.98}!SPDR S&P 500 volume surges into close"
        let tickNewsEv = IBTickNewsEvent(
            reqId: 501,
            timestamp: 1_766_400_000_000,
            providerCode: "BRFG",
            articleId: "BRFG$19eb8b93",
            headline: rawTickHeadline,
            extraData: "K:1.00"
        )
        #expect(tickNewsEv.cleanedHeadline == "Apple announces next-generation silicon roadmap")

        let histNewsEv = IBHistoricalNewsEvent(
            reqId: 608,
            time: "2026-12-22 15:45:00.0",
            providerCode: "BRFG",
            articleId: "BRFG$19eb8b94",
            headline: rawHistHeadline
        )
        #expect(histNewsEv.cleanedHeadline == "SPDR S&P 500 volume surges into close")
        #expect(IBNewsHeadlineCleaner.clean("Plain headline without braces") == "Plain headline without braces")

        let bar1 = IBHistoricalDataBar(
            date: "20261222 09:30:00 US/Eastern",
            open: 590.10,
            high: 591.25,
            low: 589.80,
            close: 591.05,
            volume: Decimal(string: "145230.5"),
            wap: Decimal(string: "590.62"),
            barCount: 842
        )

        // Incoming history, scanner & news events
        for ev: (IBEvent, Int) in [
            (.historicalData(IBHistoricalDataEvent(reqId: 601, bars: [bar1])), 17),
            (.historicalDataUpdate(IBHistoricalDataUpdateEvent(reqId: 601, bar: bar1)), 90),
            (.historicalDataEnd(IBHistoricalDataEndEvent(reqId: 601, startDateStr: "20261215 09:30:00", endDateStr: "20261222 16:00:00")), 108),
            (.historicalSchedule(IBHistoricalScheduleEvent(reqId: 601, startDateTime: "20261221-09:30:00", endDateTime: "20261222-16:00:00", timeZone: "US/Eastern", sessions: [IBHistoricalSession(startDateTime: "20261222-09:30:00", endDateTime: "20261222-16:00:00", refDate: "20261222")])), 106),
            (.realTimeBar(IBRealTimeBarEvent(reqId: 602, time: 1_766_400_000, open: 590.10, high: 590.30, low: 590.05, close: 590.25, volume: Decimal(1250), wap: Decimal(string: "590.18"), count: 19)), 50),
            (.headTimestamp(IBHeadTimestampEvent(reqId: 603, headTimestamp: "19930129 14:30:00")), 88),
            (.histogramData(IBHistogramDataEvent(reqId: 604, entries: [IBHistogramEntry(price: 590.00, size: Decimal(string: "45120.25"))])), 89),
            (.historicalTicks(IBHistoricalTicksEvent(reqId: 605, ticks: [IBHistoricalTickMidPoint(time: 1_766_400_000, price: 590.15, size: Decimal(100))], isDone: true)), 96),
            (.historicalTicksBidAsk(IBHistoricalTicksBidAskEvent(reqId: 605, ticks: [IBHistoricalTickBidAsk(time: 1_766_400_001, attrib: IBTickAttribBidAsk(bidPastLow: false, askPastHigh: true), priceBid: 590.14, priceAsk: 590.16, sizeBid: Decimal(200), sizeAsk: Decimal(300))], isDone: true)), 97),
            (.historicalTicksLast(IBHistoricalTicksLastEvent(reqId: 605, ticks: [IBHistoricalTickLast(time: 1_766_400_002, attrib: IBTickAttribLast(pastLimit: false, unreported: true), price: 590.15, size: Decimal(50), exchange: "ARCA", specialConditions: "I")], isDone: true)), 98),
            (.scannerParameters(IBScannerParametersEvent(xml: "<ScanParameterResponse><InstrumentList/></ScanParameterResponse>")), 19),
            (.scannerData(IBScannerDataEvent(reqId: 606, elements: [IBScannerDataElement(rank: 0, contract: spy, marketName: "ARCX", distance: "0", benchmark: "1.2", projection: "0", comboKey: nil)])), 20),
            (.newsProviders(IBNewsProvidersEvent(providers: [IBNewsProvider(providerCode: "BRFG", providerName: "Briefing.com")])), 85),
            (.newsArticle(IBNewsArticleEvent(reqId: 607, articleType: 0, articleText: "Full briefing article text.")), 83),
            (.tickNews(tickNewsEv), 84),
            (.historicalNews(histNewsEv), 86),
            (.historicalNewsEnd(IBHistoricalNewsEndEvent(reqId: 608, hasMore: true)), 87),
            (.newsBulletin(IBNewsBulletinEvent(newsMsgId: 1, newsMsgType: 1, newsMessage: "Exchange maintenance complete.", originatingExch: "NASDAQ")), 14)
        ] {
            _ = try assertEventProtoRoundTrip(ev.0, serverVersion: 228, expectedMessageId: ev.1)
            // Classic SCANNER_DATA omits primaryExch on wire while preserving exchange & marketName
            let exactClassic = (ev.1 != 20)
            _ = try assertEventClassicRoundTrip(ev.0, serverVersion: 200, requireExactMatch: exactClassic)
        }
    }

    // MARK: - 6. All 18+10 Order Types, BAG Combos, Conditions, sv 228 Early Gate, OrderState Margins, and Executions

    @Test("All 18 stock + 10 option order types, BAG combos, 6 condition kinds, and offset conventions")
    func orderTypeMatrixBagAndConditions() throws {
        // 1. Offset sign & scale conventions (ANSWERS.md Q4 & T03 wire questions)
        #expect(abs(IBOrderOffsetConvention.wireRelativePercentOffset(fromUIPercentagePoints: 1.0) - 0.01) < 1e-12)
        #expect(abs(IBOrderOffsetConvention.uiRelativePercentagePoints(fromWirePercentOffset: 0.04) - 4.0) < 1e-12)
        #expect(IBOrderOffsetConvention.wireTrailLimitPriceOffset(fromUILimitOffset: 0.25, side: .buy) == 0.25)
        #expect(IBOrderOffsetConvention.wireTrailLimitPriceOffset(fromUILimitOffset: 0.25, side: .sell) == -0.25)
        #expect(IBOrderOffsetConvention.uiTrailLimitPriceOffset(fromWireLimitOffset: -0.25) == 0.25)
        #expect(IBOrderOffsetConvention.wireSnapOffset(fromUIOffset: 0.05) == 0.05)

        let stockContract = IBWireContract(conId: 265598, symbol: "AAPL", secType: "STK", exchange: "SMART", primaryExch: "NASDAQ", currency: "USD")
        let optionContract = IBWireContract(
            conId: 68123456,
            symbol: "AAPL",
            secType: "OPT",
            lastTradeDateOrContractMonth: "20270115",
            strike: 190.0,
            right: "C",
            multiplier: 100.0,
            exchange: "SMART",
            currency: "USD"
        )

        // 2. All 18 Stock/ETF order types (ORDER-TYPES.md §2)
        let stockOrders: [(label: String, order: IBWireOrder)] = [
            ("1. Limit (LMT)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "LMT", lmtPrice: 185.00, tif: "DAY", transmit: true)),
            ("2. Market (MKT)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "MKT", tif: "DAY", transmit: true)),
            ("3. Market-to-Limit (MTL)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "MTL", tif: "DAY", transmit: true)),
            ("4. Midprice (MIDPRICE)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "MIDPRICE", lmtPrice: 186.00, tif: "DAY", transmit: true)),
            ("5. Stop (STP)", IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "STP", auxPrice: 180.00, tif: "GTC", triggerMethod: 2, transmit: true)),
            ("6. Stop Limit (STP LMT)", IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "STP LMT", lmtPrice: 179.50, auxPrice: 180.00, tif: "GTC", transmit: true)),
            ("7a. Trailing Stop $ (TRAIL)", IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "TRAIL", auxPrice: 1.50, tif: "GTC", transmit: true)),
            ("7b. Trailing Stop % (TRAIL)", IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "TRAIL", tif: "GTC", trailingPercent: 2.5, transmit: true)),
            ("8. Trailing Stop Limit SELL (TRAIL LIMIT)", IBWireOrder(
                action: "SELL",
                totalQuantity: 100,
                orderType: "TRAIL LIMIT",
                auxPrice: 1.50,
                tif: "GTC",
                trailStopPrice: 183.50,
                transmit: true,
                lmtPriceOffset: IBOrderOffsetConvention.wireTrailLimitPriceOffset(fromUILimitOffset: 0.25, side: .sell)
            )),
            ("9. Trailing Market if Touched (TRAIL MIT)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "TRAIL MIT", auxPrice: 1.25, tif: "DAY", transmit: true)),
            ("10. Market if Touched (MIT)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "MIT", auxPrice: 182.00, tif: "DAY", transmit: true)),
            ("11. Limit if Touched (LIT)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "LIT", lmtPrice: 182.25, auxPrice: 182.00, tif: "DAY", transmit: true)),
            ("12. Market on Open (MKT+OPG)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "MKT", tif: "OPG", transmit: true)),
            ("13. Limit on Open (LMT+OPG)", IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "LMT", lmtPrice: 185.00, tif: "OPG", transmit: true)),
            ("14. Market on Close (MOC)", IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "MOC", tif: "DAY", transmit: true)),
            ("15. Limit on Close (LOC)", IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "LOC", lmtPrice: 186.00, tif: "DAY", transmit: true)),
            ("16. Pegged to Primary / Relative (REL)", IBWireOrder(
                action: "BUY",
                totalQuantity: 100,
                orderType: "REL",
                lmtPrice: 186.00,
                auxPrice: 0.02,
                tif: "DAY",
                percentOffset: IBOrderOffsetConvention.wireRelativePercentOffset(fromUIPercentagePoints: 1.0),
                transmit: true
            )),
            ("17. Snap to Midpoint (SNAP MID)", IBWireOrder(
                action: "BUY",
                totalQuantity: 100,
                orderType: "SNAP MID",
                lmtPrice: 186.00,
                auxPrice: IBOrderOffsetConvention.wireSnapOffset(fromUIOffset: 0.05),
                tif: "DAY",
                transmit: true
            )),
            ("18. Snap to Market (SNAP MKT)", IBWireOrder(
                action: "SELL",
                totalQuantity: 100,
                orderType: "SNAP MKT",
                auxPrice: IBOrderOffsetConvention.wireSnapOffset(fromUIOffset: 0.03),
                tif: "DAY",
                transmit: true
            ))
        ]
        #expect(stockOrders.count == 19) // 18 stock types with TRAIL tested in both $ and % modes

        for (idx, entry) in stockOrders.enumerated() {
            let req = IBRequest.placeOrder(
                IBPlaceOrderRequest(orderId: Int32(1000 + idx), contract: stockContract, order: entry.order)
            )
            _ = try assertRequestProtoRoundTrip(req, serverVersion: 228, expectedMessageId: 3)
            let classicDecoded = try assertRequestClassicRoundTrip(req, serverVersion: 200, requireExactMatch: false)
            guard case .placeOrder(let classicPlace) = classicDecoded else {
                Issue.record("Expected placeOrder for \(entry.label)")
                continue
            }
            #expect(classicPlace.order.orderType == entry.order.orderType)
            #expect(classicPlace.order.tif == entry.order.tif)
            #expect(classicPlace.order.lmtPrice == entry.order.lmtPrice)
            #expect(classicPlace.order.auxPrice == entry.order.auxPrice)
            #expect(classicPlace.order.trailingPercent == entry.order.trailingPercent)
            #expect(classicPlace.order.lmtPriceOffset == entry.order.lmtPriceOffset)
            #expect(classicPlace.order.percentOffset == entry.order.percentOffset)
        }

        // 3. All 10 Option order types (ORDER-TYPES.md §3)
        let optionOrders: [IBWireOrder] = [
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "LMT", lmtPrice: 5.20, tif: "DAY", transmit: true),
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "MKT", tif: "DAY", transmit: true),
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "MIDPRICE", lmtPrice: 5.30, tif: "DAY", transmit: true),
            IBWireOrder(action: "SELL", totalQuantity: 2, orderType: "STP", auxPrice: 4.50, tif: "GTC", transmit: true),
            IBWireOrder(action: "SELL", totalQuantity: 2, orderType: "STP LMT", lmtPrice: 4.40, auxPrice: 4.50, tif: "GTC", transmit: true),
            IBWireOrder(action: "SELL", totalQuantity: 2, orderType: "TRAIL", auxPrice: 0.40, tif: "GTC", transmit: true),
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "TRAIL LIMIT", auxPrice: 0.40, tif: "GTC", trailStopPrice: 5.60, transmit: true, lmtPriceOffset: 0.10),
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "MIT", auxPrice: 4.80, tif: "DAY", transmit: true),
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "LIT", lmtPrice: 4.85, auxPrice: 4.80, tif: "DAY", transmit: true),
            IBWireOrder(action: "BUY", totalQuantity: 2, orderType: "REL", lmtPrice: 5.30, auxPrice: 0.05, tif: "DAY", transmit: true)
        ]
        #expect(optionOrders.count == 10)
        for (idx, optOrder) in optionOrders.enumerated() {
            let req = IBRequest.placeOrder(
                IBPlaceOrderRequest(orderId: Int32(1100 + idx), contract: optionContract, order: optOrder)
            )
            _ = try assertRequestProtoRoundTrip(req, serverVersion: 228, expectedMessageId: 3)
            _ = try assertRequestClassicRoundTrip(req, serverVersion: 200, requireExactMatch: false)
        }

        // 4. Multi-leg 4-leg Iron Condor BAG combo with per-leg prices & NonGuaranteed routing
        let condorContract = IBWireContract(
            symbol: "AAPL",
            secType: "BAG",
            exchange: "SMART",
            currency: "USD",
            comboLegs: [
                IBWireComboLeg(conId: 68123410, ratio: 1, action: "BUY", exchange: "SMART", openClose: 1, perLegPrice: 1.10),
                IBWireComboLeg(conId: 68123420, ratio: 1, action: "SELL", exchange: "SMART", openClose: 1, perLegPrice: 2.35),
                IBWireComboLeg(conId: 68123430, ratio: 1, action: "SELL", exchange: "SMART", openClose: 1, perLegPrice: 2.45),
                IBWireComboLeg(conId: 68123440, ratio: 1, action: "BUY", exchange: "SMART", openClose: 1, perLegPrice: 1.20)
            ]
        )
        let condorOrder = IBWireOrder(
            action: "BUY",
            totalQuantity: 1,
            orderType: "LMT",
            lmtPrice: -2.50,
            tif: "DAY",
            smartComboRoutingParams: ["NonGuaranteed": "1"],
            transmit: true
        )
        let condorReq = IBRequest.placeOrder(IBPlaceOrderRequest(orderId: 1200, contract: condorContract, order: condorOrder))
        _ = try assertRequestProtoRoundTrip(condorReq, serverVersion: 228, expectedMessageId: 3)
        let condorClassic = try assertRequestClassicRoundTrip(condorReq, serverVersion: 200, requireExactMatch: false)
        if case .placeOrder(let decodedCondor) = condorClassic {
            #expect(decodedCondor.contract.comboLegs.count == 4)
            #expect(decodedCondor.contract.comboLegs[1].perLegPrice == 2.35)
            #expect(decodedCondor.order.smartComboRoutingParams == ["NonGuaranteed": "1"])
        } else {
            Issue.record("Expected BAG placeOrder")
        }

        // 5. All 6 OrderCondition types (price, time, margin, execution, volume, percentChange) + Adaptive algo + adjustable stop
        let sixConditions: [IBWireOrderCondition] = [
            IBWireOrderCondition(type: .price, isConjunctionConnection: true, isMore: true, conId: 756733, exchange: "SMART", price: 590.00, triggerMethod: 2),
            IBWireOrderCondition(type: .time, isConjunctionConnection: true, isMore: true, time: "20261222 10:00:00 US/Eastern"),
            IBWireOrderCondition(type: .margin, isConjunctionConnection: false, isMore: true, percent: 35),
            IBWireOrderCondition(type: .execution, isConjunctionConnection: true, exchange: "SMART", symbol: "MSFT", secType: "STK"),
            IBWireOrderCondition(type: .volume, isConjunctionConnection: true, isMore: true, conId: 265598, exchange: "SMART", volume: 5_000_000),
            IBWireOrderCondition(type: .percentChange, isConjunctionConnection: true, isMore: false, conId: 756733, exchange: "SMART", changePercent: 1.5)
        ]
        let richOrder = IBWireOrder(
            clientId: 7,
            orderId: 1205,
            parentId: 1204,
            action: "BUY",
            totalQuantity: 50,
            displaySize: 25,
            orderType: "LMT",
            lmtPrice: 185.00,
            tif: "GTD",
            account: "DU0000000",
            outsideRth: true,
            minQty: 10,
            goodAfterTime: "20261222 09:35:00 US/Eastern",
            goodTillDate: "20261223 16:00:00 US/Eastern",
            ocaGroup: "OCA_MAIN",
            orderRef: "keel-rich-1",
            ocaType: 1,
            algoStrategy: "Adaptive",
            algoParams: ["adaptivePriority": "Normal"],
            transmit: true,
            adjustedOrderType: "STP LMT",
            triggerPrice: 188.00,
            adjustedStopPrice: 187.00,
            adjustedStopLimitPrice: 186.80,
            conditions: sixConditions,
            conditionsCancelOrder: false,
            conditionsIgnoreRth: true,
            softDollarTier: IBWireSoftDollarTier(name: "TierA", value: "0.01", displayName: "Tier A"),
            includeOvernight: true
        )
        let richPlace = IBRequest.placeOrder(IBPlaceOrderRequest(orderId: 1205, contract: stockContract, order: richOrder))
        _ = try assertRequestProtoRoundTrip(richPlace, serverVersion: 228, expectedMessageId: 3)
        let richClassic = try assertRequestClassicRoundTrip(richPlace, serverVersion: 200, requireExactMatch: false)
        if case .placeOrder(let decodedRich) = richClassic {
            #expect(decodedRich.order.conditions == sixConditions)
            #expect(decodedRich.order.conditionsIgnoreRth == true)
            #expect(decodedRich.order.algoStrategy == "Adaptive")
            #expect(decodedRich.order.algoParams == ["adaptivePriority": "Normal"])
            #expect(decodedRich.order.adjustedOrderType == "STP LMT")
            #expect(decodedRich.order.adjustedStopLimitPrice == 186.80)
        } else {
            Issue.record("Expected rich placeOrder")
        }
    }

    @Test("Order server-version gates (sv 228 Early, sv 218 attachedOrders, sv 216 postOnly, sv 200 exec days), OutsideRTH margins, and executions")
    func orderVersionGatesPreviewMarginsAndExecutions() throws {
        let stockContract = IBWireContract(conId: 265598, symbol: "AAPL", secType: "STK", exchange: "SMART", primaryExch: "NASDAQ", currency: "USD")
        let optionContract = IBWireContract(
            conId: 68123456,
            symbol: "AAPL",
            secType: "OPT",
            lastTradeDateOrContractMonth: "20270115",
            strike: 190.0,
            right: "C",
            multiplier: 100.0,
            exchange: "SMART",
            currency: "USD"
        )
        let richOrder = IBWireOrder(
            clientId: 7,
            orderId: 1205,
            parentId: 1204,
            action: "BUY",
            totalQuantity: 50,
            orderType: "LMT",
            lmtPrice: 185.00,
            tif: "DAY",
            account: "DU0000000",
            outsideRth: true,
            orderRef: "keel-rich-1",
            whatIf: true,
            transmit: false
        )

        // 6. Server-version gates: sv 228 Early session (`includeEarly`, `conditionsIncludeEarly`, `exchange == "EARLY"`),
        //    sv 218 `attachedOrders`, sv 216 `postOnly` / `deactivate`, and sv 200 `ExecutionFilter` days/dates
        var earlyOrder = IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 185.00, tif: "OVERNIGHT+DAY", transmit: true)
        earlyOrder.includeEarly = true
        earlyOrder.conditionsIncludeEarly = true
        let earlyReq = IBRequest.placeOrder(IBPlaceOrderRequest(orderId: 1301, contract: stockContract, order: earlyOrder))
        _ = try assertRequestProtoRoundTrip(earlyReq, serverVersion: 228, expectedMessageId: 3)
        #expect(
            throws: IBMessageSchemaError.featureRequiresServerVersion(
                feature: "Order.includeEarly",
                required: .earlySession,
                actual: 221
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(earlyReq, serverVersion: 221)
        }
        #expect(
            throws: IBMessageSchemaError.featureRequiresServerVersion(
                feature: "Order.includeEarly",
                required: .earlySession,
                actual: 227
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(earlyReq, serverVersion: 227)
        }

        let earlyExchangeContract = IBWireContract(symbol: "AAPL", secType: "STK", exchange: "EARLY", currency: "USD")
        let earlyExchReq = IBRequest.placeOrder(
            IBPlaceOrderRequest(
                orderId: 1302,
                contract: earlyExchangeContract,
                order: IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 185.00, tif: "DAY", transmit: true)
            )
        )
        _ = try assertRequestProtoRoundTrip(earlyExchReq, serverVersion: 228, expectedMessageId: 3)
        #expect(
            throws: IBMessageSchemaError.featureRequiresServerVersion(
                feature: "Contract.exchange=EARLY",
                required: .earlySession,
                actual: 227
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(earlyExchReq, serverVersion: 227)
        }

        let attachedReq = IBRequest.placeOrder(
            IBPlaceOrderRequest(
                orderId: 1303,
                contract: stockContract,
                order: IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 185.00, tif: "DAY", transmit: true),
                attachedOrders: IBWireAttachedOrders(slOrderId: 1304, slOrderType: "STP", ptOrderId: 1305, ptOrderType: "LMT")
            )
        )
        _ = try assertRequestProtoRoundTrip(attachedReq, serverVersion: 218, expectedMessageId: 3)
        #expect(
            throws: IBMessageSchemaError.featureRequiresServerVersion(
                feature: "PlaceOrderRequest.attachedOrders",
                required: .attachedOrders,
                actual: 217
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(attachedReq, serverVersion: 217)
        }

        var postOnlyOrder = IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 185.00, tif: "DAY", transmit: true)
        postOnlyOrder.postOnly = true
        let postOnlyReq = IBRequest.placeOrder(IBPlaceOrderRequest(orderId: 1306, contract: stockContract, order: postOnlyOrder))
        _ = try assertRequestProtoRoundTrip(postOnlyReq, serverVersion: 216, expectedMessageId: 3)
        #expect(
            throws: IBMessageSchemaError.featureRequiresServerVersion(
                feature: "Order.postOnly/allowPreOpen/ignoreOpenAuction/deactivate",
                required: .additionalOrderParams1,
                actual: 215
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(postOnlyReq, serverVersion: 215)
        }

        let execReqWithDays = IBRequest.reqExecutions(
            IBExecutionRequest(
                reqId: 1307,
                filter: IBWireExecutionFilter(
                    clientId: 7,
                    acctCode: "DU0000000",
                    symbol: "AAPL",
                    secType: "STK",
                    exchange: "SMART",
                    side: "BOT",
                    lastNDays: 7,
                    specificDates: [20261221, 20261222]
                )
            )
        )
        _ = try assertRequestProtoRoundTrip(execReqWithDays, serverVersion: 228, expectedMessageId: 7)
        _ = try assertRequestClassicRoundTrip(execReqWithDays, serverVersion: 200)
        #expect(
            throws: IBMessageSchemaError.featureRequiresServerVersion(
                feature: "ExecutionFilter.lastNDays/specificDates",
                required: .parametrizedDaysOfExecutions,
                actual: 199
            )
        ) {
            _ = try IBMessageCodec.encodeRequestFrame(execReqWithDays, serverVersion: 199)
        }

        // 7. Remaining order requests (CancelOrder, OpenOrders, AutoOpenOrders, AllOpenOrders, CompletedOrders, GlobalCancel, ExerciseOptions)
        let cancelMeta = IBWireOrderCancel(manualOrderCancelTime: "20261222-14:00:00", extOperator: "KEEL", manualOrderIndicator: 1)
        for req: (IBRequest, Int) in [
            (.cancelOrder(IBCancelOrderRequest(orderId: 1205, orderCancel: cancelMeta)), 4),
            (.reqOpenOrders, 5),
            (.reqAutoOpenOrders(IBAutoOpenOrdersRequest(autoBind: true)), 15),
            (.reqAllOpenOrders, 16),
            (.reqCompletedOrders(IBCompletedOrdersRequest(apiOnly: false)), 99),
            (.reqGlobalCancel(IBGlobalCancelRequest(orderCancel: cancelMeta)), 58),
            (.exerciseOptions(IBExerciseOptionsRequest(orderId: 1310, contract: optionContract, exerciseAction: 1, exerciseQuantity: 2, account: "DU0000000", override: false, manualOrderTime: "20261222-15:50:00", customerAccount: "CUST1", professionalCustomer: false)), 21),
            (.exerciseOptions(IBExerciseOptionsRequest(orderId: 1311, contract: optionContract, exerciseAction: 2, exerciseQuantity: 1, account: "DU0000000", override: true)), 21)
        ] {
            _ = try assertRequestProtoRoundTrip(req.0, serverVersion: 228, expectedMessageId: req.1)
            // Classic REQ_GLOBAL_CANCEL omits manualOrderCancelTime; Classic EXERCISE_OPTIONS always writes professionalCustomer bool
            let exactClassic = (req.1 != 58 && req.1 != 21)
            _ = try assertRequestClassicRoundTrip(req.0, serverVersion: 200, requireExactMatch: exactClassic)
        }

        // 8. Two-step OpenOrder what-if preview (GATEWAY-FACTS.md): step 1 without margins vs step 2 with full OutsideRTH margins
        let step1State = IBWireOrderState(status: "PreSubmitted")
        #expect(!step1State.hasMarginFigures)
        let step1Open = IBEvent.openOrder(
            IBOpenOrderEvent(orderId: 1401, contract: stockContract, order: richOrder, orderState: step1State)
        )
        _ = try assertEventProtoRoundTrip(step1Open, serverVersion: 228, expectedMessageId: 5)

        let fullMarginState = IBWireOrderState(
            status: "PreSubmitted",
            initMarginBefore: 42_100.50,
            maintMarginBefore: 38_400.25,
            equityWithLoanBefore: 250_000.00,
            initMarginChange: 4_625.00,
            maintMarginChange: 4_625.00,
            equityWithLoanChange: -1.05,
            initMarginAfter: 46_725.50,
            maintMarginAfter: 43_025.25,
            equityWithLoanAfter: 249_998.95,
            commissionAndFees: 1.05,
            minCommissionAndFees: 1.00,
            maxCommissionAndFees: 1.15,
            commissionAndFeesCurrency: "USD",
            marginCurrency: "USD",
            initMarginBeforeOutsideRTH: 44_000.00,
            maintMarginBeforeOutsideRTH: 40_000.00,
            equityWithLoanBeforeOutsideRTH: 250_000.00,
            initMarginChangeOutsideRTH: 5_100.00,
            maintMarginChangeOutsideRTH: 5_100.00,
            equityWithLoanChangeOutsideRTH: -1.05,
            initMarginAfterOutsideRTH: 49_100.00,
            maintMarginAfterOutsideRTH: 45_100.00,
            equityWithLoanAfterOutsideRTH: 249_998.95,
            suggestedSize: Decimal(200),
            rejectReason: nil,
            orderAllocations: [
                IBWireOrderAllocation(
                    account: "DU0000000",
                    position: Decimal(100),
                    positionDesired: Decimal(150),
                    positionAfter: Decimal(150),
                    desiredAllocQty: Decimal(50),
                    allowedAllocQty: Decimal(50),
                    isMonetary: false
                )
            ],
            warningText: "Warning: Order outside regular trading hours."
        )
        #expect(fullMarginState.hasMarginFigures)
        let step2Open = IBEvent.openOrder(
            IBOpenOrderEvent(orderId: 1401, contract: stockContract, order: richOrder, orderState: fullMarginState)
        )
        _ = try assertEventProtoRoundTrip(step2Open, serverVersion: 228, expectedMessageId: 5)
        let classicStep2 = try assertEventClassicRoundTrip(step2Open, serverVersion: 200, requireExactMatch: false)
        if case .openOrder(let decodedOpen) = classicStep2 {
            #expect(decodedOpen.orderState.hasMarginFigures)
            #expect(decodedOpen.orderState.initMarginAfterOutsideRTH == 49_100.00)
            #expect(decodedOpen.orderState.maintMarginChangeOutsideRTH == 5_100.00)
            #expect(decodedOpen.orderState.equityWithLoanAfterOutsideRTH == 249_998.95)
            #expect(decodedOpen.orderState.suggestedSize == Decimal(200))
            #expect(decodedOpen.orderState.warningText == "Warning: Order outside regular trading hours.")
        } else {
            Issue.record("Expected openOrder")
        }

        // 9. OpenOrdersEnd, OrderStatus, CompletedOrder (filled without totalQuantity & cancelled with completedTime),
        //    CompletedOrdersEnd, OrderBound, ExecutionDetails, ExecutionDetailsEnd, CommissionAndFeesReport
        let filledCompleted = IBCompletedOrderEvent(
            contract: stockContract,
            order: IBWireOrder(
                permId: 912345678,
                action: "BUY",
                totalQuantity: nil, // GATEWAY-FACTS.md: filled CompletedOrder omits totalQuantity
                orderType: "MKT",
                tif: "DAY",
                account: "DU0000000"
            ),
            orderState: IBWireOrderState(
                status: "Filled",
                completedTime: "20261222-10:15:32 America/New_York",
                completedStatus: "Filled Size: 100"
            )
        )
        _ = try assertEventProtoRoundTrip(.completedOrder(filledCompleted), serverVersion: 228, expectedMessageId: 101)
        _ = try assertEventClassicRoundTrip(.completedOrder(filledCompleted), serverVersion: 200, requireExactMatch: false)

        let execution = IBWireExecution(
            orderId: 1401,
            execId: "0001f4e8.67681234.01.01",
            time: "20261222 10:15:32 US/Eastern",
            acctNumber: "DU0000000",
            exchange: "NASDAQ",
            side: "BOT",
            shares: Decimal(100),
            price: 185.00,
            permId: 912345678,
            clientId: 7,
            isLiquidation: false,
            cumQty: Decimal(100),
            avgPrice: 185.00,
            orderRef: "keel-rich-1",
            lastLiquidity: 1,
            isPriceRevisionPending: false,
            submitter: "apiuser",
            optExerciseOrLapseType: 0
        )

        // Commission report with DBL_MAX realizedPNL (opening trade) normalizes realizedPNL to nil
        let openingCommission = IBWireCommissionReport(
            execId: "0001f4e8.67681234.01.01",
            commissionAndFees: 1.05,
            currency: "USD",
            realizedPNL: Double.greatestFiniteMagnitude
        )
        #expect(openingCommission.realizedPNL == nil)

        let closingCommission = IBWireCommissionReport(
            execId: "0001f4e8.67681234.02.01",
            commissionAndFees: 1.08,
            currency: "USD",
            realizedPNL: 142.35
        )

        for ev: (IBEvent, Int) in [
            (.openOrdersEnd, 53),
            (.orderStatus(IBOrderStatusEvent(orderId: 1401, status: "PreSubmitted", filled: Decimal(0), remaining: Decimal(50), avgFillPrice: 0.0, permId: 912345678, parentId: 1204, lastFillPrice: 0.0, clientId: 7, whyHeld: "child,trigger", mktCapPrice: 0.0)), 3),
            (.completedOrdersEnd, 102),
            (.orderBound(IBOrderBoundEvent(permId: 912345678, clientId: 7, orderId: 1401)), 100),
            (.executionDetails(IBExecutionDetailsEvent(reqId: 1307, contract: stockContract, execution: execution)), 11),
            (.executionDetailsEnd(IBExecutionDetailsEndEvent(reqId: 1307)), 55),
            (.commissionAndFeesReport(IBCommissionAndFeesReportEvent(report: openingCommission)), 59),
            (.commissionAndFeesReport(IBCommissionAndFeesReportEvent(report: closingCommission)), 59)
        ] {
            _ = try assertEventProtoRoundTrip(ev.0, serverVersion: 228, expectedMessageId: ev.1)
            // Classic EXECUTION_DATA omits primaryExch and pre-204 optExerciseOrLapseType
            let exactClassic = (ev.1 != 11)
            _ = try assertEventClassicRoundTrip(ev.0, serverVersion: 200, requireExactMatch: exactClassic)
        }
    }

    // MARK: - 7. Account, Positions, Summary, Updates Multi, P&L, and Family Codes

    @Test("Account values ($LEDGER- keys), portfolio, fractional positions, account summary/multi, PnL/PnLSingle, and family codes")
    func accountPositionSchemas() throws {
        let nvda = IBWireContract(conId: 4815747, symbol: "NVDA", secType: "STK", exchange: "NASDAQ", primaryExch: "NASDAQ", currency: "USD")

        // Outgoing account & position requests
        for req: (IBRequest, Int) in [
            (.reqAcctData(IBAccountDataRequest(subscribe: true, acctCode: "DU0000000")), 6),
            (.reqPositions, 61),
            (.cancelPositions, 64),
            (.reqPositionsMulti(IBPositionsMultiRequest(reqId: 701, account: "DU0000000", modelCode: "")), 74),
            (.cancelPositionsMulti(IBCancelPositionsMultiRequest(reqId: 701)), 75),
            (.reqAccountSummary(IBAccountSummaryRequest(reqId: 702, group: "All", tags: "NetLiquidation,AvailableFunds,BuyingPower,Cushion")), 62),
            (.cancelAccountSummary(IBCancelAccountSummaryRequest(reqId: 702)), 63),
            (.reqAccountUpdatesMulti(IBAccountUpdatesMultiRequest(reqId: 703, account: "DU0000000", modelCode: "", ledgerAndNLV: true)), 76),
            (.cancelAccountUpdatesMulti(IBCancelAccountUpdatesMultiRequest(reqId: 703)), 77),
            (.reqPnL(IBPnLRequest(reqId: 704, account: "DU0000000")), 92),
            (.cancelPnL(IBCancelPnLRequest(reqId: 704)), 93),
            (.reqPnLSingle(IBPnLSingleRequest(reqId: 705, account: "DU0000000", conId: 4815747)), 94),
            (.cancelPnLSingle(IBCancelPnLSingleRequest(reqId: 705)), 95),
            (.reqFamilyCodes, 80)
        ] {
            _ = try assertRequestProtoRoundTrip(req.0, serverVersion: 228, expectedMessageId: req.1)
            _ = try assertRequestClassicRoundTrip(req.0, serverVersion: 200)
        }

        // $LEDGER-CashBalance currency-row helpers
        let ledgerUsd = IBAccountValueEvent(
            key: "$LEDGER-CashBalance",
            value: "125430.12",
            currency: "USD",
            accountName: "DU0000000"
        )
        #expect(ledgerUsd.normalizedKey == "CashBalance")
        #expect(ledgerUsd.isUSDOrBaseCurrency)
        #expect(ledgerUsd.decimalValue == Decimal(string: "125430.12"))

        let ledgerBase = IBAccountValueEvent(
            key: "$LEDGER-CashBalance",
            value: "125430.12",
            currency: "BASE",
            accountName: "DU0000000"
        )
        #expect(ledgerBase.normalizedKey == "CashBalance")
        #expect(ledgerBase.isUSDOrBaseCurrency)

        // PnLSingle with DBL_MAX realizedPnL sentinel normalizes to nil
        let pnlSingleSentinel = IBPnLSingleEvent(
            reqId: 705,
            position: Decimal(string: "12.5"),
            dailyPnL: 84.20,
            unrealizedPnL: 312.50,
            realizedPnL: Double.greatestFiniteMagnitude,
            value: 1_750.00
        )
        #expect(pnlSingleSentinel.realizedPnL == nil)

        for ev: (IBEvent, Int) in [
            (.accountValue(ledgerUsd), 6),
            (.accountValue(ledgerBase), 6),
            (.portfolioValue(IBPortfolioValueEvent(contract: nvda, position: Decimal(string: "12.5"), marketPrice: 140.00, marketValue: 1_750.00, averageCost: 115.00, unrealizedPNL: 312.50, realizedPNL: 0.0, accountName: "DU0000000")), 7),
            (.accountUpdateTime(IBAccountUpdateTimeEvent(timeStamp: "15:59")), 8),
            (.accountDataEnd(IBAccountDataEndEvent(accountName: "DU0000000")), 54),
            (.position(IBPositionEvent(account: "DU0000000", contract: nvda, position: Decimal(string: "12.5"), avgCost: 115.00)), 61),
            (.positionEnd, 62),
            (.positionMulti(IBPositionMultiEvent(reqId: 701, account: "DU0000000", contract: nvda, position: Decimal(string: "12.5"), avgCost: 115.00, modelCode: "")), 71),
            (.positionMultiEnd(IBPositionMultiEndEvent(reqId: 701)), 72),
            (.accountSummary(IBAccountSummaryEvent(reqId: 702, account: "DU0000000", tag: "Cushion", value: "0.6842", currency: "")), 63),
            (.accountSummaryEnd(IBAccountSummaryEndEvent(reqId: 702)), 64),
            (.accountUpdateMulti(IBAccountUpdateMultiEvent(reqId: 703, account: "DU0000000", modelCode: "", key: "NetLiquidation", value: "250000.00", currency: "USD")), 73),
            (.accountUpdateMultiEnd(IBAccountUpdateMultiEndEvent(reqId: 703)), 74),
            (.pnl(IBPnLEvent(reqId: 704, dailyPnL: 420.15, unrealizedPnL: 1_850.40, realizedPnL: 142.35)), 94),
            (.pnlSingle(pnlSingleSentinel), 95),
            (.familyCodes(IBFamilyCodesEvent(familyCodes: [IBFamilyCode(accountId: "DU0000000", familyCode: "FAM1")])), 78)
        ] {
            _ = try assertEventProtoRoundTrip(ev.0, serverVersion: 228, expectedMessageId: ev.1)
            // Classic PORTFOLIO_VALUE (7) omits exchange; Classic POSITION (61) & POSITION_MULTI (71) omit primaryExch
            let exactClassic = (ev.1 != 7 && ev.1 != 61 && ev.1 != 71)
            _ = try assertEventClassicRoundTrip(ev.0, serverVersion: 200, requireExactMatch: exactClassic)
        }

        // Exhaustiveness sanity check: every IBOutgoingMessageId and IBIncomingMessageId has its Protobuf threshold defined
        for outId in IBOutgoingMessageId.allCases {
            #expect(IBServerVersion.minimumProtobufVersion(forOutgoingMessageId: outId.rawValue) != nil)
        }
        for inId in IBIncomingMessageId.allCases {
            #expect(IBServerVersion.minimumProtobufVersion(forIncomingMessageId: inId.rawValue) != nil)
        }
    }

    // MARK: - 8. Fragmented End-to-End Streaming Over MockTransportPair + IBFrameConnection

    @Test("Fragmented 7-byte chunked handshake + typed IBRequest/IBEvent streaming over MockTransportPair and IBFrameConnection")
    func streamingOverMockTransport() async throws {
        let pair = MockTransportPair(initiallyConnected: true, maxWriteChunkSize: 7)
        let clientConn = IBFrameConnection(transport: pair.client, mode: .lengthPrefixed)
        let serverConn = IBFrameConnection(transport: pair.server, mode: .awaitingClientAPIMagic)

        // 1. Handshake
        try await clientConn.sendClientHandshake(minVersion: 221, maxVersion: 228)
        let receivedHandshake = try await serverConn.readClientHandshake()
        #expect(receivedHandshake == IBClientHandshake(minVersion: 221, maxVersion: 228, connectOptions: nil))

        let negotiatedVersion: IBServerVersion = 228
        try await serverConn.sendServerHandshakeBanner(
            serverVersion: negotiatedVersion,
            connectionTime: "20261222 09:29:00 US/Eastern"
        )
        let banner = try await clientConn.readServerHandshakeBanner()
        #expect(banner.serverVersion == negotiatedVersion)

        // 2. Client -> Server typed requests (fragmented into <= 7-byte writes)
        let clientRequests: [IBRequest] = [
            .startApi(IBStartApiRequest(clientId: 1)),
            .reqConfig(IBConfigRequest(reqId: 10)),
            .reqMktData(
                IBMarketDataRequest(
                    reqId: 11,
                    contract: IBWireContract(conId: 265598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
                )
            ),
            .placeOrder(
                IBPlaceOrderRequest(
                    orderId: 1001,
                    contract: IBWireContract(conId: 265598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD"),
                    order: IBWireOrder(
                        action: "BUY",
                        totalQuantity: Decimal(25),
                        orderType: "LMT",
                        lmtPrice: 185.00,
                        tif: "OVERNIGHT+DAY",
                        whatIf: true,
                        transmit: false,
                        includeEarly: true
                    )
                )
            )
        ]

        for req in clientRequests {
            try await clientConn.sendRequest(req, serverVersion: negotiatedVersion)
        }
        for expected in clientRequests {
            let decoded = try #require(await serverConn.readRequest(serverVersion: negotiatedVersion))
            #expect(decoded == expected)
        }

        // 3. Server -> Client typed events (fragmented into <= 7-byte writes)
        let serverEvents: [IBEvent] = [
            .nextValidId(IBNextValidIdEvent(orderId: 1001)),
            .managedAccounts(IBManagedAccountsEvent(accountsList: "DU0000000")),
            .configResponse(
                IBConfigResponseEvent(
                    reqId: 10,
                    api: IBApiConfig(settings: IBApiSettingsConfig(readOnlyApi: false, socketPort: 4011))
                )
            ),
            .tickPrice(IBTickPriceEvent(reqId: 11, tickType: 1, rawPrice: -1.0, size: Decimal(0))),
            .tickSize(IBTickSizeEvent(reqId: 11, tickType: 8, size: Decimal(string: "93378.555271"))),
            .openOrdersEnd
        ]

        for ev in serverEvents {
            try await serverConn.sendEvent(ev, serverVersion: negotiatedVersion)
        }
        for expected in serverEvents {
            let decoded = try #require(await clientConn.readEvent(serverVersion: negotiatedVersion))
            #expect(decoded == expected)
        }

        // 4. Clean close -> readRequest / readEvent return nil without hanging
        await pair.client.close()
        await pair.server.close()
        #expect(try await serverConn.readRequest(serverVersion: negotiatedVersion) == nil)
        #expect(try await clientConn.readEvent(serverVersion: negotiatedVersion) == nil)
    }

    @Test("The kind of an order condition: the six IB names, and any other number stays that number")
    func conditionKinds() {
        #expect([1, 3, 4, 5, 6, 7].map { IBOrderConditionType(rawValue: $0) } == [.price, .time, .margin, .execution, .volume, .percentChange])
        for number: Int32 in [0, 2, 8, 99, -1] {
            #expect(IBOrderConditionType(rawValue: number) == .unknown(number) && IBOrderConditionType(rawValue: number).rawValue == number)
        }
    }
}
