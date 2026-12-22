import Foundation

// MARK: - Market Data Types, Tick Types & Attributes

/// IB `reqMarketDataType` / `marketDataType` levels (`IB-INTERFACES.md` §2.3, `GATEWAY-FACTS.md` §Quotes).
public enum IBMarketDataType: Int32, Sendable, Hashable, CaseIterable {
    case realTime = 1
    case frozen = 2
    case delayed = 3
    case delayedFrozen = 4
}

/// IB `TickType` numeric identifiers (`0..113`; `IB-INTERFACES.md` §2.3–2.5, `GATEWAY-FACTS.md`).
public enum IBTickType: Int32, Sendable, Hashable {
    case bidSize = 0
    case bid = 1
    case ask = 2
    case askSize = 3
    case last = 4
    case lastSize = 5
    case high = 6
    case low = 7
    case volume = 8
    case close = 9
    case bidOptionComputation = 10
    case askOptionComputation = 11
    case lastOptionComputation = 12
    case modelOption = 13
    case open = 14
    case low13Week = 15
    case high13Week = 16
    case low26Week = 17
    case high26Week = 18
    case low52Week = 19
    case high52Week = 20
    case avgVolume = 21
    case openInterest = 22
    case optionHistoricalVol = 23
    case optionImpliedVol = 24
    case optionBidExch = 25
    case optionAskExch = 26
    case optionCallOpenInterest = 27
    case optionPutOpenInterest = 28
    case optionCallVolume = 29
    case optionPutVolume = 30
    case indexFuturePremium = 31
    case bidExch = 32
    case askExch = 33
    case auctionVolume = 34
    case auctionPrice = 35
    case auctionImbalance = 36
    case markPrice = 37
    case lastTimestamp = 45
    case shortable = 46
    case rtVolume = 48
    case halted = 49
    case custOptionComputation = 53
    case tradeCount = 54
    case tradeRate = 55
    case volumeRate = 56
    case lastRthTrade = 57
    case rtHistoricalVol = 58
    case ibDividends = 59
    case regulatoryImbalance = 61
    case newsTick = 62
    case shortTermVolume3Min = 63
    case shortTermVolume5Min = 64
    case shortTermVolume10Min = 65
    case delayedBid = 66
    case delayedAsk = 67
    case delayedLast = 68
    case delayedBidSize = 69
    case delayedAskSize = 70
    case delayedLastSize = 71
    case delayedHigh = 72
    case delayedLow = 73
    case delayedVolume = 74
    case delayedClose = 75
    case delayedOpen = 76
    case rtTrdVolume = 77
    case delayedBidOption = 80
    case delayedAskOption = 81
    case delayedLastOption = 82
    case delayedModelOption = 83
    case lastExch = 84
    case lastRegTime = 85
    case avgOptVolume = 87
    case delayedLastTimestamp = 88
    case shortableShares = 89
    case delayedHalted = 90
    case etfNavClose = 92
    case etfNavPriorClose = 93
    case etfNavBid = 94
    case etfNavAsk = 95
    case etfNavLast = 96
    case etfFrozenNavLast = 97
    case etfNavHigh = 98
    case etfNavLow = 99
    case oddLotBid = 105
    case oddLotAsk = 106
    case oddLotBidSize = 107
    case oddLotAskSize = 108
    case oddLotBidExch = 109
    case oddLotAskExch = 110
    case comboImpliedBid = 112
    case comboImpliedAsk = 113

    public var isDelayed: Bool {
        switch self {
        case .delayedBid, .delayedAsk, .delayedLast,
             .delayedBidSize, .delayedAskSize, .delayedLastSize,
             .delayedHigh, .delayedLow, .delayedVolume, .delayedClose, .delayedOpen,
             .delayedBidOption, .delayedAskOption, .delayedLastOption, .delayedModelOption,
             .delayedLastTimestamp, .delayedHalted:
            return true
        default:
            return false
        }
    }
}

/// Bitmask attributes on `TickPrice` (`attrMask`: bit 0 = `canAutoExecute`, bit 1 = `pastLimit`, bit 2 = `preOpen`).
public struct IBTickAttrib: Sendable, Equatable, Hashable {
    public var canAutoExecute: Bool
    public var pastLimit: Bool
    public var preOpen: Bool

    public init(
        canAutoExecute: Bool = false,
        pastLimit: Bool = false,
        preOpen: Bool = false
    ) {
        self.canAutoExecute = canAutoExecute
        self.pastLimit = pastLimit
        self.preOpen = preOpen
    }

    public init(attrMask: Int32) {
        let valid = IBWireSentinels.normalizeOptionalInt32(attrMask) ?? 0
        self.canAutoExecute = (valid & 1) != 0
        self.pastLimit = (valid & 2) != 0
        self.preOpen = (valid & 4) != 0
    }

    public var attrMask: Int32 {
        var mask: Int32 = 0
        if canAutoExecute { mask |= 1 }
        if pastLimit { mask |= 2 }
        if preOpen { mask |= 4 }
        return mask
    }
}

/// Trade tick attributes (`TickAttribLast`, tags `1..2`).
public struct IBTickAttribLast: Sendable, Equatable, Hashable {
    public var pastLimit: Bool
    public var unreported: Bool

    public init(pastLimit: Bool = false, unreported: Bool = false) {
        self.pastLimit = pastLimit
        self.unreported = unreported
    }

    public init(classicMask: Int32) {
        self.pastLimit = (classicMask & 1) != 0
        self.unreported = (classicMask & 2) != 0
    }

    public var classicMask: Int32 {
        var mask: Int32 = 0
        if pastLimit { mask |= 1 }
        if unreported { mask |= 2 }
        return mask
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeBool(fieldNumber: 1, pastLimit)
        writer.writeBool(fieldNumber: 2, unreported)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickAttribLast {
        var attrib = IBTickAttribLast()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): attrib.pastLimit = try reader.readBool()
            case (2, .varint): attrib.unreported = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return attrib
    }
}

/// Quote tick attributes (`TickAttribBidAsk`, tags `1..2`).
public struct IBTickAttribBidAsk: Sendable, Equatable, Hashable {
    public var bidPastLow: Bool
    public var askPastHigh: Bool

    public init(bidPastLow: Bool = false, askPastHigh: Bool = false) {
        self.bidPastLow = bidPastLow
        self.askPastHigh = askPastHigh
    }

    /// Classic `TickByTick` BidAsk bitmask (`bit 0 = bidPastLow`, `bit 1 = askPastHigh`).
    public init(tickByTickMask: Int32) {
        self.bidPastLow = (tickByTickMask & 1) != 0
        self.askPastHigh = (tickByTickMask & 2) != 0
    }

    public var tickByTickMask: Int32 {
        var mask: Int32 = 0
        if bidPastLow { mask |= 1 }
        if askPastHigh { mask |= 2 }
        return mask
    }

    /// Classic `HistoricalTicksBidAsk` bitmask (`bit 0 = askPastHigh`, `bit 1 = bidPastLow`).
    public init(historicalTicksMask: Int32) {
        self.askPastHigh = (historicalTicksMask & 1) != 0
        self.bidPastLow = (historicalTicksMask & 2) != 0
    }

    public var historicalTicksMask: Int32 {
        var mask: Int32 = 0
        if askPastHigh { mask |= 1 }
        if bidPastLow { mask |= 2 }
        return mask
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeBool(fieldNumber: 1, bidPastLow)
        writer.writeBool(fieldNumber: 2, askPastHigh)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickAttribBidAsk {
        var attrib = IBTickAttribBidAsk()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): attrib.bidPastLow = try reader.readBool()
            case (2, .varint): attrib.askPastHigh = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return attrib
    }
}

/// Depth book row operation (`0 = insert`, `1 = update`, `2 = delete`).
public enum IBDepthOperation: Int32, Sendable, Hashable {
    case insert = 0
    case update = 1
    case delete = 2
}

/// Depth book side (`0 = ask`, `1 = bid`).
public enum IBDepthSide: Int32, Sendable, Hashable {
    case ask = 0
    case bid = 1
}

/// Market depth update row (`MarketDepthData`, tags `1..7`; `GATEWAY-FACTS.md` §Quotes, depth and history).
public struct IBMarketDepthRow: Sendable, Equatable, Hashable {
    public var position: Int32
    public var operation: Int32
    public var side: Int32
    public var price: Double
    public var size: Decimal?
    public var marketMaker: String?
    public var isSmartDepth: Bool?

    public init(
        position: Int32,
        operation: Int32,
        side: Int32,
        price: Double,
        size: Decimal?,
        marketMaker: String? = nil,
        isSmartDepth: Bool? = nil
    ) {
        self.position = position
        self.operation = operation
        self.side = side
        self.price = price
        self.size = size
        self.marketMaker = (marketMaker?.isEmpty == true) ? nil : marketMaker
        self.isSmartDepth = isSmartDepth
    }

    public var operationKind: IBDepthOperation? { IBDepthOperation(rawValue: operation) }
    public var sideKind: IBDepthSide? { IBDepthSide(rawValue: side) }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, position)
        writer.writeInt32(fieldNumber: 2, operation)
        writer.writeInt32(fieldNumber: 3, side)
        writer.writeDouble(fieldNumber: 4, price)
        writer.writeNonEmptyString(fieldNumber: 5, size.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 6, marketMaker)
        writer.writeBool(fieldNumber: 7, isSmartDepth)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketDepthRow {
        var row = IBMarketDepthRow(position: 0, operation: 0, side: 0, price: 0, size: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): row.position = try reader.readInt32()
            case (2, .varint): row.operation = try reader.readInt32()
            case (3, .varint): row.side = try reader.readInt32()
            case (4, .fixed64): row.price = try reader.readDouble()
            case (5, .lengthDelimited): row.size = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (6, .lengthDelimited):
                let mm = try reader.readString()
                row.marketMaker = mm.isEmpty ? nil : mm
            case (7, .varint): row.isSmartDepth = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return row
    }
}

/// Depth exchange capability descriptor (`DepthMarketDataDescription`, tags `1..5`).
public struct IBDepthMarketDataDescription: Sendable, Equatable, Hashable {
    public var exchange: String
    public var secType: String
    public var listingExch: String?
    public var serviceDataType: String?
    public var aggGroup: Int32?

    public init(
        exchange: String,
        secType: String,
        listingExch: String? = nil,
        serviceDataType: String? = nil,
        aggGroup: Int32? = nil
    ) {
        self.exchange = exchange
        self.secType = secType
        self.listingExch = (listingExch?.isEmpty == true) ? nil : listingExch
        self.serviceDataType = (serviceDataType?.isEmpty == true) ? nil : serviceDataType
        self.aggGroup = IBWireSentinels.normalizeOptionalInt32(aggGroup)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, exchange)
        writer.writeNonEmptyString(fieldNumber: 2, secType)
        writer.writeNonEmptyString(fieldNumber: 3, listingExch)
        writer.writeNonEmptyString(fieldNumber: 4, serviceDataType)
        writer.writeInt32(fieldNumber: 5, aggGroup)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBDepthMarketDataDescription {
        var desc = IBDepthMarketDataDescription(exchange: "", secType: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): desc.exchange = try reader.readString()
            case (2, .lengthDelimited): desc.secType = try reader.readString()
            case (3, .lengthDelimited):
                let l = try reader.readString()
                desc.listingExch = l.isEmpty ? nil : l
            case (4, .lengthDelimited):
                let s = try reader.readString()
                desc.serviceDataType = s.isEmpty ? nil : s
            case (5, .varint): desc.aggGroup = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return desc
    }
}

/// SMART component venue letter mapping (`SmartComponent`, tags `1..3`).
public struct IBSmartComponent: Sendable, Equatable, Hashable {
    public var bitNumber: Int32
    public var exchange: String
    public var exchangeLetter: String

    public init(bitNumber: Int32, exchange: String, exchangeLetter: String) {
        self.bitNumber = bitNumber
        self.exchange = exchange
        self.exchangeLetter = exchangeLetter
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, bitNumber)
        writer.writeNonEmptyString(fieldNumber: 2, exchange)
        writer.writeNonEmptyString(fieldNumber: 3, exchangeLetter)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSmartComponent {
        var comp = IBSmartComponent(bitNumber: 0, exchange: "", exchangeLetter: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): comp.bitNumber = try reader.readInt32()
            case (2, .lengthDelimited): comp.exchange = try reader.readString()
            case (3, .lengthDelimited): comp.exchangeLetter = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return comp
    }
}

// MARK: - Outgoing Market Data & Option Model Requests

/// `REQ_MARKET_DATA_TYPE` (`OUT 59`, Protobuf from `sv 206`).
public struct IBMarketDataTypeRequest: Sendable, Equatable, Hashable {
    public var marketDataType: Int32

    public init(marketDataType: Int32) {
        self.marketDataType = marketDataType
    }

    public init(type: IBMarketDataType) {
        self.marketDataType = type.rawValue
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, marketDataType)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketDataTypeRequest {
        var mdType: Int32 = 1
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): mdType = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMarketDataTypeRequest(marketDataType: mdType)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(marketDataType)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketDataTypeRequest {
        _ = try reader.readInt() // VERSION
        return IBMarketDataTypeRequest(marketDataType: try reader.readInt32())
    }
}

/// `REQ_MKT_DATA` (`OUT 1`, Protobuf from `sv 206`).
public struct IBMarketDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var genericTickList: String
    public var snapshot: Bool
    public var regulatorySnapshot: Bool
    public var marketDataOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        genericTickList: String = "",
        snapshot: Bool = false,
        regulatorySnapshot: Bool = false,
        marketDataOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.genericTickList = genericTickList
        self.snapshot = snapshot
        self.regulatorySnapshot = regulatorySnapshot
        self.marketDataOptions = marketDataOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 3, genericTickList)
        writer.writeTrueBool(fieldNumber: 4, snapshot)
        writer.writeTrueBool(fieldNumber: 5, regulatorySnapshot)
        writer.writeStringMap(fieldNumber: 6, marketDataOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketDataRequest {
        var req = IBMarketDataRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited): req.genericTickList = try reader.readString()
            case (4, .varint): req.snapshot = try reader.readBool()
            case (5, .varint): req.regulatorySnapshot = try reader.readBool()
            case (6, .lengthDelimited): try reader.readStringMapEntry(into: &req.marketDataOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(11) // VERSION = 11
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        if contract.secType == "BAG" {
            writer.writeInt(contract.comboLegs.count)
            for leg in contract.comboLegs {
                writer.writeInt32(leg.conId)
                writer.writeInt32(leg.ratio)
                try writer.writeString(leg.action)
                try writer.writeString(leg.exchange)
            }
        }
        if let dn = contract.deltaNeutralContract {
            writer.writeBool(true)
            writer.writeInt32(dn.conId)
            try writer.writeDouble(dn.delta)
            try writer.writeDouble(dn.price)
        } else {
            writer.writeBool(false)
        }
        try writer.writeString(genericTickList)
        writer.writeBool(snapshot)
        writer.writeBool(regulatorySnapshot)
        try writer.writeTagValues(marketDataOptions.keys.sorted().map { ($0, marketDataOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketDataRequest {
        _ = try reader.readInt() // VERSION = 11
        let reqId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        if contract.secType == "BAG" {
            let legCount = try reader.readInt()
            if legCount > 0 {
                for _ in 0..<legCount {
                    let conId = try reader.readInt32()
                    let ratio = try reader.readInt32()
                    let action = try reader.readString()
                    let exch = try reader.readString()
                    contract.comboLegs.append(IBWireComboLeg(conId: conId, ratio: ratio, action: action, exchange: exch))
                }
            }
        }
        if try reader.readBool() {
            contract.deltaNeutralContract = IBWireDeltaNeutralContract(
                conId: try reader.readInt32(),
                delta: try reader.readDouble(),
                price: try reader.readDouble()
            )
        }
        let genericTicks = try reader.readString()
        let snapshot = try reader.readBool()
        let regSnapshot = try reader.readBool()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBMarketDataRequest(
            reqId: reqId,
            contract: contract,
            genericTickList: genericTicks,
            snapshot: snapshot,
            regulatorySnapshot: regSnapshot,
            marketDataOptions: options
        )
    }
}

/// `CANCEL_MKT_DATA` (`OUT 2`, Protobuf from `sv 206`).
public struct IBCancelMarketDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelMarketDataRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelMarketDataRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(2) // VERSION = 2
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelMarketDataRequest {
        _ = try reader.readInt() // VERSION
        return IBCancelMarketDataRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_MKT_DEPTH` (`OUT 10`, Protobuf from `sv 206`).
public struct IBMarketDepthRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var numRows: Int32
    public var isSmartDepth: Bool
    public var marketDepthOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        numRows: Int32 = 10,
        isSmartDepth: Bool = true,
        marketDepthOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.numRows = numRows
        self.isSmartDepth = isSmartDepth
        self.marketDepthOptions = marketDepthOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeInt32(fieldNumber: 3, numRows)
        writer.writeTrueBool(fieldNumber: 4, isSmartDepth)
        writer.writeStringMap(fieldNumber: 5, marketDepthOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketDepthRequest {
        var req = IBMarketDepthRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            numRows: 0,
            isSmartDepth: false
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .varint): req.numRows = try reader.readInt32()
            case (4, .varint): req.isSmartDepth = try reader.readBool()
            case (5, .lengthDelimited): try reader.readStringMapEntry(into: &req.marketDepthOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(5) // VERSION = 5
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeInt32(numRows)
        writer.writeBool(isSmartDepth)
        try writer.writeTagValues(marketDepthOptions.keys.sorted().map { ($0, marketDepthOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketDepthRequest {
        _ = try reader.readInt() // VERSION = 5
        let reqId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let numRows = try reader.readInt32()
        let isSmartDepth = try reader.readBool()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBMarketDepthRequest(
            reqId: reqId,
            contract: contract,
            numRows: numRows,
            isSmartDepth: isSmartDepth,
            marketDepthOptions: options
        )
    }
}

/// `CANCEL_MKT_DEPTH` (`OUT 11`, Protobuf from `sv 206`).
public struct IBCancelMarketDepthRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var isSmartDepth: Bool

    public init(reqId: Int32, isSmartDepth: Bool = true) {
        self.reqId = reqId
        self.isSmartDepth = isSmartDepth
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeTrueBool(fieldNumber: 2, isSmartDepth)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelMarketDepthRequest {
        var reqId: Int32 = 0
        var isSmartDepth = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): isSmartDepth = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelMarketDepthRequest(reqId: reqId, isSmartDepth: isSmartDepth)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        writer.writeBool(isSmartDepth)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelMarketDepthRequest {
        _ = try reader.readInt() // VERSION
        let reqId = try reader.readInt32()
        let smart = reader.hasMore ? try reader.readBool() : false
        return IBCancelMarketDepthRequest(reqId: reqId, isSmartDepth: smart)
    }
}

/// `REQ_SMART_COMPONENTS` (`OUT 83`, Protobuf from `sv 212`).
public struct IBSmartComponentsRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var bboExchange: String

    public init(reqId: Int32, bboExchange: String) {
        self.reqId = reqId
        self.bboExchange = bboExchange
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, bboExchange)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSmartComponentsRequest {
        var reqId: Int32 = 0
        var exch = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): exch = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSmartComponentsRequest(reqId: reqId, bboExchange: exch)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(bboExchange)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBSmartComponentsRequest {
        IBSmartComponentsRequest(reqId: try reader.readInt32(), bboExchange: try reader.readString())
    }
}

/// `REQ_TICK_BY_TICK_DATA` (`OUT 97`, Protobuf from `sv 208`).
public struct IBTickByTickRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    /// `"Last"`, `"AllLast"`, `"BidAsk"`, or `"MidPoint"`.
    public var tickType: String
    public var numberOfTicks: Int32
    public var ignoreSize: Bool

    public init(
        reqId: Int32,
        contract: IBWireContract,
        tickType: String = "AllLast",
        numberOfTicks: Int32 = 0,
        ignoreSize: Bool = false
    ) {
        self.reqId = reqId
        self.contract = contract
        self.tickType = tickType
        self.numberOfTicks = numberOfTicks
        self.ignoreSize = ignoreSize
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 3, tickType)
        writer.writeInt32(fieldNumber: 4, numberOfTicks)
        writer.writeTrueBool(fieldNumber: 5, ignoreSize)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickByTickRequest {
        var req = IBTickByTickRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            tickType: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited): req.tickType = try reader.readString()
            case (4, .varint): req.numberOfTicks = try reader.readInt32()
            case (5, .varint): req.ignoreSize = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        try writer.writeString(tickType)
        writer.writeInt32(numberOfTicks)
        writer.writeBool(ignoreSize)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickByTickRequest {
        let reqId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let tickType = try reader.readString()
        let numberOfTicks = try reader.readInt32()
        let ignoreSize = try reader.readBool()
        return IBTickByTickRequest(
            reqId: reqId,
            contract: contract,
            tickType: tickType,
            numberOfTicks: numberOfTicks,
            ignoreSize: ignoreSize
        )
    }
}

/// `CANCEL_TICK_BY_TICK_DATA` (`OUT 98`, Protobuf from `sv 208`).
public struct IBCancelTickByTickRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelTickByTickRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelTickByTickRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelTickByTickRequest {
        IBCancelTickByTickRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_CALC_IMPLIED_VOLAT` (`OUT 54`, Protobuf from `sv 211`).
public struct IBCalculateImpliedVolatilityRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var optionPrice: Double
    public var underPrice: Double
    public var impliedVolatilityOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        optionPrice: Double,
        underPrice: Double,
        impliedVolatilityOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.optionPrice = optionPrice
        self.underPrice = underPrice
        self.impliedVolatilityOptions = impliedVolatilityOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeDouble(fieldNumber: 3, optionPrice)
        writer.writeDouble(fieldNumber: 4, underPrice)
        writer.writeStringMap(fieldNumber: 5, impliedVolatilityOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCalculateImpliedVolatilityRequest {
        var req = IBCalculateImpliedVolatilityRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            optionPrice: 0,
            underPrice: 0
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .fixed64): req.optionPrice = try reader.readDouble()
            case (4, .fixed64): req.underPrice = try reader.readDouble()
            case (5, .lengthDelimited): try reader.readStringMapEntry(into: &req.impliedVolatilityOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(3) // VERSION = 3
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        try writer.writeDouble(optionPrice)
        try writer.writeDouble(underPrice)
        try writer.writeTagValues(impliedVolatilityOptions.keys.sorted().map { ($0, impliedVolatilityOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCalculateImpliedVolatilityRequest {
        _ = try reader.readInt() // VERSION = 3
        let reqId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let optPrice = try reader.readDouble()
        let undPrice = try reader.readDouble()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBCalculateImpliedVolatilityRequest(
            reqId: reqId,
            contract: contract,
            optionPrice: optPrice,
            underPrice: undPrice,
            impliedVolatilityOptions: options
        )
    }
}

/// `CANCEL_CALC_IMPLIED_VOLAT` (`OUT 56`, Protobuf from `sv 211`).
public struct IBCancelCalculateImpliedVolatilityRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelCalculateImpliedVolatilityRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelCalculateImpliedVolatilityRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelCalculateImpliedVolatilityRequest {
        _ = try reader.readInt()
        return IBCancelCalculateImpliedVolatilityRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_CALC_OPTION_PRICE` (`OUT 55`, Protobuf from `sv 211`).
public struct IBCalculateOptionPriceRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var volatility: Double
    public var underPrice: Double
    public var optionPriceOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        volatility: Double,
        underPrice: Double,
        optionPriceOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.volatility = volatility
        self.underPrice = underPrice
        self.optionPriceOptions = optionPriceOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeDouble(fieldNumber: 3, volatility)
        writer.writeDouble(fieldNumber: 4, underPrice)
        writer.writeStringMap(fieldNumber: 5, optionPriceOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCalculateOptionPriceRequest {
        var req = IBCalculateOptionPriceRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            volatility: 0,
            underPrice: 0
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .fixed64): req.volatility = try reader.readDouble()
            case (4, .fixed64): req.underPrice = try reader.readDouble()
            case (5, .lengthDelimited): try reader.readStringMapEntry(into: &req.optionPriceOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(3) // VERSION = 3
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        try writer.writeDouble(volatility)
        try writer.writeDouble(underPrice)
        try writer.writeTagValues(optionPriceOptions.keys.sorted().map { ($0, optionPriceOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCalculateOptionPriceRequest {
        _ = try reader.readInt() // VERSION = 3
        let reqId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let vol = try reader.readDouble()
        let undPrice = try reader.readDouble()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBCalculateOptionPriceRequest(
            reqId: reqId,
            contract: contract,
            volatility: vol,
            underPrice: undPrice,
            optionPriceOptions: options
        )
    }
}

/// `CANCEL_CALC_OPTION_PRICE` (`OUT 57`, Protobuf from `sv 211`).
public struct IBCancelCalculateOptionPriceRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelCalculateOptionPriceRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelCalculateOptionPriceRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelCalculateOptionPriceRequest {
        _ = try reader.readInt()
        return IBCancelCalculateOptionPriceRequest(reqId: try reader.readInt32())
    }
}

// MARK: - Incoming Market Data Events

/// `MARKET_DATA_TYPE` (`IN 58`).
public struct IBMarketDataTypeEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var marketDataType: Int32

    public init(reqId: Int32, marketDataType: Int32) {
        self.reqId = reqId
        self.marketDataType = marketDataType
    }

    public var kind: IBMarketDataType? { IBMarketDataType(rawValue: marketDataType) }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, marketDataType)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketDataTypeEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var mdType: Int32 = 1
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): mdType = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMarketDataTypeEvent(reqId: reqId, marketDataType: mdType)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        writer.writeInt32(marketDataType)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketDataTypeEvent {
        _ = try reader.readInt()
        return IBMarketDataTypeEvent(reqId: try reader.readInt32(), marketDataType: try reader.readInt32())
    }
}

/// `TICK_PRICE` (`IN 1`, tags `1..5`; `ANSWERS.md`, `GATEWAY-FACTS.md` §Quotes).
///
/// Preserves `rawPrice` and `size` (`Decimal?`) for exact wire round-trip while normalizing `-1` with `size == 0` ("no quote") and `DBL_MAX` to `nil` in `price` / `priceDecimal`.
public struct IBTickPriceEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var tickType: Int32
    public var rawPrice: Double?
    public var size: Decimal?
    public var attrib: IBTickAttrib

    public init(
        reqId: Int32,
        tickType: Int32,
        rawPrice: Double?,
        size: Decimal? = nil,
        attrib: IBTickAttrib = IBTickAttrib()
    ) {
        self.reqId = reqId
        self.tickType = tickType
        self.rawPrice = IBWireSentinels.normalizeOptionalDouble(rawPrice)
        self.size = size
        self.attrib = attrib
    }

    public var tickKind: IBTickType? { IBTickType(rawValue: tickType) }

    /// True when IB sent `-1` with `size == 0` indicating no quote (`GATEWAY-FACTS.md`).
    public var isNoQuote: Bool {
        rawPrice == -1.0 && (size ?? 0) == 0
    }

    /// Normalized quote price (`nil` when `rawPrice` is unset, `< 0`, or `-1` with `size == 0`).
    public var price: Double? {
        let sizeDouble = size.map { NSDecimalNumber(decimal: $0).doubleValue }
        return IBWireSentinels.normalizeQuotePrice(rawPrice, size: sizeDouble)
    }

    /// Normalized quote price as a `Decimal` (`ANSWERS.md`: prices, sizes and volumes read as decimals).
    public var priceDecimal: Decimal? {
        guard let price else { return nil }
        return IBWireSentinels.parseOptionalDecimal(String(price))
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, tickType)
        writer.writeDouble(fieldNumber: 3, rawPrice)
        writer.writeNonEmptyString(fieldNumber: 4, size.map(IBWireSentinels.formatDecimal))
        writer.writeInt32(fieldNumber: 5, attrib.attrMask)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickPriceEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var tickType: Int32 = 0
        var rawPrice: Double?
        var size: Decimal?
        var attrMask: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): tickType = try reader.readInt32()
            case (3, .fixed64): rawPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (4, .lengthDelimited): size = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (5, .varint): attrMask = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickPriceEvent(
            reqId: reqId,
            tickType: tickType,
            rawPrice: rawPrice,
            size: size,
            attrib: IBTickAttrib(attrMask: attrMask)
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(6) // VERSION = 6
        writer.writeInt32(reqId)
        writer.writeInt32(tickType)
        writer.writeOptionalDouble(rawPrice)
        writer.writeDecimal(size)
        writer.writeInt32(attrib.attrMask)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickPriceEvent {
        _ = try reader.readInt() // VERSION = 6
        let reqId = try reader.readInt32()
        let tickType = try reader.readInt32()
        let rawPrice = try reader.readOptionalDouble()
        let size = try reader.readOptionalDecimal()
        let mask = try reader.readInt32()
        return IBTickPriceEvent(
            reqId: reqId,
            tickType: tickType,
            rawPrice: rawPrice,
            size: size,
            attrib: IBTickAttrib(attrMask: mask)
        )
    }
}

/// `TICK_SIZE` (`IN 2`, tags `1..3`; decimal string sizes including fractional volumes, `ANSWERS.md` & `GATEWAY-FACTS.md`).
public struct IBTickSizeEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var tickType: Int32
    public var size: Decimal?

    public init(reqId: Int32, tickType: Int32, size: Decimal?) {
        self.reqId = reqId
        self.tickType = tickType
        self.size = size
    }

    public var tickKind: IBTickType? { IBTickType(rawValue: tickType) }

    public var sizeDouble: Double? {
        size.map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, tickType)
        writer.writeNonEmptyString(fieldNumber: 3, size.map(IBWireSentinels.formatDecimal))
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickSizeEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var tickType: Int32 = 0
        var size: Decimal?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): tickType = try reader.readInt32()
            case (3, .lengthDelimited): size = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickSizeEvent(reqId: reqId, tickType: tickType, size: size)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(6) // VERSION = 6
        writer.writeInt32(reqId)
        writer.writeInt32(tickType)
        writer.writeDecimal(size)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickSizeEvent {
        _ = try reader.readInt() // VERSION
        let reqId = try reader.readInt32()
        let tickType = try reader.readInt32()
        let size = try reader.readOptionalDecimal()
        return IBTickSizeEvent(reqId: reqId, tickType: tickType, size: size)
    }
}

/// `TICK_OPTION_COMPUTATION` (`IN 21`, tags `1..11`; normalizes `-1`, `-2`, and `DBL_MAX` uncomputed sentinels to `nil`).
public struct IBTickOptionComputationEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var tickType: Int32
    /// `0` = return-based, `1` = price-based.
    public var tickAttrib: Int32?
    public var impliedVol: Double?
    public var delta: Double?
    public var optPrice: Double?
    public var pvDividend: Double?
    public var gamma: Double?
    public var vega: Double?
    public var theta: Double?
    public var undPrice: Double?

    public init(
        reqId: Int32,
        tickType: Int32,
        tickAttrib: Int32? = 0,
        impliedVol: Double? = nil,
        delta: Double? = nil,
        optPrice: Double? = nil,
        pvDividend: Double? = nil,
        gamma: Double? = nil,
        vega: Double? = nil,
        theta: Double? = nil,
        undPrice: Double? = nil
    ) {
        self.reqId = reqId
        self.tickType = tickType
        self.tickAttrib = IBWireSentinels.normalizeOptionalInt32(tickAttrib)
        self.impliedVol = IBWireSentinels.normalizeNonNegativeOptionMetric(impliedVol)
        self.delta = IBWireSentinels.normalizeOptionGreek(delta)
        self.optPrice = IBWireSentinels.normalizeNonNegativeOptionMetric(optPrice)
        self.pvDividend = IBWireSentinels.normalizeNonNegativeOptionMetric(pvDividend)
        self.gamma = IBWireSentinels.normalizeOptionGreek(gamma)
        self.vega = IBWireSentinels.normalizeOptionGreek(vega)
        self.theta = IBWireSentinels.normalizeOptionGreek(theta)
        self.undPrice = IBWireSentinels.normalizeNonNegativeOptionMetric(undPrice)
    }

    public var tickKind: IBTickType? { IBTickType(rawValue: tickType) }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, tickType)
        writer.writeInt32(fieldNumber: 3, tickAttrib)
        writer.writeDouble(fieldNumber: 4, impliedVol)
        writer.writeDouble(fieldNumber: 5, delta)
        writer.writeDouble(fieldNumber: 6, optPrice)
        writer.writeDouble(fieldNumber: 7, pvDividend)
        writer.writeDouble(fieldNumber: 8, gamma)
        writer.writeDouble(fieldNumber: 9, vega)
        writer.writeDouble(fieldNumber: 10, theta)
        writer.writeDouble(fieldNumber: 11, undPrice)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickOptionComputationEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var tickType: Int32 = 0
        var tickAttrib: Int32?
        var impliedVol: Double?
        var delta: Double?
        var optPrice: Double?
        var pvDividend: Double?
        var gamma: Double?
        var vega: Double?
        var theta: Double?
        var undPrice: Double?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): tickType = try reader.readInt32()
            case (3, .varint): tickAttrib = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (4, .fixed64): impliedVol = IBWireSentinels.normalizeNonNegativeOptionMetric(try reader.readDouble())
            case (5, .fixed64): delta = IBWireSentinels.normalizeOptionGreek(try reader.readDouble())
            case (6, .fixed64): optPrice = IBWireSentinels.normalizeNonNegativeOptionMetric(try reader.readDouble())
            case (7, .fixed64): pvDividend = IBWireSentinels.normalizeNonNegativeOptionMetric(try reader.readDouble())
            case (8, .fixed64): gamma = IBWireSentinels.normalizeOptionGreek(try reader.readDouble())
            case (9, .fixed64): vega = IBWireSentinels.normalizeOptionGreek(try reader.readDouble())
            case (10, .fixed64): theta = IBWireSentinels.normalizeOptionGreek(try reader.readDouble())
            case (11, .fixed64): undPrice = IBWireSentinels.normalizeNonNegativeOptionMetric(try reader.readDouble())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickOptionComputationEvent(
            reqId: reqId,
            tickType: tickType,
            tickAttrib: tickAttrib,
            impliedVol: impliedVol,
            delta: delta,
            optPrice: optPrice,
            pvDividend: pvDividend,
            gamma: gamma,
            vega: vega,
            theta: theta,
            undPrice: undPrice
        )
    }

    /// Encodes `TICK_OPTION_COMPUTATION` in classic field order (`sv >= 176`, no leading `version` since `sv >= 156`).
    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt32(tickType)
        writer.writeInt32(tickAttrib ?? 0)
        try writer.writeDouble(impliedVol ?? -1.0)
        try writer.writeDouble(delta ?? -2.0)
        try writer.writeDouble(optPrice ?? -1.0)
        try writer.writeDouble(pvDividend ?? -1.0)
        try writer.writeDouble(gamma ?? -2.0)
        try writer.writeDouble(vega ?? -2.0)
        try writer.writeDouble(theta ?? -2.0)
        try writer.writeDouble(undPrice ?? -1.0)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickOptionComputationEvent {
        let reqId = try reader.readInt32()
        let tickType = try reader.readInt32()
        let tickAttrib = try reader.readOptionalInt32()
        let impliedVol = try reader.readNonNegativeOptionMetric()
        let delta = try reader.readOptionGreek()
        let optPrice = try reader.readNonNegativeOptionMetric()
        let pvDividend = try reader.readNonNegativeOptionMetric()
        let gamma = try reader.readOptionGreek()
        let vega = try reader.readOptionGreek()
        let theta = try reader.readOptionGreek()
        let undPrice = try reader.readNonNegativeOptionMetric()
        return IBTickOptionComputationEvent(
            reqId: reqId,
            tickType: tickType,
            tickAttrib: tickAttrib,
            impliedVol: impliedVol,
            delta: delta,
            optPrice: optPrice,
            pvDividend: pvDividend,
            gamma: gamma,
            vega: vega,
            theta: theta,
            undPrice: undPrice
        )
    }
}

/// `TICK_GENERIC` (`IN 45`).
public struct IBTickGenericEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var tickType: Int32
    public var value: Double?

    public init(reqId: Int32, tickType: Int32, value: Double?) {
        self.reqId = reqId
        self.tickType = tickType
        self.value = IBWireSentinels.normalizeOptionalDouble(value)
    }

    public var tickKind: IBTickType? { IBTickType(rawValue: tickType) }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, tickType)
        writer.writeDouble(fieldNumber: 3, value)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickGenericEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var tickType: Int32 = 0
        var value: Double?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): tickType = try reader.readInt32()
            case (3, .fixed64): value = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickGenericEvent(reqId: reqId, tickType: tickType, value: value)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(6) // VERSION = 6
        writer.writeInt32(reqId)
        writer.writeInt32(tickType)
        writer.writeOptionalDouble(value)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickGenericEvent {
        _ = try reader.readInt()
        return IBTickGenericEvent(
            reqId: try reader.readInt32(),
            tickType: try reader.readInt32(),
            value: try reader.readOptionalDouble()
        )
    }
}

/// `TICK_STRING` (`IN 46`).
public struct IBTickStringEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var tickType: Int32
    public var value: String

    public init(reqId: Int32, tickType: Int32, value: String) {
        self.reqId = reqId
        self.tickType = tickType
        self.value = value
    }

    public var tickKind: IBTickType? { IBTickType(rawValue: tickType) }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, tickType)
        writer.writeString(fieldNumber: 3, value)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickStringEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var tickType: Int32 = 0
        var value = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): tickType = try reader.readInt32()
            case (3, .lengthDelimited): value = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickStringEvent(reqId: reqId, tickType: tickType, value: value)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(6) // VERSION = 6
        writer.writeInt32(reqId)
        writer.writeInt32(tickType)
        try writer.writeRawUTF8String(value)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickStringEvent {
        _ = try reader.readInt()
        return IBTickStringEvent(
            reqId: try reader.readInt32(),
            tickType: try reader.readInt32(),
            value: try reader.readString()
        )
    }
}

/// `TICK_REQ_PARAMS` (`IN 81`, tags `1..6`).
public struct IBTickReqParamsEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var minTick: Decimal?
    public var bboExchange: String
    public var snapshotPermissions: Int32?
    public var lastPricePrecision: Decimal?
    public var lastSizePrecision: Decimal?

    public init(
        reqId: Int32,
        minTick: Decimal?,
        bboExchange: String,
        snapshotPermissions: Int32? = nil,
        lastPricePrecision: Decimal? = nil,
        lastSizePrecision: Decimal? = nil
    ) {
        self.reqId = reqId
        self.minTick = minTick
        self.bboExchange = bboExchange
        self.snapshotPermissions = IBWireSentinels.normalizeOptionalInt32(snapshotPermissions)
        self.lastPricePrecision = lastPricePrecision
        self.lastSizePrecision = lastSizePrecision
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, minTick.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 3, bboExchange)
        writer.writeInt32(fieldNumber: 4, snapshotPermissions)
        writer.writeNonEmptyString(fieldNumber: 5, lastPricePrecision.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 6, lastSizePrecision.map(IBWireSentinels.formatDecimal))
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickReqParamsEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var minTick: Decimal?
        var bboExch = ""
        var perms: Int32?
        var pricePrec: Decimal?
        var sizePrec: Decimal?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): minTick = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (3, .lengthDelimited): bboExch = try reader.readString()
            case (4, .varint): perms = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (5, .lengthDelimited): pricePrec = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (6, .lengthDelimited): sizePrec = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickReqParamsEvent(
            reqId: reqId,
            minTick: minTick,
            bboExchange: bboExch,
            snapshotPermissions: perms,
            lastPricePrecision: pricePrec,
            lastSizePrecision: sizePrec
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeDecimal(minTick)
        try writer.writeString(bboExchange)
        writer.writeOptionalInt32(snapshotPermissions)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickReqParamsEvent {
        let reqId = try reader.readInt32()
        let minTick = try reader.readOptionalDecimal()
        let bbo = try reader.readString()
        let perms = try reader.readOptionalInt32()
        return IBTickReqParamsEvent(reqId: reqId, minTick: minTick, bboExchange: bbo, snapshotPermissions: perms)
    }
}

/// `TICK_SNAPSHOT_END` (`IN 57`).
public struct IBTickSnapshotEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickSnapshotEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBTickSnapshotEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickSnapshotEndEvent {
        _ = try reader.readInt()
        return IBTickSnapshotEndEvent(reqId: try reader.readInt32())
    }
}

/// `MARKET_DEPTH` (`IN 12`) and `MARKET_DEPTH_L2` (`IN 13`).
public struct IBMarketDepthEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var isLevel2: Bool
    public var row: IBMarketDepthRow

    public init(reqId: Int32, isLevel2: Bool, row: IBMarketDepthRow) {
        self.reqId = reqId
        self.isLevel2 = isLevel2
        self.row = row
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { row.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader, isLevel2: Bool) throws -> IBMarketDepthEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var row = IBMarketDepthRow(position: 0, operation: 0, side: 0, price: 0, size: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                row = try IBMarketDepthRow.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMarketDepthEvent(reqId: reqId, isLevel2: isLevel2, row: row)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
        writer.writeInt32(row.position)
        if isLevel2 {
            try writer.writeString(row.marketMaker ?? "")
        }
        writer.writeInt32(row.operation)
        writer.writeInt32(row.side)
        try writer.writeDouble(row.price)
        writer.writeDecimal(row.size)
        if isLevel2 {
            writer.writeBool(row.isSmartDepth ?? false)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, isLevel2: Bool) throws -> IBMarketDepthEvent {
        _ = try reader.readInt() // VERSION
        let reqId = try reader.readInt32()
        let pos = try reader.readInt32()
        let mm = isLevel2 ? try reader.readOptionalString() : nil
        let op = try reader.readInt32()
        let side = try reader.readInt32()
        let price = try reader.readDouble()
        let size = try reader.readOptionalDecimal()
        let smart = (isLevel2 && reader.hasMore) ? try reader.readBool() : nil
        return IBMarketDepthEvent(
            reqId: reqId,
            isLevel2: isLevel2,
            row: IBMarketDepthRow(
                position: pos,
                operation: op,
                side: side,
                price: price,
                size: size,
                marketMaker: mm,
                isSmartDepth: smart
            )
        )
    }
}

/// `MKT_DEPTH_EXCHANGES` (`IN 80`).
public struct IBMarketDepthExchangesEvent: Sendable, Equatable, Hashable {
    public var descriptions: [IBDepthMarketDataDescription]

    public init(descriptions: [IBDepthMarketDataDescription]) {
        self.descriptions = descriptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        for desc in descriptions {
            writer.writeNestedMessage(fieldNumber: 1) { desc.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBMarketDepthExchangesEvent {
        var descs: [IBDepthMarketDataDescription] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                descs.append(try IBDepthMarketDataDescription.decodeProto(from: &sub))
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBMarketDepthExchangesEvent(descriptions: descs)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(descriptions.count)
        for desc in descriptions {
            try writer.writeString(desc.exchange)
            try writer.writeString(desc.secType)
            try writer.writeString(desc.listingExch ?? "")
            try writer.writeString(desc.serviceDataType ?? "")
            writer.writeOptionalInt32(desc.aggGroup)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBMarketDepthExchangesEvent {
        let count = try reader.readInt()
        var descs: [IBDepthMarketDataDescription] = []
        if count > 0 {
            for _ in 0..<count {
                let exch = try reader.readString()
                let secType = try reader.readString()
                let listing = try reader.readOptionalString()
                let service = try reader.readOptionalString()
                let agg = try reader.readOptionalInt32()
                descs.append(
                    IBDepthMarketDataDescription(
                        exchange: exch,
                        secType: secType,
                        listingExch: listing,
                        serviceDataType: service,
                        aggGroup: agg
                    )
                )
            }
        }
        return IBMarketDepthExchangesEvent(descriptions: descs)
    }
}

/// `SMART_COMPONENTS` (`IN 82`).
public struct IBSmartComponentsEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var components: [IBSmartComponent]

    public init(reqId: Int32, components: [IBSmartComponent]) {
        self.reqId = reqId
        self.components = components
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for comp in components {
            writer.writeNestedMessage(fieldNumber: 2) { comp.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBSmartComponentsEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var comps: [IBSmartComponent] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                comps.append(try IBSmartComponent.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBSmartComponentsEvent(reqId: reqId, components: comps)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt(components.count)
        for comp in components {
            writer.writeInt32(comp.bitNumber)
            try writer.writeString(comp.exchange)
            try writer.writeString(comp.exchangeLetter)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBSmartComponentsEvent {
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var comps: [IBSmartComponent] = []
        if count > 0 {
            for _ in 0..<count {
                comps.append(
                    IBSmartComponent(
                        bitNumber: try reader.readInt32(),
                        exchange: try reader.readString(),
                        exchangeLetter: try reader.readString()
                    )
                )
            }
        }
        return IBSmartComponentsEvent(reqId: reqId, components: comps)
    }
}

/// Discriminated payload of `TICK_BY_TICK` (`IN 99`, `TickByTickData`, tags `1..5`).
public enum IBTickByTickPayload: Sendable, Equatable, Hashable {
    /// `tickType == 1` (`Last`) or `2` (`AllLast`).
    case trade(tickType: Int32, tick: IBHistoricalTickLast)
    /// `tickType == 3` (`BidAsk`).
    case bidAsk(IBHistoricalTickBidAsk)
    /// `tickType == 4` (`MidPoint`).
    case midPoint(IBHistoricalTickMidPoint)

    public var numericTickType: Int32 {
        switch self {
        case .trade(let tickType, _): return tickType
        case .bidAsk: return 3
        case .midPoint: return 4
        }
    }
}

/// `TICK_BY_TICK` (`IN 99`, tags `1..5`).
public struct IBTickByTickEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var payload: IBTickByTickPayload

    public init(reqId: Int32, payload: IBTickByTickPayload) {
        self.reqId = reqId
        self.payload = payload
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, payload.numericTickType)
        switch payload {
        case .trade(_, let tick):
            writer.writeNestedMessage(fieldNumber: 3) { tick.encodeProto(into: &$0) }
        case .bidAsk(let tick):
            writer.writeNestedMessage(fieldNumber: 4) { tick.encodeProto(into: &$0) }
        case .midPoint(let tick):
            writer.writeNestedMessage(fieldNumber: 5) { tick.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickByTickEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var tickType: Int32 = 0
        var lastTick: IBHistoricalTickLast?
        var bidAskTick: IBHistoricalTickBidAsk?
        var midTick: IBHistoricalTickMidPoint?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): tickType = try reader.readInt32()
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                lastTick = try IBHistoricalTickLast.decodeProto(from: &sub)
            case (4, .lengthDelimited):
                var sub = try reader.readSubmessage()
                bidAskTick = try IBHistoricalTickBidAsk.decodeProto(from: &sub)
            case (5, .lengthDelimited):
                var sub = try reader.readSubmessage()
                midTick = try IBHistoricalTickMidPoint.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        let payload: IBTickByTickPayload
        switch tickType {
        case 1, 2:
            payload = .trade(tickType: tickType, tick: lastTick ?? IBHistoricalTickLast(time: 0, price: 0, size: nil))
        case 3:
            payload = .bidAsk(bidAskTick ?? IBHistoricalTickBidAsk(time: 0, priceBid: 0, priceAsk: 0, sizeBid: nil, sizeAsk: nil))
        case 4:
            payload = .midPoint(midTick ?? IBHistoricalTickMidPoint(time: 0, price: 0, size: nil))
        default:
            if let lastTick {
                payload = .trade(tickType: 2, tick: lastTick)
            } else if let bidAskTick {
                payload = .bidAsk(bidAskTick)
            } else {
                payload = .midPoint(midTick ?? IBHistoricalTickMidPoint(time: 0, price: 0, size: nil))
            }
        }
        return IBTickByTickEvent(reqId: reqId, payload: payload)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt32(payload.numericTickType)
        switch payload {
        case .trade(_, let tick):
            writer.writeInt64(tick.time)
            try writer.writeDouble(tick.price)
            writer.writeDecimal(tick.size)
            writer.writeInt32(tick.attrib.classicMask)
            try writer.writeString(tick.exchange)
            try writer.writeString(tick.specialConditions)
        case .bidAsk(let tick):
            writer.writeInt64(tick.time)
            try writer.writeDouble(tick.priceBid)
            try writer.writeDouble(tick.priceAsk)
            writer.writeDecimal(tick.sizeBid)
            writer.writeDecimal(tick.sizeAsk)
            writer.writeInt32(tick.attrib.tickByTickMask)
        case .midPoint(let tick):
            writer.writeInt64(tick.time)
            try writer.writeDouble(tick.price)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickByTickEvent {
        let reqId = try reader.readInt32()
        let tickType = try reader.readInt32()
        let time = try reader.readInt64()
        let payload: IBTickByTickPayload
        switch tickType {
        case 1, 2:
            let price = try reader.readDouble()
            let size = try reader.readOptionalDecimal()
            let mask = try reader.readInt32()
            let exch = try reader.readString()
            let cond = try reader.readString()
            payload = .trade(
                tickType: tickType,
                tick: IBHistoricalTickLast(
                    time: time,
                    attrib: IBTickAttribLast(classicMask: mask),
                    price: price,
                    size: size,
                    exchange: exch,
                    specialConditions: cond
                )
            )
        case 3:
            let bidPrice = try reader.readDouble()
            let askPrice = try reader.readDouble()
            let bidSize = try reader.readOptionalDecimal()
            let askSize = try reader.readOptionalDecimal()
            let mask = try reader.readInt32()
            payload = .bidAsk(
                IBHistoricalTickBidAsk(
                    time: time,
                    attrib: IBTickAttribBidAsk(tickByTickMask: mask),
                    priceBid: bidPrice,
                    priceAsk: askPrice,
                    sizeBid: bidSize,
                    sizeAsk: askSize
                )
            )
        default:
            let mid = try reader.readDouble()
            payload = .midPoint(IBHistoricalTickMidPoint(time: time, price: mid, size: nil))
        }
        return IBTickByTickEvent(reqId: reqId, payload: payload)
    }
}

/// `REROUTE_MKT_DATA_REQ` (`IN 91`) and `REROUTE_MKT_DEPTH_REQ` (`IN 92`).
public struct IBRerouteRequestEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var conId: Int32
    public var exchange: String
    public var isDepth: Bool

    public init(reqId: Int32, conId: Int32, exchange: String, isDepth: Bool) {
        self.reqId = reqId
        self.conId = conId
        self.exchange = exchange
        self.isDepth = isDepth
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, conId)
        writer.writeNonEmptyString(fieldNumber: 3, exchange)
    }

    public static func decodeProto(from reader: inout ProtoReader, isDepth: Bool) throws -> IBRerouteRequestEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var conId: Int32 = 0
        var exch = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): conId = try reader.readInt32()
            case (3, .lengthDelimited): exch = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBRerouteRequestEvent(reqId: reqId, conId: conId, exchange: exch, isDepth: isDepth)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt32(conId)
        try writer.writeString(exchange)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, isDepth: Bool) throws -> IBRerouteRequestEvent {
        IBRerouteRequestEvent(
            reqId: try reader.readInt32(),
            conId: try reader.readInt32(),
            exchange: try reader.readString(),
            isDepth: isDepth
        )
    }
}
