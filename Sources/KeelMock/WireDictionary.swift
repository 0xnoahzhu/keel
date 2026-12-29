import Foundation

/// The mock gateway's own dictionary of the wire protocol: which number a message has, from which server version on it travels
/// as Protobuf, which number and type each field has, and how the text form orders the fields.
///
/// It is written as a table, not as encoder code, and it shares nothing with `KeelWire`: a wrong field number in the client's
/// codec meets a right one here, and the test sees it. Only messages and fields that stocks and options use are listed.
/// The text form covers what the recorded session at server version 200 used (hours, history, quotes, the session itself) and
/// a few messages of the same simple kind; an order in text form is not covered, orders travel as Protobuf from 203 on.
enum WireDictionary {
    enum Direction { case request, event, part }

    enum Kind: Hashable {
        case int32, int64, flag, real, text, pairs
        case group(String)
    }

    struct Field: Hashable {
        let number: Int
        let name: String
        let kind: Kind
        let isRepeated: Bool
    }

    struct Layout {
        let name: String
        let direction: Direction
        /// Message number in the text form; the Protobuf form adds 200. 0 for a part of another message.
        let id: Int
        /// The first server version at which this message travels as Protobuf.
        let binaryFrom: Int
        let byName: [String: Field]
        let byNumber: [Int: Field]
    }

    /// One place of a message in text form.
    indirect enum Place: Hashable {
        /// A constant (the old per-message version number).
        case constant(String)
        /// An empty place that carries nothing Keel uses.
        case blank
        /// A field by path, for example `contract.conId`.
        case field(String)
        /// A counted list of single values.
        case values(String)
        /// A counted list of groups with these places each.
        case groups(String, [Place])
        /// The legs of a combination: only there when the contract is one.
        case legs
    }

    static let layouts: [String: Layout] = parsed.layouts
    static let textForms: [String: [Place]] = parsed.textForms
    /// What was wrong in the tables below. A test asks that it is empty.
    static let tableFaults: [String] = parsed.faults

    static let requestNames: [Int: String] = names(of: .request)
    static let eventNames: [Int: String] = names(of: .event)

    private static func names(of direction: Direction) -> [Int: String] {
        var result: [Int: String] = [:]
        for layout in layouts.values where layout.direction == direction { result[layout.id] = layout.name }
        return result
    }

    // MARK: - Tables

    /// `>` a request, `<` an event, `.` a part of a message; then number, `@` first Protobuf version, name, fields.
    /// A field is `number:name:type`, with `i` int32, `l` int64, `b` flag, `d` double, `s` text, `m` text pairs, another
    /// message by its name, and `*` before the type of a list.
    static let binaryTable = """
    . Contract 1:conId:i 2:symbol:s 3:secType:s 4:lastTradeDateOrContractMonth:s 5:strike:d 6:right:s 7:multiplier:d 8:exchange:s 9:primaryExch:s 10:currency:s 11:localSymbol:s 12:tradingClass:s 13:secIdType:s 14:secId:s 15:description:s 16:issuerId:s 18:includeExpired:b 19:comboLegsDescrip:s 20:comboLegs:*ComboLeg 21:lastTradeDate:s
    . ComboLeg 1:conId:i 2:ratio:i 3:action:s 4:exchange:s 5:openClose:i 6:shortSalesSlot:i 7:designatedLocation:s 8:exemptCode:i 9:perLegPrice:d
    . ContractDetails 1:marketName:s 2:minTick:s 3:orderTypes:s 4:validExchanges:s 5:priceMagnifier:i 6:underConId:i 7:longName:s 8:contractMonth:s 9:industry:s 10:category:s 11:subcategory:s 12:timeZoneId:s 13:tradingHours:s 14:liquidHours:s 15:evRule:s 16:evMultiplier:d 17:secIdList:m 18:aggGroup:i 19:underSymbol:s 20:underSecType:s 21:marketRuleIds:s 22:realExpirationDate:s 23:stockType:s 24:minSize:s 25:sizeIncrement:s 26:suggestedSizeIncrement:s 58:ineligibilityReasonList:*IneligibilityReason 62:minAlgoSize:s 63:lastPricePrecision:s 64:lastSizePrecision:s 65:settlementMethod:s
    . IneligibilityReason 1:id:s 2:description:s
    . ContractDescription 1:contract:Contract 2:derivativeSecTypes:*s
    . PriceIncrement 1:lowEdge:d 2:increment:d

    . Order 1:clientId:i 2:orderId:i 3:permId:l 4:parentId:i 5:action:s 6:totalQuantity:s 7:displaySize:i 8:orderType:s 9:lmtPrice:d 10:auxPrice:d 11:tif:s 12:account:s 16:allOrNone:b 17:blockOrder:b 18:hidden:b 19:outsideRth:b 20:sweepToFill:b 21:percentOffset:d 22:trailingPercent:d 23:trailStopPrice:d 24:minQty:i 25:goodAfterTime:s 26:goodTillDate:s 27:ocaGroup:s 28:orderRef:s 30:ocaType:i 31:triggerMethod:i 32:activeStartTime:s 33:activeStopTime:s 61:algoStrategy:s 62:algoParams:m 63:algoId:s 64:smartComboRoutingParams:m 65:whatIf:b 66:transmit:b 76:discretionaryAmt:d 83:notHeld:b 84:orderMiscOptions:m 93:adjustedOrderType:s 94:triggerPrice:d 95:adjustedStopPrice:d 96:adjustedStopLimitPrice:d 97:adjustedTrailingAmount:d 98:adjustableTrailingUnit:i 99:lmtPriceOffset:d 100:conditions:*OrderCondition 101:conditionsCancelOrder:b 102:conditionsIgnoreRth:b 105:softDollarTier:SoftDollarTier 106:cashQty:d 114:autoCancelDate:s 115:filledQuantity:s 117:autoCancelParent:b 119:imbalanceOnly:b 121:parentPermId:l 123:duration:i 125:advancedErrorOverride:s 135:includeOvernight:b 137:submitter:s 138:deactivate:b 139:postOnly:b 140:allowPreOpen:b 141:ignoreOpenAuction:b 146:includeEarly:b 147:conditionsIncludeEarly:b
    . OrderCondition 1:type:i 2:isConjunctionConnection:b 3:isMore:b 4:conId:i 5:exchange:s 6:symbol:s 7:secType:s 8:percent:i 9:changePercent:d 10:price:d 11:triggerMethod:i 12:time:s 13:volume:i
    . SoftDollarTier 1:name:s 2:value:s 3:displayName:s
    . AttachedOrders 1:slOrderId:i 2:slOrderType:s 3:ptOrderId:i 4:ptOrderType:s
    . OrderCancel 1:manualOrderCancelTime:s 2:extOperator:s 3:manualOrderIndicator:i
    . OrderState 1:status:s 2:initMarginBefore:d 3:maintMarginBefore:d 4:equityWithLoanBefore:d 5:initMarginChange:d 6:maintMarginChange:d 7:equityWithLoanChange:d 8:initMarginAfter:d 9:maintMarginAfter:d 10:equityWithLoanAfter:d 11:commissionAndFees:d 12:minCommissionAndFees:d 13:maxCommissionAndFees:d 14:commissionAndFeesCurrency:s 15:marginCurrency:s 16:initMarginBeforeOutsideRTH:d 17:maintMarginBeforeOutsideRTH:d 18:equityWithLoanBeforeOutsideRTH:d 19:initMarginChangeOutsideRTH:d 20:maintMarginChangeOutsideRTH:d 21:equityWithLoanChangeOutsideRTH:d 22:initMarginAfterOutsideRTH:d 23:maintMarginAfterOutsideRTH:d 24:equityWithLoanAfterOutsideRTH:d 25:suggestedSize:s 26:rejectReason:s 28:warningText:s 29:completedTime:s 30:completedStatus:s
    . Execution 1:orderId:i 2:execId:s 3:time:s 4:acctNumber:s 5:exchange:s 6:side:s 7:shares:s 8:price:d 9:permId:l 10:clientId:i 11:isLiquidation:b 12:cumQty:s 13:avgPrice:d 14:orderRef:s 15:evRule:s 16:evMultiplier:d 17:modelCode:s 18:lastLiquidity:i 19:isPriceRevisionPending:b 20:submitter:s 21:optExerciseOrLapseType:i
    . ExecutionFilter 1:clientId:i 2:acctCode:s 3:time:s 4:symbol:s 5:secType:s 6:exchange:s 7:side:s 8:lastNDays:i 9:specificDates:*i

    . HistoricalDataBar 1:date:s 2:open:d 3:high:d 4:low:d 5:close:d 6:volume:s 7:WAP:s 8:barCount:i
    . HistoricalSession 1:startDateTime:s 2:endDateTime:s 3:refDate:s
    . HistoricalTick 1:time:l 2:price:d 3:size:s
    . HistoricalTickBidAsk 1:time:l 2:tickAttribBidAsk:TickAttribBidAsk 3:priceBid:d 4:priceAsk:d 5:sizeBid:s 6:sizeAsk:s
    . HistoricalTickLast 1:time:l 2:tickAttribLast:TickAttribLast 3:price:d 4:size:s 5:exchange:s 6:specialConditions:s
    . TickAttribBidAsk 1:bidPastLow:b 2:askPastHigh:b
    . TickAttribLast 1:pastLimit:b 2:unreported:b
    . HistogramDataEntry 1:price:d 2:size:s
    . MarketDepthData 1:position:i 2:operation:i 3:side:i 4:price:d 5:size:s 6:marketMaker:s 7:isSmartDepth:b
    . DepthMarketDataDescription 1:exchange:s 2:secType:s 3:listingExch:s 4:serviceDataType:s 5:aggGroup:i
    . SmartComponent 1:bitNumber:i 2:exchange:s 3:exchangeLetter:s
    . ScannerSubscription 1:numberOfRows:i 2:instrument:s 3:locationCode:s 4:scanCode:s 5:abovePrice:d 6:belowPrice:d 7:aboveVolume:l 8:marketCapAbove:d 9:marketCapBelow:d 19:averageOptionVolumeAbove:l 20:scannerSettingPairs:s 21:stockTypeFilter:s 22:scannerSubscriptionFilterOptions:m 23:scannerSubscriptionOptions:m
    . ScannerDataElement 1:rank:i 2:contract:Contract 3:marketName:s 4:distance:s 5:benchmark:s 6:projection:s 7:comboKey:s
    . NewsProvider 1:providerCode:s 2:providerName:s
    . FamilyCode 1:accountId:s 2:familyCode:s
    . LockAndExitConfig 1:autoLogoffTime:s 2:autoLogoffPeriod:s 3:autoLogoffType:s
    . MessageConfig 1:id:i 2:title:s 3:message:s 4:defaultAction:s 5:enabled:b
    . ApiConfig 1:precautions:ApiPrecautionsConfig 2:settings:ApiSettingsConfig
    . ApiPrecautionsConfig 1:bypassOrderPrecautions:b 2:bypassBondWarning:b 3:bypassNegativeYieldConfirmation:b 4:bypassCalledBondWarning:b 5:bypassSameActionPairTradeWarning:b 6:bypassFlaggedAccountsWarning:b 7:bypassPriceBasedVolatilityWarning:b 8:bypassRedirectOrderWarning:b 9:bypassNoOverfillProtection:b 10:bypassRouteMarketableToBBO:b
    . ApiSettingsConfig 1:readOnlyApi:b 3:downloadOpenOrdersOnConnection:b 5:prepareDailyPnL:b 8:socketPort:i 12:exposeTradingScheduleToApi:b 18:masterClientId:i 26:rejectMessagesAboveMaxRate:b 29:sendInstrumentTimezone:s 31:maintainAndResubmitOrdersOnReconnect:b 32:historicalDataMaxSize:i 34:optionExerciseRequestType:s 35:allowLocalhostOnly:b 36:trustedIPs:*s
    . OrdersConfig 1:smartRouting:OrdersSmartRoutingConfig
    . OrdersSmartRoutingConfig 1:seekPriceImprovement:b 2:preOpenReroute:b 3:doNotRouteToDarkPools:b 4:defaultAlgorithm:s
    . UpdateConfigWarning 1:messageId:i 2:title:s 3:message:s

    > 1@206 MarketDataRequest 1:reqId:i 2:contract:Contract 3:genericTickList:s 4:snapshot:b 5:regulatorySnapshot:b 6:marketDataOptions:m
    > 2@206 CancelMarketData 1:reqId:i
    > 3@203 PlaceOrderRequest 1:orderId:i 2:contract:Contract 3:order:Order 4:attachedOrders:AttachedOrders
    > 4@203 CancelOrderRequest 1:orderId:i 2:orderCancel:OrderCancel
    > 5@204 OpenOrdersRequest
    > 6@207 AccountDataRequest 1:subscribe:b 2:acctCode:s
    > 7@201 ExecutionRequest 1:reqId:i 2:executionFilter:ExecutionFilter
    > 8@213 IdsRequest 1:numIds:i
    > 9@205 ContractDataRequest 1:reqId:i 2:contract:Contract
    > 10@206 MarketDepthRequest 1:reqId:i 2:contract:Contract 3:numRows:i 4:isSmartDepth:b 5:marketDepthOptions:m
    > 11@206 CancelMarketDepth 1:reqId:i 2:isSmartDepth:b
    > 12@209 NewsBulletinsRequest 1:allMessages:b
    > 13@209 CancelNewsBulletins
    > 14@213 SetServerLogLevelRequest 1:logLevel:i
    > 15@204 AutoOpenOrdersRequest 1:autoBind:b
    > 16@204 AllOpenOrdersRequest
    > 17@207 ManagedAccountsRequest
    > 20@208 HistoricalDataRequest 1:reqId:i 2:contract:Contract 3:endDateTime:s 4:barSizeSetting:s 5:duration:s 6:useRTH:b 7:whatToShow:s 8:formatDate:i 9:keepUpToDate:b 10:chartOptions:m
    > 21@211 ExerciseOptionsRequest 1:orderId:i 2:contract:Contract 3:exerciseAction:i 4:exerciseQuantity:i 5:account:s 6:override:b 7:manualOrderTime:s 8:customerAccount:s 9:professionalCustomer:b
    > 22@210 ScannerSubscriptionRequest 1:reqId:i 2:scannerSubscription:ScannerSubscription
    > 23@210 CancelScannerSubscription 1:reqId:i
    > 24@210 ScannerParametersRequest
    > 25@208 CancelHistoricalData 1:reqId:i
    > 49@213 CurrentTimeRequest
    > 50@208 RealTimeBarsRequest 1:reqId:i 2:contract:Contract 3:barSize:i 4:whatToShow:s 5:useRTH:b 6:realTimeBarsOptions:m
    > 51@208 CancelRealTimeBars 1:reqId:i
    > 54@211 CalculateImpliedVolatilityRequest 1:reqId:i 2:contract:Contract 3:optionPrice:d 4:underPrice:d 5:impliedVolatilityOptions:m
    > 55@211 CalculateOptionPriceRequest 1:reqId:i 2:contract:Contract 3:volatility:d 4:underPrice:d 5:optionPriceOptions:m
    > 56@211 CancelCalculateImpliedVolatility 1:reqId:i
    > 57@211 CancelCalculateOptionPrice 1:reqId:i
    > 58@203 GlobalCancelRequest 1:orderCancel:OrderCancel
    > 59@206 MarketDataTypeRequest 1:marketDataType:i
    > 61@207 PositionsRequest
    > 62@207 AccountSummaryRequest 1:reqId:i 2:group:s 3:tags:s
    > 63@207 CancelAccountSummary 1:reqId:i
    > 64@207 CancelPositions
    > 71@213 StartApiRequest 1:clientId:i 2:optionalCapabilities:s
    > 74@207 PositionsMultiRequest 1:reqId:i 2:account:s 3:modelCode:s
    > 75@207 CancelPositionsMulti 1:reqId:i
    > 76@207 AccountUpdatesMultiRequest 1:reqId:i 2:account:s 3:modelCode:s 4:ledgerAndNLV:b
    > 77@207 CancelAccountUpdatesMulti 1:reqId:i
    > 78@212 SecDefOptParamsRequest 1:reqId:i 2:underlyingSymbol:s 3:futFopExchange:s 4:underlyingSecType:s 5:underlyingConId:i
    > 80@212 FamilyCodesRequest
    > 81@212 MatchingSymbolsRequest 1:reqId:i 2:pattern:s
    > 82@213 MarketDepthExchangesRequest
    > 83@212 SmartComponentsRequest 1:reqId:i 2:bboExchange:s
    > 84@209 NewsArticleRequest 1:reqId:i 2:providerCode:s 3:articleId:s 4:newsArticleOptions:m
    > 85@209 NewsProvidersRequest
    > 86@209 HistoricalNewsRequest 1:reqId:i 2:conId:i 3:providerCodes:s 4:startDateTime:s 5:endDateTime:s 6:totalResults:i 7:historicalNewsOptions:m
    > 87@208 HeadTimestampRequest 1:reqId:i 2:contract:Contract 3:useRTH:b 4:whatToShow:s 5:formatDate:i
    > 88@208 HistogramDataRequest 1:reqId:i 2:contract:Contract 3:useRTH:b 4:timePeriod:s
    > 89@208 CancelHistogramData 1:reqId:i
    > 90@208 CancelHeadTimestamp 1:reqId:i
    > 91@212 MarketRuleRequest 1:marketRuleId:i
    > 92@210 PnLRequest 1:reqId:i 2:account:s 3:modelCode:s
    > 93@210 CancelPnL 1:reqId:i
    > 94@210 PnLSingleRequest 1:reqId:i 2:account:s 3:modelCode:s 4:conId:i
    > 95@210 CancelPnLSingle 1:reqId:i
    > 96@208 HistoricalTicksRequest 1:reqId:i 2:contract:Contract 3:startDateTime:s 4:endDateTime:s 5:numberOfTicks:i 6:whatToShow:s 7:useRTH:b 8:ignoreSize:b 9:miscOptions:m
    > 97@208 TickByTickRequest 1:reqId:i 2:contract:Contract 3:tickType:s 4:numberOfTicks:i 5:ignoreSize:b
    > 98@208 CancelTickByTick 1:reqId:i
    > 99@204 CompletedOrdersRequest 1:apiOnly:b
    > 104@212 UserInfoRequest 1:reqId:i
    > 105@213 CurrentTimeInMillisRequest
    > 106@215 CancelContractData 1:reqId:i
    > 107@215 CancelHistoricalTicks 1:reqId:i
    > 108@219 ConfigRequest 1:reqId:i
    > 109@221 UpdateConfigRequest 1:reqId:i 2:lockAndExit:LockAndExitConfig 3:messages:*MessageConfig 4:api:ApiConfig 5:orders:OrdersConfig 6:acceptedWarnings:*UpdateConfigWarning 7:resetAPIOrderSequence:b

    < 1@206 TickPrice 1:reqId:i 2:tickType:i 3:price:d 4:size:s 5:attrMask:i
    < 2@206 TickSize 1:reqId:i 2:tickType:i 3:size:s
    < 3@203 OrderStatus 1:orderId:i 2:status:s 3:filled:s 4:remaining:s 5:avgFillPrice:d 6:permId:l 7:parentId:i 8:lastFillPrice:d 9:clientId:i 10:whyHeld:s 11:mktCapPrice:d
    < 4@201 ErrorMessage 1:id:i 2:errorTime:l 3:errorCode:i 4:errorMsg:s 5:advancedOrderRejectJson:s
    < 5@203 OpenOrder 1:orderId:i 2:contract:Contract 3:order:Order 4:orderState:OrderState
    < 6@207 AccountValue 1:key:s 2:value:s 3:currency:s 4:accountName:s
    < 7@207 PortfolioValue 1:contract:Contract 2:position:s 3:marketPrice:d 4:marketValue:d 5:averageCost:d 6:unrealizedPNL:d 7:realizedPNL:d 8:accountName:s
    < 8@207 AccountUpdateTime 1:timeStamp:s
    < 9@213 NextValidId 1:orderId:i
    < 10@205 ContractData 1:reqId:i 2:contract:Contract 3:contractDetails:ContractDetails
    < 18@205 BondContractData 1:reqId:i 2:contract:Contract 3:contractDetails:ContractDetails
    < 11@201 ExecutionDetails 1:reqId:i 2:contract:Contract 3:execution:Execution
    < 12@206 MarketDepth 1:reqId:i 2:marketDepthData:MarketDepthData
    < 13@206 MarketDepthL2 1:reqId:i 2:marketDepthData:MarketDepthData
    < 14@209 NewsBulletin 1:newsMsgId:i 2:newsMsgType:i 3:newsMessage:s 4:originatingExch:s
    < 15@207 ManagedAccounts 1:accountsList:s
    < 17@208 HistoricalData 1:reqId:i 2:historicalDataBars:*HistoricalDataBar
    < 19@210 ScannerParameters 1:xml:s
    < 20@210 ScannerData 1:reqId:i 2:scannerDataElement:*ScannerDataElement
    < 21@206 TickOptionComputation 1:reqId:i 2:tickType:i 3:tickAttrib:i 4:impliedVol:d 5:delta:d 6:optPrice:d 7:pvDividend:d 8:gamma:d 9:vega:d 10:theta:d 11:undPrice:d
    < 45@206 TickGeneric 1:reqId:i 2:tickType:i 3:value:d
    < 46@206 TickString 1:reqId:i 2:tickType:i 3:value:s
    < 49@213 CurrentTime 1:currentTime:l
    < 50@208 RealTimeBarTick 1:reqId:i 2:time:l 3:open:d 4:high:d 5:low:d 6:close:d 7:volume:s 8:WAP:s 9:count:i
    < 52@205 ContractDataEnd 1:reqId:i
    < 53@203 OpenOrdersEnd
    < 54@207 AccountDataEnd 1:accountName:s
    < 55@201 ExecutionDetailsEnd 1:reqId:i
    < 57@206 TickSnapshotEnd 1:reqId:i
    < 58@206 MarketDataType 1:reqId:i 2:marketDataType:i
    < 59@211 CommissionAndFeesReport 1:execId:s 2:commissionAndFees:d 3:currency:s 4:realizedPNL:d 5:bondYield:d 6:yieldRedemptionDate:s
    < 61@207 Position 1:account:s 2:contract:Contract 3:position:s 4:avgCost:d
    < 62@207 PositionEnd
    < 63@207 AccountSummary 1:reqId:i 2:account:s 3:tag:s 4:value:s 5:currency:s
    < 64@207 AccountSummaryEnd 1:reqId:i
    < 71@207 PositionMulti 1:reqId:i 2:account:s 3:contract:Contract 4:position:s 5:avgCost:d 6:modelCode:s
    < 72@207 PositionMultiEnd 1:reqId:i
    < 73@207 AccountUpdateMulti 1:reqId:i 2:account:s 3:modelCode:s 4:key:s 5:value:s 6:currency:s
    < 74@207 AccountUpdateMultiEnd 1:reqId:i
    < 75@212 SecDefOptParameter 1:reqId:i 2:exchange:s 3:underlyingConId:i 4:tradingClass:s 5:multiplier:s 6:expirations:*s 7:strikes:*d
    < 76@212 SecDefOptParameterEnd 1:reqId:i
    < 78@212 FamilyCodes 1:familyCodes:*FamilyCode
    < 79@212 SymbolSamples 1:reqId:i 2:contractDescriptions:*ContractDescription
    < 80@213 MarketDepthExchanges 1:depthMarketDataDescriptions:*DepthMarketDataDescription
    < 81@206 TickReqParams 1:reqId:i 2:minTick:s 3:bboExchange:s 4:snapshotPermissions:i 5:lastPricePrecision:s 6:lastSizePrecision:s
    < 82@212 SmartComponents 1:reqId:i 2:smartComponents:*SmartComponent
    < 83@209 NewsArticle 1:reqId:i 2:articleType:i 3:articleText:s
    < 84@209 TickNews 1:reqId:i 2:timestamp:l 3:providerCode:s 4:articleId:s 5:headline:s 6:extraData:s
    < 85@209 NewsProviders 1:newsProviders:*NewsProvider
    < 86@209 HistoricalNews 1:reqId:i 2:time:s 3:providerCode:s 4:articleId:s 5:headline:s
    < 87@209 HistoricalNewsEnd 1:reqId:i 2:hasMore:b
    < 88@208 HeadTimestamp 1:reqId:i 2:headTimestamp:s
    < 89@208 HistogramData 1:reqId:i 2:histogramDataEntries:*HistogramDataEntry
    < 90@208 HistoricalDataUpdate 1:reqId:i 2:historicalDataBar:HistoricalDataBar
    < 91@211 RerouteMarketDataRequest 1:reqId:i 2:conId:i 3:exchange:s
    < 92@211 RerouteMarketDepthRequest 1:reqId:i 2:conId:i 3:exchange:s
    < 93@212 MarketRule 1:marketRuleId:i 2:priceIncrements:*PriceIncrement
    < 94@210 PnL 1:reqId:i 2:dailyPnL:d 3:unrealizedPnL:d 4:realizedPnL:d
    < 95@210 PnLSingle 1:reqId:i 2:position:s 3:dailyPnL:d 4:unrealizedPnL:d 5:realizedPnL:d 6:value:d
    < 96@208 HistoricalTicks 1:reqId:i 2:historicalTicks:*HistoricalTick 3:isDone:b
    < 97@208 HistoricalTicksBidAsk 1:reqId:i 2:historicalTicksBidAsk:*HistoricalTickBidAsk 3:isDone:b
    < 98@208 HistoricalTicksLast 1:reqId:i 2:historicalTicksLast:*HistoricalTickLast 3:isDone:b
    < 99@208 TickByTickData 1:reqId:i 2:tickType:i 3:historicalTickLast:HistoricalTickLast 4:historicalTickBidAsk:HistoricalTickBidAsk 5:historicalTickMidPoint:HistoricalTick
    < 100@203 OrderBound 1:permId:l 2:clientId:i 3:orderId:i
    < 101@204 CompletedOrder 1:contract:Contract 2:order:Order 3:orderState:OrderState
    < 102@204 CompletedOrdersEnd
    < 106@208 HistoricalSchedule 1:reqId:i 2:startDateTime:s 3:endDateTime:s 4:timeZone:s 5:historicalSessions:*HistoricalSession
    < 107@212 UserInfo 1:reqId:i 2:whiteBrandingId:s
    < 108@208 HistoricalDataEnd 1:reqId:i 2:startDateStr:s 3:endDateStr:s
    < 109@213 CurrentTimeInMillis 1:currentTimeInMillis:l
    < 110@219 ConfigResponse 1:reqId:i 2:lockAndExit:LockAndExitConfig 3:messages:*MessageConfig 4:api:ApiConfig 5:orders:OrdersConfig
    < 111@221 UpdateConfigResponse 1:reqId:i 2:status:s 3:message:s 4:changedFields:*s 5:errors:*s 6:warnings:*UpdateConfigWarning
    """

    /// The order of the fields in the text form at server version 200 and above. `=n` a constant, `-` an empty place, `a.b` a
    /// field of a part, `#name` a counted list of values, `name(...)` a counted list of parts, `{legs}` the legs of a combination,
    /// `{contract}` the twelve places that describe a contract in most requests.
    static let textTable = """
    StartApiRequest =2 clientId optionalCapabilities
    ManagedAccountsRequest =1
    CurrentTimeRequest =1
    CurrentTimeInMillisRequest
    IdsRequest =1 numIds
    SetServerLogLevelRequest =1 logLevel
    MarketDataTypeRequest =1 marketDataType
    MarketDataRequest =11 reqId {contract} {legs} - genericTickList snapshot regulatorySnapshot -
    CancelMarketData =2 reqId
    MarketDepthRequest =5 reqId {contract} numRows isSmartDepth -
    CancelMarketDepth =1 reqId isSmartDepth
    TickByTickRequest reqId {contract} tickType numberOfTicks ignoreSize
    CancelTickByTick reqId
    ContractDataRequest =8 reqId {contract} contract.includeExpired contract.secIdType contract.secId contract.issuerId
    HistoricalDataRequest reqId {contract} contract.includeExpired endDateTime barSizeSetting duration useRTH whatToShow formatDate {legs} keepUpToDate -
    CancelHistoricalData =1 reqId
    HeadTimestampRequest reqId {contract} contract.includeExpired useRTH whatToShow formatDate
    CancelHeadTimestamp reqId
    HistogramDataRequest reqId {contract} contract.includeExpired useRTH timePeriod
    CancelHistogramData reqId
    SecDefOptParamsRequest reqId underlyingSymbol futFopExchange underlyingSecType underlyingConId
    MatchingSymbolsRequest reqId pattern
    MarketRuleRequest marketRuleId
    AccountSummaryRequest =1 reqId group tags
    CancelAccountSummary =1 reqId
    AccountDataRequest =2 subscribe acctCode
    PositionsRequest =1
    CancelPositions =1
    PnLRequest reqId account modelCode
    CancelPnL reqId
    PnLSingleRequest reqId account modelCode conId
    CancelPnLSingle reqId
    OpenOrdersRequest =1
    AllOpenOrdersRequest =1

    NextValidId =1 orderId
    ManagedAccounts =1 accountsList
    CurrentTime =1 currentTime
    CurrentTimeInMillis currentTimeInMillis
    ErrorMessage id errorCode errorMsg advancedOrderRejectJson errorTime
    OpenOrdersEnd =1
    MarketDataType =1 reqId marketDataType
    TickReqParams reqId minTick bboExchange snapshotPermissions
    TickPrice =6 reqId tickType price size attrMask
    TickSize =6 reqId tickType size
    TickGeneric =6 reqId tickType value
    TickString =6 reqId tickType value
    TickSnapshotEnd =1 reqId
    TickOptionComputation reqId tickType tickAttrib impliedVol delta optPrice pvDividend gamma vega theta undPrice
    MarketDepth =1 reqId marketDepthData.position marketDepthData.operation marketDepthData.side marketDepthData.price marketDepthData.size
    MarketDepthL2 =1 reqId marketDepthData.position marketDepthData.marketMaker marketDepthData.operation marketDepthData.side marketDepthData.price marketDepthData.size marketDepthData.isSmartDepth
    ContractData reqId contract.symbol contract.secType contract.lastTradeDateOrContractMonth contract.lastTradeDate contract.strike contract.right contract.exchange contract.currency contract.localSymbol contractDetails.marketName contract.tradingClass contract.conId contractDetails.minTick contract.multiplier contractDetails.orderTypes contractDetails.validExchanges contractDetails.priceMagnifier contractDetails.underConId contractDetails.longName contract.primaryExch contractDetails.contractMonth contractDetails.industry contractDetails.category contractDetails.subcategory contractDetails.timeZoneId contractDetails.tradingHours contractDetails.liquidHours contractDetails.evRule contractDetails.evMultiplier =0 contractDetails.aggGroup contractDetails.underSymbol contractDetails.underSecType contractDetails.marketRuleIds contractDetails.realExpirationDate contractDetails.stockType contractDetails.minSize contractDetails.sizeIncrement contractDetails.suggestedSizeIncrement contractDetails.ineligibilityReasonList( id description )
    ContractDataEnd =1 reqId
    HistoricalData reqId historicalDataBars( date open high low close volume WAP barCount )
    HistoricalDataEnd reqId startDateStr endDateStr
    HistoricalDataUpdate reqId historicalDataBar.barCount historicalDataBar.date historicalDataBar.open historicalDataBar.close historicalDataBar.high historicalDataBar.low historicalDataBar.WAP historicalDataBar.volume
    HistoricalSchedule reqId startDateTime endDateTime timeZone historicalSessions( startDateTime endDateTime refDate )
    HeadTimestamp reqId headTimestamp
    HistogramData reqId histogramDataEntries( price size )
    SecDefOptParameter reqId exchange underlyingConId tradingClass multiplier #expirations #strikes
    SecDefOptParameterEnd reqId
    SymbolSamples reqId contractDescriptions( contract.conId contract.symbol contract.secType contract.primaryExch contract.currency #derivativeSecTypes contract.description contract.issuerId )
    MarketRule marketRuleId priceIncrements( lowEdge increment )
    AccountSummary =1 reqId account tag value currency
    AccountSummaryEnd =1 reqId
    AccountValue =2 key value currency accountName
    AccountUpdateTime =1 timeStamp
    AccountDataEnd =1 accountName
    Position =3 account contract.conId contract.symbol contract.secType contract.lastTradeDateOrContractMonth contract.strike contract.right contract.multiplier contract.exchange contract.currency contract.localSymbol contract.tradingClass position avgCost
    PositionEnd =1
    PnL reqId dailyPnL unrealizedPnL realizedPnL
    PnLSingle reqId position dailyPnL unrealizedPnL realizedPnL value
    """

    private static let contractPlaces: [Place] = [
        "conId", "symbol", "secType", "lastTradeDateOrContractMonth", "strike", "right", "multiplier",
        "exchange", "primaryExch", "currency", "localSymbol", "tradingClass"
    ].map { Place.field("contract.\($0)") }

    // MARK: - Reading the tables

    private static let parsed: (layouts: [String: Layout], textForms: [String: [Place]], faults: [String]) = {
        var faults: [String] = []
        var layouts: [String: Layout] = [:]
        for line in binaryTable.split(separator: "\n") {
            var words = line.split(separator: " ").map(String.init)
            guard let mark = words.first, words.count >= 2 else { continue }
            words.removeFirst()
            var id = 0
            var binaryFrom = 0
            let direction: Direction = mark == ">" ? .request : (mark == "<" ? .event : .part)
            if direction != .part {
                let head = words.removeFirst().split(separator: "@").compactMap { Int($0) }
                guard head.count == 2 else {
                    faults.append("No number and version in: \(line.prefix(40))")
                    continue
                }
                (id, binaryFrom) = (head[0], head[1])
            }
            let name = words.removeFirst()
            var byName: [String: Field] = [:]
            var byNumber: [Int: Field] = [:]
            for word in words {
                guard let field = field(from: word) else {
                    faults.append("\(name): cannot read \(word)")
                    continue
                }
                if byNumber[field.number] != nil || byName[field.name] != nil {
                    faults.append("\(name): \(word) is there twice")
                }
                byName[field.name] = field
                byNumber[field.number] = field
            }
            if layouts[name] != nil { faults.append("\(name) is there twice") }
            layouts[name] = Layout(
                name: name, direction: direction, id: id, binaryFrom: binaryFrom, byName: byName, byNumber: byNumber
            )
        }
        for layout in layouts.values {
            for case .group(let part) in layout.byName.values.map(\.kind) where layouts[part] == nil {
                faults.append("\(layout.name) has a part \(part) that is not in the table")
            }
        }

        var textForms: [String: [Place]] = [:]
        for line in textTable.split(separator: "\n") {
            var words = ArraySlice(line.split(separator: " ").map(String.init))
            guard let name = words.popFirst() else { continue }
            guard let layout = layouts[name] else {
                faults.append("Text form of an unknown message \(name)")
                continue
            }
            let places = places(from: &words)
            for case .field(let path) in places where kind(of: path, in: layout, layouts: layouts) == nil {
                faults.append("Text form of \(name) names an unknown field \(path)")
            }
            textForms[name] = places
        }
        return (layouts, textForms, faults)
    }()

    private static func field(from word: String) -> Field? {
        let parts = word.split(separator: ":").map(String.init)
        guard parts.count == 3, let number = Int(parts[0]), number > 0 else { return nil }
        var type = parts[2]
        let isRepeated = type.hasPrefix("*")
        if isRepeated { type.removeFirst() }
        let kind: Kind
        switch type {
        case "i": kind = .int32
        case "l": kind = .int64
        case "b": kind = .flag
        case "d": kind = .real
        case "s": kind = .text
        case "m": kind = .pairs
        default:
            guard type.count > 2 else { return nil }
            kind = .group(type)
        }
        return Field(number: number, name: parts[1], kind: kind, isRepeated: isRepeated)
    }

    private static func places(from words: inout ArraySlice<String>) -> [Place] {
        var result: [Place] = []
        while let word = words.popFirst() {
            if word == ")" { return result }
            if word == "-" {
                result.append(.blank)
            } else if word == "{contract}" {
                result.append(contentsOf: contractPlaces)
            } else if word == "{legs}" {
                result.append(.legs)
            } else if word.hasPrefix("=") {
                result.append(.constant(String(word.dropFirst())))
            } else if word.hasPrefix("#") {
                result.append(.values(String(word.dropFirst())))
            } else if word.hasSuffix("(") {
                result.append(.groups(String(word.dropLast()), places(from: &words)))
            } else {
                result.append(.field(word))
            }
        }
        return result
    }

    /// The type of a field given by its path, or `nil` when there is no such field.
    static func kind(of path: String, in layout: Layout) -> Field? {
        kind(of: path, in: layout, layouts: layouts)
    }

    private static func kind(of path: String, in layout: Layout, layouts: [String: Layout]) -> Field? {
        let steps = path.split(separator: ".").map(String.init)
        var current = layout
        for (index, step) in steps.enumerated() {
            guard let field = current.byName[step] else { return nil }
            if index == steps.count - 1 { return field }
            guard case .group(let part) = field.kind, let next = layouts[part] else { return nil }
            current = next
        }
        return nil
    }
}
