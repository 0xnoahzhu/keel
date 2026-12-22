import Foundation

// MARK: - Historical, Scanner & News Shared Structures

/// Historical OHLCV bar (`HistoricalDataBar`, tags `1..8`; fractional share volumes preserved as `Decimal?`).
public struct IBHistoricalDataBar: Sendable, Equatable, Hashable {
    public var date: String
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Decimal?
    public var wap: Decimal?
    public var barCount: Int32?

    public init(
        date: String,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Decimal? = nil,
        wap: Decimal? = nil,
        barCount: Int32? = nil
    ) {
        self.date = date
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.wap = wap
        self.barCount = IBWireSentinels.normalizeOptionalInt32(barCount)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, date)
        writer.writeDouble(fieldNumber: 2, open)
        writer.writeDouble(fieldNumber: 3, high)
        writer.writeDouble(fieldNumber: 4, low)
        writer.writeDouble(fieldNumber: 5, close)
        writer.writeNonEmptyString(fieldNumber: 6, volume.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 7, wap.map(IBWireSentinels.formatDecimal))
        writer.writeInt32(fieldNumber: 8, barCount)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalDataBar {
        var bar = IBHistoricalDataBar(date: "", open: 0, high: 0, low: 0, close: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): bar.date = try reader.readString()
            case (2, .fixed64): bar.open = try reader.readDouble()
            case (3, .fixed64): bar.high = try reader.readDouble()
            case (4, .fixed64): bar.low = try reader.readDouble()
            case (5, .fixed64): bar.close = try reader.readDouble()
            case (6, .lengthDelimited): bar.volume = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (7, .lengthDelimited): bar.wap = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (8, .varint): bar.barCount = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return bar
    }
}

/// Historical trading session span from `whatToShow == "SCHEDULE"` (`HistoricalSession`, tags `1..3`).
public struct IBHistoricalSession: Sendable, Equatable, Hashable {
    public var startDateTime: String
    public var endDateTime: String
    public var refDate: String

    public init(startDateTime: String, endDateTime: String, refDate: String) {
        self.startDateTime = startDateTime
        self.endDateTime = endDateTime
        self.refDate = refDate
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, startDateTime)
        writer.writeNonEmptyString(fieldNumber: 2, endDateTime)
        writer.writeNonEmptyString(fieldNumber: 3, refDate)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalSession {
        var start = ""
        var end = ""
        var ref = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): start = try reader.readString()
            case (2, .lengthDelimited): end = try reader.readString()
            case (3, .lengthDelimited): ref = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalSession(startDateTime: start, endDateTime: end, refDate: ref)
    }
}

/// Volume-at-price histogram row (`HistogramDataEntry`, tags `1..2`; `GATEWAY-FACTS.md` §Quotes, depth and history).
public struct IBHistogramEntry: Sendable, Equatable, Hashable {
    public var price: Double
    public var size: Decimal?

    public init(price: Double, size: Decimal?) {
        self.price = price
        self.size = size
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeDouble(fieldNumber: 1, price)
        writer.writeNonEmptyString(fieldNumber: 2, size.map(IBWireSentinels.formatDecimal))
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistogramEntry {
        var price: Double = 0
        var size: Decimal?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .fixed64): price = try reader.readDouble()
            case (2, .lengthDelimited): size = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistogramEntry(price: price, size: size)
    }
}

/// Midpoint historical or live tick (`HistoricalTick`, tags `1..3`).
public struct IBHistoricalTickMidPoint: Sendable, Equatable, Hashable {
    public var time: Int64
    public var price: Double
    public var size: Decimal?

    public init(time: Int64, price: Double, size: Decimal? = nil) {
        self.time = time
        self.price = price
        self.size = size
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt64(fieldNumber: 1, time)
        writer.writeDouble(fieldNumber: 2, price)
        writer.writeNonEmptyString(fieldNumber: 3, size.map(IBWireSentinels.formatDecimal))
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTickMidPoint {
        var time: Int64 = 0
        var price: Double = 0
        var size: Decimal?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): time = try reader.readInt64()
            case (2, .fixed64): price = try reader.readDouble()
            case (3, .lengthDelimited): size = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalTickMidPoint(time: time, price: price, size: size)
    }
}

/// Bid/Ask historical or live tick (`HistoricalTickBidAsk`, tags `1..6`; used for `quoteAtFill` `BID_ASK`).
public struct IBHistoricalTickBidAsk: Sendable, Equatable, Hashable {
    public var time: Int64
    public var attrib: IBTickAttribBidAsk
    public var priceBid: Double
    public var priceAsk: Double
    public var sizeBid: Decimal?
    public var sizeAsk: Decimal?

    public init(
        time: Int64,
        attrib: IBTickAttribBidAsk = IBTickAttribBidAsk(),
        priceBid: Double,
        priceAsk: Double,
        sizeBid: Decimal?,
        sizeAsk: Decimal?
    ) {
        self.time = time
        self.attrib = attrib
        self.priceBid = priceBid
        self.priceAsk = priceAsk
        self.sizeBid = sizeBid
        self.sizeAsk = sizeAsk
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt64(fieldNumber: 1, time)
        writer.writeNestedMessage(fieldNumber: 2) { attrib.encodeProto(into: &$0) }
        writer.writeDouble(fieldNumber: 3, priceBid)
        writer.writeDouble(fieldNumber: 4, priceAsk)
        writer.writeNonEmptyString(fieldNumber: 5, sizeBid.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 6, sizeAsk.map(IBWireSentinels.formatDecimal))
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTickBidAsk {
        var tick = IBHistoricalTickBidAsk(time: 0, priceBid: 0, priceAsk: 0, sizeBid: nil, sizeAsk: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): tick.time = try reader.readInt64()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                tick.attrib = try IBTickAttribBidAsk.decodeProto(from: &sub)
            case (3, .fixed64): tick.priceBid = try reader.readDouble()
            case (4, .fixed64): tick.priceAsk = try reader.readDouble()
            case (5, .lengthDelimited): tick.sizeBid = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (6, .lengthDelimited): tick.sizeAsk = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return tick
    }
}

/// Trade print historical or live tick (`HistoricalTickLast`, tags `1..6`).
public struct IBHistoricalTickLast: Sendable, Equatable, Hashable {
    public var time: Int64
    public var attrib: IBTickAttribLast
    public var price: Double
    public var size: Decimal?
    public var exchange: String
    public var specialConditions: String

    public init(
        time: Int64,
        attrib: IBTickAttribLast = IBTickAttribLast(),
        price: Double,
        size: Decimal?,
        exchange: String = "",
        specialConditions: String = ""
    ) {
        self.time = time
        self.attrib = attrib
        self.price = price
        self.size = size
        self.exchange = exchange
        self.specialConditions = specialConditions
    }

    /// True when IB reports a trading halt (`price == 0`, `(size ?? 0) == 0`, `attrib.pastLimit`; `IB-INTERFACES.md` §2.4).
    public var isHaltedFlag: Bool {
        price == 0 && (size ?? 0) == 0 && attrib.pastLimit
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt64(fieldNumber: 1, time)
        writer.writeNestedMessage(fieldNumber: 2) { attrib.encodeProto(into: &$0) }
        writer.writeDouble(fieldNumber: 3, price)
        writer.writeNonEmptyString(fieldNumber: 4, size.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 5, exchange)
        writer.writeNonEmptyString(fieldNumber: 6, specialConditions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTickLast {
        var tick = IBHistoricalTickLast(time: 0, price: 0, size: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): tick.time = try reader.readInt64()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                tick.attrib = try IBTickAttribLast.decodeProto(from: &sub)
            case (3, .fixed64): tick.price = try reader.readDouble()
            case (4, .lengthDelimited): tick.size = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (5, .lengthDelimited): tick.exchange = try reader.readString()
            case (6, .lengthDelimited): tick.specialConditions = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return tick
    }
}

/// Market scanner filter subscription (`ScannerSubscription`, tags `1..23`; `IB-INTERFACES.md` §2.3, `GATEWAY-FACTS.md`).
public struct IBScannerSubscription: Sendable, Equatable, Hashable {
    public var numberOfRows: Int32?
    public var instrument: String?
    public var locationCode: String?
    public var scanCode: String?
    public var abovePrice: Double?
    public var belowPrice: Double?
    public var aboveVolume: Int64?
    public var marketCapAbove: Double?
    public var marketCapBelow: Double?
    public var moodyRatingAbove: String?
    public var moodyRatingBelow: String?
    public var spRatingAbove: String?
    public var spRatingBelow: String?
    public var maturityDateAbove: String?
    public var maturityDateBelow: String?
    public var couponRateAbove: Double?
    public var couponRateBelow: Double?
    public var excludeConvertible: Bool?
    public var averageOptionVolumeAbove: Int64?
    public var scannerSettingPairs: String?
    public var stockTypeFilter: String?
    public var scannerSubscriptionFilterOptions: [String: String]
    public var scannerSubscriptionOptions: [String: String]

    public init(
        numberOfRows: Int32? = 50,
        instrument: String? = "STK",
        locationCode: String? = "STK.US.MAJOR",
        scanCode: String? = nil,
        abovePrice: Double? = nil,
        belowPrice: Double? = nil,
        aboveVolume: Int64? = nil,
        marketCapAbove: Double? = nil,
        marketCapBelow: Double? = nil,
        moodyRatingAbove: String? = nil,
        moodyRatingBelow: String? = nil,
        spRatingAbove: String? = nil,
        spRatingBelow: String? = nil,
        maturityDateAbove: String? = nil,
        maturityDateBelow: String? = nil,
        couponRateAbove: Double? = nil,
        couponRateBelow: Double? = nil,
        excludeConvertible: Bool? = nil,
        averageOptionVolumeAbove: Int64? = nil,
        scannerSettingPairs: String? = nil,
        stockTypeFilter: String? = nil,
        scannerSubscriptionFilterOptions: [String: String] = [:],
        scannerSubscriptionOptions: [String: String] = [:]
    ) {
        self.numberOfRows = IBWireSentinels.normalizeOptionalInt32(numberOfRows)
        self.instrument = Self.nonEmpty(instrument)
        self.locationCode = Self.nonEmpty(locationCode)
        self.scanCode = Self.nonEmpty(scanCode)
        self.abovePrice = IBWireSentinels.normalizeOptionalDouble(abovePrice)
        self.belowPrice = IBWireSentinels.normalizeOptionalDouble(belowPrice)
        self.aboveVolume = IBWireSentinels.normalizeOptionalInt64(aboveVolume)
        self.marketCapAbove = IBWireSentinels.normalizeOptionalDouble(marketCapAbove)
        self.marketCapBelow = IBWireSentinels.normalizeOptionalDouble(marketCapBelow)
        self.moodyRatingAbove = Self.nonEmpty(moodyRatingAbove)
        self.moodyRatingBelow = Self.nonEmpty(moodyRatingBelow)
        self.spRatingAbove = Self.nonEmpty(spRatingAbove)
        self.spRatingBelow = Self.nonEmpty(spRatingBelow)
        self.maturityDateAbove = Self.nonEmpty(maturityDateAbove)
        self.maturityDateBelow = Self.nonEmpty(maturityDateBelow)
        self.couponRateAbove = IBWireSentinels.normalizeOptionalDouble(couponRateAbove)
        self.couponRateBelow = IBWireSentinels.normalizeOptionalDouble(couponRateBelow)
        self.excludeConvertible = excludeConvertible
        self.averageOptionVolumeAbove = IBWireSentinels.normalizeOptionalInt64(averageOptionVolumeAbove)
        self.scannerSettingPairs = Self.nonEmpty(scannerSettingPairs)
        self.stockTypeFilter = Self.nonEmpty(stockTypeFilter)
        self.scannerSubscriptionFilterOptions = scannerSubscriptionFilterOptions
        self.scannerSubscriptionOptions = scannerSubscriptionOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, numberOfRows)
        writer.writeNonEmptyString(fieldNumber: 2, instrument)
        writer.writeNonEmptyString(fieldNumber: 3, locationCode)
        writer.writeNonEmptyString(fieldNumber: 4, scanCode)
        writer.writeDouble(fieldNumber: 5, abovePrice)
        writer.writeDouble(fieldNumber: 6, belowPrice)
        writer.writeInt64(fieldNumber: 7, aboveVolume)
        writer.writeDouble(fieldNumber: 8, marketCapAbove)
        writer.writeDouble(fieldNumber: 9, marketCapBelow)
        writer.writeNonEmptyString(fieldNumber: 10, moodyRatingAbove)
        writer.writeNonEmptyString(fieldNumber: 11, moodyRatingBelow)
        writer.writeNonEmptyString(fieldNumber: 12, spRatingAbove)
        writer.writeNonEmptyString(fieldNumber: 13, spRatingBelow)
        writer.writeNonEmptyString(fieldNumber: 14, maturityDateAbove)
        writer.writeNonEmptyString(fieldNumber: 15, maturityDateBelow)
        writer.writeDouble(fieldNumber: 16, couponRateAbove)
        writer.writeDouble(fieldNumber: 17, couponRateBelow)
        writer.writeBool(fieldNumber: 18, excludeConvertible)
        writer.writeInt64(fieldNumber: 19, averageOptionVolumeAbove)
        writer.writeNonEmptyString(fieldNumber: 20, scannerSettingPairs)
        writer.writeNonEmptyString(fieldNumber: 21, stockTypeFilter)
        writer.writeStringMap(fieldNumber: 22, scannerSubscriptionFilterOptions)
        writer.writeStringMap(fieldNumber: 23, scannerSubscriptionOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBScannerSubscription {
        var sub = IBScannerSubscription(numberOfRows: nil, instrument: nil, locationCode: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): sub.numberOfRows = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (2, .lengthDelimited): sub.instrument = nonEmpty(try reader.readString())
            case (3, .lengthDelimited): sub.locationCode = nonEmpty(try reader.readString())
            case (4, .lengthDelimited): sub.scanCode = nonEmpty(try reader.readString())
            case (5, .fixed64): sub.abovePrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (6, .fixed64): sub.belowPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (7, .varint): sub.aboveVolume = IBWireSentinels.normalizeOptionalInt64(try reader.readInt64())
            case (8, .fixed64): sub.marketCapAbove = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (9, .fixed64): sub.marketCapBelow = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (10, .lengthDelimited): sub.moodyRatingAbove = nonEmpty(try reader.readString())
            case (11, .lengthDelimited): sub.moodyRatingBelow = nonEmpty(try reader.readString())
            case (12, .lengthDelimited): sub.spRatingAbove = nonEmpty(try reader.readString())
            case (13, .lengthDelimited): sub.spRatingBelow = nonEmpty(try reader.readString())
            case (14, .lengthDelimited): sub.maturityDateAbove = nonEmpty(try reader.readString())
            case (15, .lengthDelimited): sub.maturityDateBelow = nonEmpty(try reader.readString())
            case (16, .fixed64): sub.couponRateAbove = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (17, .fixed64): sub.couponRateBelow = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (18, .varint):
                sub.excludeConvertible = try reader.readBool()
            case (19, .varint): sub.averageOptionVolumeAbove = IBWireSentinels.normalizeOptionalInt64(try reader.readInt64())
            case (20, .lengthDelimited): sub.scannerSettingPairs = nonEmpty(try reader.readString())
            case (21, .lengthDelimited): sub.stockTypeFilter = nonEmpty(try reader.readString())
            case (22, .lengthDelimited): try reader.readStringMapEntry(into: &sub.scannerSubscriptionFilterOptions)
            case (23, .lengthDelimited): try reader.readStringMapEntry(into: &sub.scannerSubscriptionOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return sub
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// One ranked scanner result row (`ScannerDataElement`, tags `1..7`).
public struct IBScannerDataElement: Sendable, Equatable, Hashable {
    public var rank: Int32
    public var contract: IBWireContract
    public var marketName: String?
    public var distance: String?
    public var benchmark: String?
    public var projection: String?
    public var comboKey: String?

    public init(
        rank: Int32,
        contract: IBWireContract,
        marketName: String? = nil,
        distance: String? = nil,
        benchmark: String? = nil,
        projection: String? = nil,
        comboKey: String? = nil
    ) {
        self.rank = rank
        self.contract = contract
        self.marketName = (marketName?.isEmpty == true) ? nil : marketName
        self.distance = (distance?.isEmpty == true) ? nil : distance
        self.benchmark = (benchmark?.isEmpty == true) ? nil : benchmark
        self.projection = (projection?.isEmpty == true) ? nil : projection
        self.comboKey = (comboKey?.isEmpty == true) ? nil : comboKey
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, rank)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 3, marketName)
        writer.writeNonEmptyString(fieldNumber: 4, distance)
        writer.writeNonEmptyString(fieldNumber: 5, benchmark)
        writer.writeNonEmptyString(fieldNumber: 6, projection)
        writer.writeNonEmptyString(fieldNumber: 7, comboKey)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBScannerDataElement {
        var elem = IBScannerDataElement(
            rank: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): elem.rank = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                elem.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                let s = try reader.readString()
                elem.marketName = s.isEmpty ? nil : s
            case (4, .lengthDelimited):
                let s = try reader.readString()
                elem.distance = s.isEmpty ? nil : s
            case (5, .lengthDelimited):
                let s = try reader.readString()
                elem.benchmark = s.isEmpty ? nil : s
            case (6, .lengthDelimited):
                let s = try reader.readString()
                elem.projection = s.isEmpty ? nil : s
            case (7, .lengthDelimited):
                let s = try reader.readString()
                elem.comboKey = s.isEmpty ? nil : s
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return elem
    }
}

/// News provider descriptor (`NewsProvider`, tags `1..2`).
public struct IBNewsProvider: Sendable, Equatable, Hashable {
    public var providerCode: String
    public var providerName: String

    public init(providerCode: String, providerName: String) {
        self.providerCode = providerCode
        self.providerName = providerName
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, providerCode)
        writer.writeNonEmptyString(fieldNumber: 2, providerName)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNewsProvider {
        var code = ""
        var name = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): code = try reader.readString()
            case (2, .lengthDelimited): name = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBNewsProvider(providerCode: code, providerName: name)
    }
}

/// Headline metadata prefix cleaner (`"{A:800015:L:en}!Headline"` -> `"Headline"`, `GATEWAY-FACTS.md` §Search, news, scanners).
public enum IBNewsHeadlineCleaner {
    public static func clean(_ rawHeadline: String) -> String {
        guard rawHeadline.hasPrefix("{"),
              let closeBrace = rawHeadline.firstIndex(of: "}")
        else {
            return rawHeadline
        }
        var nextIndex = rawHeadline.index(after: closeBrace)
        if nextIndex < rawHeadline.endIndex, rawHeadline[nextIndex] == "!" {
            nextIndex = rawHeadline.index(after: nextIndex)
        }
        return String(rawHeadline[nextIndex...]).trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Outgoing Historical, Scanner & News Requests

/// `REQ_HISTORICAL_DATA` (`OUT 20`, Protobuf from `sv 208`).
public struct IBHistoricalDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var endDateTime: String
    public var barSizeSetting: String
    public var duration: String
    public var useRTH: Bool
    public var whatToShow: String
    public var formatDate: Int32
    public var keepUpToDate: Bool
    public var chartOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        endDateTime: String = "",
        barSizeSetting: String,
        duration: String,
        useRTH: Bool = false,
        whatToShow: String = "TRADES",
        formatDate: Int32 = 1,
        keepUpToDate: Bool = false,
        chartOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.endDateTime = endDateTime
        self.barSizeSetting = barSizeSetting
        self.duration = duration
        self.useRTH = useRTH
        self.whatToShow = whatToShow
        self.formatDate = formatDate
        self.keepUpToDate = keepUpToDate
        self.chartOptions = chartOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 3, endDateTime)
        writer.writeNonEmptyString(fieldNumber: 4, barSizeSetting)
        writer.writeNonEmptyString(fieldNumber: 5, duration)
        writer.writeTrueBool(fieldNumber: 6, useRTH)
        writer.writeNonEmptyString(fieldNumber: 7, whatToShow)
        writer.writeInt32(fieldNumber: 8, formatDate)
        writer.writeTrueBool(fieldNumber: 9, keepUpToDate)
        writer.writeStringMap(fieldNumber: 10, chartOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalDataRequest {
        var req = IBHistoricalDataRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            barSizeSetting: "",
            duration: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited): req.endDateTime = try reader.readString()
            case (4, .lengthDelimited): req.barSizeSetting = try reader.readString()
            case (5, .lengthDelimited): req.duration = try reader.readString()
            case (6, .varint): req.useRTH = try reader.readBool()
            case (7, .lengthDelimited): req.whatToShow = try reader.readString()
            case (8, .varint): req.formatDate = try reader.readInt32()
            case (9, .varint): req.keepUpToDate = try reader.readBool()
            case (10, .lengthDelimited): try reader.readStringMapEntry(into: &req.chartOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    /// Encodes `REQ_HISTORICAL_DATA` in classic field order (`sv >= 176`, no leading `version` since `sv >= 124`).
    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeBool(contract.includeExpired ?? false)
        try writer.writeString(endDateTime)
        try writer.writeString(barSizeSetting)
        try writer.writeString(duration)
        writer.writeBool(useRTH)
        try writer.writeString(whatToShow)
        writer.writeInt32(formatDate)
        if contract.secType == "BAG" {
            writer.writeInt(contract.comboLegs.count)
            for leg in contract.comboLegs {
                writer.writeInt32(leg.conId)
                writer.writeInt32(leg.ratio)
                try writer.writeString(leg.action)
                try writer.writeString(leg.exchange)
            }
        }
        writer.writeBool(keepUpToDate)
        try writer.writeTagValues(chartOptions.keys.sorted().map { ($0, chartOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalDataRequest {
        let reqId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let includeExpired = try reader.readBool()
        contract.includeExpired = includeExpired ? true : nil
        let endDateTime = try reader.readString()
        let barSize = try reader.readString()
        let duration = try reader.readString()
        let useRTH = try reader.readBool()
        let whatToShow = try reader.readString()
        let formatDate = try reader.readInt32()
        if contract.secType == "BAG" {
            let count = try reader.readInt()
            if count > 0 {
                for _ in 0..<count {
                    contract.comboLegs.append(
                        IBWireComboLeg(
                            conId: try reader.readInt32(),
                            ratio: try reader.readInt32(),
                            action: try reader.readString(),
                            exchange: try reader.readString()
                        )
                    )
                }
            }
        }
        let keepUpToDate = try reader.readBool()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBHistoricalDataRequest(
            reqId: reqId,
            contract: contract,
            endDateTime: endDateTime,
            barSizeSetting: barSize,
            duration: duration,
            useRTH: useRTH,
            whatToShow: whatToShow,
            formatDate: formatDate,
            keepUpToDate: keepUpToDate,
            chartOptions: options
        )
    }
}

/// `CANCEL_HISTORICAL_DATA` (`OUT 25`, Protobuf from `sv 208`).
public struct IBCancelHistoricalDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelHistoricalDataRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelHistoricalDataRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelHistoricalDataRequest {
        _ = try reader.readInt()
        return IBCancelHistoricalDataRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_REAL_TIME_BARS` (`OUT 50`, Protobuf from `sv 208`).
public struct IBRealTimeBarsRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var barSize: Int32
    public var whatToShow: String
    public var useRTH: Bool
    public var realTimeBarsOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        barSize: Int32 = 5,
        whatToShow: String = "TRADES",
        useRTH: Bool = false,
        realTimeBarsOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.barSize = barSize
        self.whatToShow = whatToShow
        self.useRTH = useRTH
        self.realTimeBarsOptions = realTimeBarsOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeInt32(fieldNumber: 3, barSize)
        writer.writeNonEmptyString(fieldNumber: 4, whatToShow)
        writer.writeTrueBool(fieldNumber: 5, useRTH)
        writer.writeStringMap(fieldNumber: 6, realTimeBarsOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBRealTimeBarsRequest {
        var req = IBRealTimeBarsRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            barSize: 5,
            whatToShow: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .varint): req.barSize = try reader.readInt32()
            case (4, .lengthDelimited): req.whatToShow = try reader.readString()
            case (5, .varint): req.useRTH = try reader.readBool()
            case (6, .lengthDelimited): try reader.readStringMapEntry(into: &req.realTimeBarsOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(3) // VERSION = 3
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeInt32(barSize)
        try writer.writeString(whatToShow)
        writer.writeBool(useRTH)
        try writer.writeTagValues(realTimeBarsOptions.keys.sorted().map { ($0, realTimeBarsOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBRealTimeBarsRequest {
        _ = try reader.readInt() // VERSION = 3
        let reqId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let barSize = try reader.readInt32()
        let whatToShow = try reader.readString()
        let useRTH = try reader.readBool()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBRealTimeBarsRequest(
            reqId: reqId,
            contract: contract,
            barSize: barSize,
            whatToShow: whatToShow,
            useRTH: useRTH,
            realTimeBarsOptions: options
        )
    }
}

/// `CANCEL_REAL_TIME_BARS` (`OUT 51`, Protobuf from `sv 208`).
public struct IBCancelRealTimeBarsRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelRealTimeBarsRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelRealTimeBarsRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelRealTimeBarsRequest {
        _ = try reader.readInt()
        return IBCancelRealTimeBarsRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_HEAD_TIMESTAMP` (`OUT 87`, Protobuf from `sv 208`).
public struct IBHeadTimestampRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var useRTH: Bool
    public var whatToShow: String
    public var formatDate: Int32

    public init(
        reqId: Int32,
        contract: IBWireContract,
        useRTH: Bool = false,
        whatToShow: String = "TRADES",
        formatDate: Int32 = 1
    ) {
        self.reqId = reqId
        self.contract = contract
        self.useRTH = useRTH
        self.whatToShow = whatToShow
        self.formatDate = formatDate
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeTrueBool(fieldNumber: 3, useRTH)
        writer.writeNonEmptyString(fieldNumber: 4, whatToShow)
        writer.writeInt32(fieldNumber: 5, formatDate)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHeadTimestampRequest {
        var req = IBHeadTimestampRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            whatToShow: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .varint): req.useRTH = try reader.readBool()
            case (4, .lengthDelimited): req.whatToShow = try reader.readString()
            case (5, .varint): req.formatDate = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeBool(contract.includeExpired ?? false)
        writer.writeBool(useRTH)
        try writer.writeString(whatToShow)
        writer.writeInt32(formatDate)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHeadTimestampRequest {
        let reqId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let incExp = try reader.readBool()
        contract.includeExpired = incExp ? true : nil
        let useRTH = try reader.readBool()
        let whatToShow = try reader.readString()
        let formatDate = try reader.readInt32()
        return IBHeadTimestampRequest(
            reqId: reqId,
            contract: contract,
            useRTH: useRTH,
            whatToShow: whatToShow,
            formatDate: formatDate
        )
    }
}

/// `CANCEL_HEAD_TIMESTAMP` (`OUT 90`, Protobuf from `sv 208`).
public struct IBCancelHeadTimestampRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelHeadTimestampRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelHeadTimestampRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelHeadTimestampRequest {
        IBCancelHeadTimestampRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_HISTOGRAM_DATA` (`OUT 88`, Protobuf from `sv 208`).
public struct IBHistogramDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var useRTH: Bool
    public var timePeriod: String

    public init(
        reqId: Int32,
        contract: IBWireContract,
        useRTH: Bool = true,
        timePeriod: String = "5 days"
    ) {
        self.reqId = reqId
        self.contract = contract
        self.useRTH = useRTH
        self.timePeriod = timePeriod
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeTrueBool(fieldNumber: 3, useRTH)
        writer.writeNonEmptyString(fieldNumber: 4, timePeriod)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistogramDataRequest {
        var req = IBHistogramDataRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            useRTH: false,
            timePeriod: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .varint): req.useRTH = try reader.readBool()
            case (4, .lengthDelimited): req.timePeriod = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeBool(contract.includeExpired ?? false)
        writer.writeBool(useRTH)
        try writer.writeString(timePeriod)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistogramDataRequest {
        let reqId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let incExp = try reader.readBool()
        contract.includeExpired = incExp ? true : nil
        let useRTH = try reader.readBool()
        let period = try reader.readString()
        return IBHistogramDataRequest(reqId: reqId, contract: contract, useRTH: useRTH, timePeriod: period)
    }
}

/// `CANCEL_HISTOGRAM_DATA` (`OUT 89`, Protobuf from `sv 208`).
public struct IBCancelHistogramDataRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelHistogramDataRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelHistogramDataRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelHistogramDataRequest {
        IBCancelHistogramDataRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_HISTORICAL_TICKS` (`OUT 96`, Protobuf from `sv 208`).
public struct IBHistoricalTicksRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var startDateTime: String
    public var endDateTime: String
    public var numberOfTicks: Int32
    public var whatToShow: String
    public var useRTH: Bool
    public var ignoreSize: Bool
    public var miscOptions: [String: String]

    public init(
        reqId: Int32,
        contract: IBWireContract,
        startDateTime: String = "",
        endDateTime: String = "",
        numberOfTicks: Int32 = 100,
        whatToShow: String = "BID_ASK",
        useRTH: Bool = false,
        ignoreSize: Bool = false,
        miscOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.contract = contract
        self.startDateTime = startDateTime
        self.endDateTime = endDateTime
        self.numberOfTicks = numberOfTicks
        self.whatToShow = whatToShow
        self.useRTH = useRTH
        self.ignoreSize = ignoreSize
        self.miscOptions = miscOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNonEmptyString(fieldNumber: 3, startDateTime)
        writer.writeNonEmptyString(fieldNumber: 4, endDateTime)
        writer.writeInt32(fieldNumber: 5, numberOfTicks)
        writer.writeNonEmptyString(fieldNumber: 6, whatToShow)
        writer.writeTrueBool(fieldNumber: 7, useRTH)
        writer.writeTrueBool(fieldNumber: 8, ignoreSize)
        writer.writeStringMap(fieldNumber: 9, miscOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTicksRequest {
        var req = IBHistoricalTicksRequest(
            reqId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            numberOfTicks: 0,
            whatToShow: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited): req.startDateTime = try reader.readString()
            case (4, .lengthDelimited): req.endDateTime = try reader.readString()
            case (5, .varint): req.numberOfTicks = try reader.readInt32()
            case (6, .lengthDelimited): req.whatToShow = try reader.readString()
            case (7, .varint): req.useRTH = try reader.readBool()
            case (8, .varint): req.ignoreSize = try reader.readBool()
            case (9, .lengthDelimited): try reader.readStringMapEntry(into: &req.miscOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        writer.writeBool(contract.includeExpired ?? false)
        try writer.writeString(startDateTime)
        try writer.writeString(endDateTime)
        writer.writeInt32(numberOfTicks)
        try writer.writeString(whatToShow)
        writer.writeBool(useRTH)
        writer.writeBool(ignoreSize)
        try writer.writeTagValues(miscOptions.keys.sorted().map { ($0, miscOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalTicksRequest {
        let reqId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        let incExp = try reader.readBool()
        contract.includeExpired = incExp ? true : nil
        let start = try reader.readString()
        let end = try reader.readString()
        let count = try reader.readInt32()
        let what = try reader.readString()
        let useRTH = try reader.readBool()
        let ignoreSize = try reader.readBool()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBHistoricalTicksRequest(
            reqId: reqId,
            contract: contract,
            startDateTime: start,
            endDateTime: end,
            numberOfTicks: count,
            whatToShow: what,
            useRTH: useRTH,
            ignoreSize: ignoreSize,
            miscOptions: options
        )
    }
}

/// `CANCEL_HISTORICAL_TICKS` (`OUT 107`, Protobuf-only, requires `sv >= 215`).
public struct IBCancelHistoricalTicksRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelHistoricalTicksRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelHistoricalTicksRequest(reqId: reqId)
    }
}

/// `REQ_SCANNER_SUBSCRIPTION` (`OUT 22`, Protobuf from `sv 210`).
public struct IBScannerSubscriptionRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var subscription: IBScannerSubscription

    public init(reqId: Int32, subscription: IBScannerSubscription) {
        self.reqId = reqId
        self.subscription = subscription
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { subscription.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBScannerSubscriptionRequest {
        var reqId: Int32 = 0
        var sub = IBScannerSubscription(numberOfRows: nil, instrument: nil, locationCode: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var child = try reader.readSubmessage()
                sub = try IBScannerSubscription.decodeProto(from: &child)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBScannerSubscriptionRequest(reqId: reqId, subscription: sub)
    }

    /// Encodes `REQ_SCANNER_SUBSCRIPTION` in classic field order (`sv >= 176`, no leading `version` since `sv >= 143`).
    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeOptionalInt32(subscription.numberOfRows)
        try writer.writeString(subscription.instrument ?? "")
        try writer.writeString(subscription.locationCode ?? "")
        try writer.writeString(subscription.scanCode ?? "")
        writer.writeOptionalDouble(subscription.abovePrice)
        writer.writeOptionalDouble(subscription.belowPrice)
        writer.writeOptionalInt64(subscription.aboveVolume)
        writer.writeOptionalDouble(subscription.marketCapAbove)
        writer.writeOptionalDouble(subscription.marketCapBelow)
        try writer.writeString(subscription.moodyRatingAbove ?? "")
        try writer.writeString(subscription.moodyRatingBelow ?? "")
        try writer.writeString(subscription.spRatingAbove ?? "")
        try writer.writeString(subscription.spRatingBelow ?? "")
        try writer.writeString(subscription.maturityDateAbove ?? "")
        try writer.writeString(subscription.maturityDateBelow ?? "")
        writer.writeOptionalDouble(subscription.couponRateAbove)
        writer.writeOptionalDouble(subscription.couponRateBelow)
        writer.writeBool(subscription.excludeConvertible ?? false)
        writer.writeOptionalInt64(subscription.averageOptionVolumeAbove)
        try writer.writeString(subscription.scannerSettingPairs ?? "")
        try writer.writeString(subscription.stockTypeFilter ?? "")
        try writer.writeTagValues(
            subscription.scannerSubscriptionFilterOptions.keys.sorted().map { ($0, subscription.scannerSubscriptionFilterOptions[$0] ?? "") }
        )
        try writer.writeTagValues(
            subscription.scannerSubscriptionOptions.keys.sorted().map { ($0, subscription.scannerSubscriptionOptions[$0] ?? "") }
        )
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBScannerSubscriptionRequest {
        let reqId = try reader.readInt32()
        var sub = IBScannerSubscription(
            numberOfRows: try reader.readOptionalInt32(),
            instrument: try reader.readOptionalString(),
            locationCode: try reader.readOptionalString(),
            scanCode: try reader.readOptionalString(),
            abovePrice: try reader.readOptionalDouble(),
            belowPrice: try reader.readOptionalDouble(),
            aboveVolume: try reader.readOptionalInt64(),
            marketCapAbove: try reader.readOptionalDouble(),
            marketCapBelow: try reader.readOptionalDouble(),
            moodyRatingAbove: try reader.readOptionalString(),
            moodyRatingBelow: try reader.readOptionalString(),
            spRatingAbove: try reader.readOptionalString(),
            spRatingBelow: try reader.readOptionalString(),
            maturityDateAbove: try reader.readOptionalString(),
            maturityDateBelow: try reader.readOptionalString(),
            couponRateAbove: try reader.readOptionalDouble(),
            couponRateBelow: try reader.readOptionalDouble(),
            excludeConvertible: (try reader.readBool()) ? true : nil,
            averageOptionVolumeAbove: try reader.readOptionalInt64(),
            scannerSettingPairs: try reader.readOptionalString(),
            stockTypeFilter: try reader.readOptionalString()
        )
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                sub.scannerSubscriptionFilterOptions[pair.key] = pair.value
            }
        }
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                sub.scannerSubscriptionOptions[pair.key] = pair.value
            }
        }
        return IBScannerSubscriptionRequest(reqId: reqId, subscription: sub)
    }
}

/// `CANCEL_SCANNER_SUBSCRIPTION` (`OUT 23`, Protobuf from `sv 210`).
public struct IBCancelScannerSubscriptionRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelScannerSubscriptionRequest {
        var reqId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelScannerSubscriptionRequest(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCancelScannerSubscriptionRequest {
        _ = try reader.readInt()
        return IBCancelScannerSubscriptionRequest(reqId: try reader.readInt32())
    }
}

/// `REQ_NEWS_ARTICLE` (`OUT 84`, Protobuf from `sv 209`).
public struct IBNewsArticleRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var providerCode: String
    public var articleId: String
    public var newsArticleOptions: [String: String]

    public init(
        reqId: Int32,
        providerCode: String,
        articleId: String,
        newsArticleOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.providerCode = providerCode
        self.articleId = articleId
        self.newsArticleOptions = newsArticleOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, providerCode)
        writer.writeNonEmptyString(fieldNumber: 3, articleId)
        writer.writeStringMap(fieldNumber: 4, newsArticleOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNewsArticleRequest {
        var req = IBNewsArticleRequest(reqId: 0, providerCode: "", articleId: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .lengthDelimited): req.providerCode = try reader.readString()
            case (3, .lengthDelimited): req.articleId = try reader.readString()
            case (4, .lengthDelimited): try reader.readStringMapEntry(into: &req.newsArticleOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(providerCode)
        try writer.writeString(articleId)
        try writer.writeTagValues(newsArticleOptions.keys.sorted().map { ($0, newsArticleOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBNewsArticleRequest {
        let reqId = try reader.readInt32()
        let code = try reader.readString()
        let articleId = try reader.readString()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBNewsArticleRequest(reqId: reqId, providerCode: code, articleId: articleId, newsArticleOptions: options)
    }
}

/// `REQ_HISTORICAL_NEWS` (`OUT 86`, Protobuf from `sv 209`).
public struct IBHistoricalNewsRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var conId: Int32
    public var providerCodes: String
    public var startDateTime: String
    public var endDateTime: String
    public var totalResults: Int32
    public var historicalNewsOptions: [String: String]

    public init(
        reqId: Int32,
        conId: Int32,
        providerCodes: String,
        startDateTime: String = "",
        endDateTime: String = "",
        totalResults: Int32 = 50,
        historicalNewsOptions: [String: String] = [:]
    ) {
        self.reqId = reqId
        self.conId = conId
        self.providerCodes = providerCodes
        self.startDateTime = startDateTime
        self.endDateTime = endDateTime
        self.totalResults = totalResults
        self.historicalNewsOptions = historicalNewsOptions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, conId)
        writer.writeNonEmptyString(fieldNumber: 3, providerCodes)
        writer.writeNonEmptyString(fieldNumber: 4, startDateTime)
        writer.writeNonEmptyString(fieldNumber: 5, endDateTime)
        writer.writeInt32(fieldNumber: 6, totalResults)
        writer.writeStringMap(fieldNumber: 7, historicalNewsOptions)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalNewsRequest {
        var req = IBHistoricalNewsRequest(reqId: 0, conId: 0, providerCodes: "", totalResults: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.reqId = try reader.readInt32()
            case (2, .varint): req.conId = try reader.readInt32()
            case (3, .lengthDelimited): req.providerCodes = try reader.readString()
            case (4, .lengthDelimited): req.startDateTime = try reader.readString()
            case (5, .lengthDelimited): req.endDateTime = try reader.readString()
            case (6, .varint): req.totalResults = try reader.readInt32()
            case (7, .lengthDelimited): try reader.readStringMapEntry(into: &req.historicalNewsOptions)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt32(conId)
        try writer.writeString(providerCodes)
        try writer.writeString(startDateTime)
        try writer.writeString(endDateTime)
        writer.writeInt32(totalResults)
        try writer.writeTagValues(historicalNewsOptions.keys.sorted().map { ($0, historicalNewsOptions[$0] ?? "") })
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalNewsRequest {
        let reqId = try reader.readInt32()
        let conId = try reader.readInt32()
        let codes = try reader.readString()
        let start = try reader.readString()
        let end = try reader.readString()
        let total = try reader.readInt32()
        var options: [String: String] = [:]
        if reader.hasMore {
            for pair in try reader.readTagValues() {
                options[pair.key] = pair.value
            }
        }
        return IBHistoricalNewsRequest(
            reqId: reqId,
            conId: conId,
            providerCodes: codes,
            startDateTime: start,
            endDateTime: end,
            totalResults: total,
            historicalNewsOptions: options
        )
    }
}

/// `REQ_NEWS_BULLETINS` (`OUT 12`, Protobuf from `sv 209`).
public struct IBNewsBulletinsRequest: Sendable, Equatable, Hashable {
    public var allMessages: Bool

    public init(allMessages: Bool = true) {
        self.allMessages = allMessages
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeTrueBool(fieldNumber: 1, allMessages)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNewsBulletinsRequest {
        var allMessages = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): allMessages = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBNewsBulletinsRequest(allMessages: allMessages)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeBool(allMessages)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBNewsBulletinsRequest {
        _ = try reader.readInt()
        return IBNewsBulletinsRequest(allMessages: try reader.readBool())
    }
}

// MARK: - Incoming Historical, Scanner & News Events

/// `HISTORICAL_DATA` (`IN 17`).
public struct IBHistoricalDataEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var bars: [IBHistoricalDataBar]
    /// Present inline only in classic frames below `sv 196` (at `sv >= 196` and in Protobuf, `HISTORICAL_DATA_END` `108` carries them).
    public var legacyStartDateStr: String?
    public var legacyEndDateStr: String?

    public init(
        reqId: Int32,
        bars: [IBHistoricalDataBar],
        legacyStartDateStr: String? = nil,
        legacyEndDateStr: String? = nil
    ) {
        self.reqId = reqId
        self.bars = bars
        self.legacyStartDateStr = legacyStartDateStr
        self.legacyEndDateStr = legacyEndDateStr
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for bar in bars {
            writer.writeNestedMessage(fieldNumber: 2) { bar.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalDataEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var bars: [IBHistoricalDataBar] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                bars.append(try IBHistoricalDataBar.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalDataEvent(reqId: reqId, bars: bars)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt32(reqId)
        if serverVersion < .historicalDataEnd {
            try writer.writeString(legacyStartDateStr ?? "")
            try writer.writeString(legacyEndDateStr ?? "")
        }
        writer.writeInt(bars.count)
        for bar in bars {
            try writer.writeString(bar.date)
            try writer.writeDouble(bar.open)
            try writer.writeDouble(bar.high)
            try writer.writeDouble(bar.low)
            try writer.writeDouble(bar.close)
            writer.writeDecimal(bar.volume)
            writer.writeDecimal(bar.wap)
            writer.writeInt32(bar.barCount ?? 0)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBHistoricalDataEvent {
        let reqId = try reader.readInt32()
        var startStr: String?
        var endStr: String?
        if serverVersion < .historicalDataEnd {
            startStr = try reader.readString()
            endStr = try reader.readString()
        }
        let count = try reader.readInt()
        var bars: [IBHistoricalDataBar] = []
        if count > 0 {
            for _ in 0..<count {
                bars.append(
                    IBHistoricalDataBar(
                        date: try reader.readString(),
                        open: try reader.readDouble(),
                        high: try reader.readDouble(),
                        low: try reader.readDouble(),
                        close: try reader.readDouble(),
                        volume: try reader.readOptionalDecimal(),
                        wap: try reader.readOptionalDecimal(),
                        barCount: try reader.readOptionalInt32()
                    )
                )
            }
        }
        return IBHistoricalDataEvent(
            reqId: reqId,
            bars: bars,
            legacyStartDateStr: startStr,
            legacyEndDateStr: endStr
        )
    }
}

/// `HISTORICAL_DATA_UPDATE` (`IN 90`).
public struct IBHistoricalDataUpdateEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var bar: IBHistoricalDataBar

    public init(reqId: Int32, bar: IBHistoricalDataBar) {
        self.reqId = reqId
        self.bar = bar
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { bar.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalDataUpdateEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var bar = IBHistoricalDataBar(date: "", open: 0, high: 0, low: 0, close: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                bar = try IBHistoricalDataBar.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalDataUpdateEvent(reqId: reqId, bar: bar)
    }

    /// Note IB's classic `HISTORICAL_DATA_UPDATE` field order: `reqId, barCount, date, open, close, high, low, wap, volume`.
    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeOptionalInt32(bar.barCount)
        try writer.writeString(bar.date)
        try writer.writeDouble(bar.open)
        try writer.writeDouble(bar.close)
        try writer.writeDouble(bar.high)
        try writer.writeDouble(bar.low)
        writer.writeDecimal(bar.wap)
        writer.writeDecimal(bar.volume)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalDataUpdateEvent {
        let reqId = try reader.readInt32()
        let barCount = try reader.readOptionalInt32()
        let date = try reader.readString()
        let open = try reader.readDouble()
        let close = try reader.readDouble()
        let high = try reader.readDouble()
        let low = try reader.readDouble()
        let wap = try reader.readOptionalDecimal()
        let volume = try reader.readOptionalDecimal()
        return IBHistoricalDataUpdateEvent(
            reqId: reqId,
            bar: IBHistoricalDataBar(
                date: date,
                open: open,
                high: high,
                low: low,
                close: close,
                volume: volume,
                wap: wap,
                barCount: barCount
            )
        )
    }
}

/// `HISTORICAL_DATA_END` (`IN 108`, `sv >= 196`).
public struct IBHistoricalDataEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var startDateStr: String
    public var endDateStr: String

    public init(reqId: Int32, startDateStr: String, endDateStr: String) {
        self.reqId = reqId
        self.startDateStr = startDateStr
        self.endDateStr = endDateStr
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeString(fieldNumber: 2, startDateStr)
        writer.writeString(fieldNumber: 3, endDateStr)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalDataEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var start = ""
        var end = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): start = try reader.readString()
            case (3, .lengthDelimited): end = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalDataEndEvent(reqId: reqId, startDateStr: start, endDateStr: end)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(startDateStr)
        try writer.writeString(endDateStr)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalDataEndEvent {
        IBHistoricalDataEndEvent(
            reqId: try reader.readInt32(),
            startDateStr: try reader.readString(),
            endDateStr: try reader.readString()
        )
    }
}

/// `HISTORICAL_SCHEDULE` (`IN 106`).
public struct IBHistoricalScheduleEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var startDateTime: String
    public var endDateTime: String
    public var timeZone: String
    public var sessions: [IBHistoricalSession]

    public init(
        reqId: Int32,
        startDateTime: String,
        endDateTime: String,
        timeZone: String,
        sessions: [IBHistoricalSession]
    ) {
        self.reqId = reqId
        self.startDateTime = startDateTime
        self.endDateTime = endDateTime
        self.timeZone = timeZone
        self.sessions = sessions
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, startDateTime)
        writer.writeNonEmptyString(fieldNumber: 3, endDateTime)
        writer.writeNonEmptyString(fieldNumber: 4, timeZone)
        for session in sessions {
            writer.writeNestedMessage(fieldNumber: 5) { session.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalScheduleEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var start = ""
        var end = ""
        var tz = ""
        var sessions: [IBHistoricalSession] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): start = try reader.readString()
            case (3, .lengthDelimited): end = try reader.readString()
            case (4, .lengthDelimited): tz = try reader.readString()
            case (5, .lengthDelimited):
                var sub = try reader.readSubmessage()
                sessions.append(try IBHistoricalSession.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalScheduleEvent(
            reqId: reqId,
            startDateTime: start,
            endDateTime: end,
            timeZone: tz,
            sessions: sessions
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(startDateTime)
        try writer.writeString(endDateTime)
        try writer.writeString(timeZone)
        writer.writeInt(sessions.count)
        for session in sessions {
            try writer.writeString(session.startDateTime)
            try writer.writeString(session.endDateTime)
            try writer.writeString(session.refDate)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalScheduleEvent {
        let reqId = try reader.readInt32()
        let start = try reader.readString()
        let end = try reader.readString()
        let tz = try reader.readString()
        let count = try reader.readInt()
        var sessions: [IBHistoricalSession] = []
        if count > 0 {
            for _ in 0..<count {
                sessions.append(
                    IBHistoricalSession(
                        startDateTime: try reader.readString(),
                        endDateTime: try reader.readString(),
                        refDate: try reader.readString()
                    )
                )
            }
        }
        return IBHistoricalScheduleEvent(
            reqId: reqId,
            startDateTime: start,
            endDateTime: end,
            timeZone: tz,
            sessions: sessions
        )
    }
}

/// `REAL_TIME_BARS` (`IN 50`, tags `1..9`).
public struct IBRealTimeBarEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var time: Int64
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Decimal?
    public var wap: Decimal?
    public var count: Int32

    public init(
        reqId: Int32,
        time: Int64,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Decimal?,
        wap: Decimal?,
        count: Int32
    ) {
        self.reqId = reqId
        self.time = time
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.wap = wap
        self.count = count
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt64(fieldNumber: 2, time)
        writer.writeDouble(fieldNumber: 3, open)
        writer.writeDouble(fieldNumber: 4, high)
        writer.writeDouble(fieldNumber: 5, low)
        writer.writeDouble(fieldNumber: 6, close)
        writer.writeNonEmptyString(fieldNumber: 7, volume.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 8, wap.map(IBWireSentinels.formatDecimal))
        writer.writeInt32(fieldNumber: 9, count)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBRealTimeBarEvent {
        var ev = IBRealTimeBarEvent(reqId: IBWireSentinels.noValidId, time: 0, open: 0, high: 0, low: 0, close: 0, volume: nil, wap: nil, count: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .varint): ev.time = try reader.readInt64()
            case (3, .fixed64): ev.open = try reader.readDouble()
            case (4, .fixed64): ev.high = try reader.readDouble()
            case (5, .fixed64): ev.low = try reader.readDouble()
            case (6, .fixed64): ev.close = try reader.readDouble()
            case (7, .lengthDelimited): ev.volume = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (8, .lengthDelimited): ev.wap = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (9, .varint): ev.count = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(3) // VERSION = 3
        writer.writeInt32(reqId)
        writer.writeInt64(time)
        try writer.writeDouble(open)
        try writer.writeDouble(high)
        try writer.writeDouble(low)
        try writer.writeDouble(close)
        writer.writeDecimal(volume)
        writer.writeDecimal(wap)
        writer.writeInt32(count)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBRealTimeBarEvent {
        _ = try reader.readInt() // VERSION
        return IBRealTimeBarEvent(
            reqId: try reader.readInt32(),
            time: try reader.readInt64(),
            open: try reader.readDouble(),
            high: try reader.readDouble(),
            low: try reader.readDouble(),
            close: try reader.readDouble(),
            volume: try reader.readOptionalDecimal(),
            wap: try reader.readOptionalDecimal(),
            count: try reader.readInt32()
        )
    }
}

/// `HEAD_TIMESTAMP` (`IN 88`).
public struct IBHeadTimestampEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var headTimestamp: String

    public init(reqId: Int32, headTimestamp: String) {
        self.reqId = reqId
        self.headTimestamp = headTimestamp
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeString(fieldNumber: 2, headTimestamp)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHeadTimestampEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var ts = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited): ts = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHeadTimestampEvent(reqId: reqId, headTimestamp: ts)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(headTimestamp)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHeadTimestampEvent {
        IBHeadTimestampEvent(reqId: try reader.readInt32(), headTimestamp: try reader.readString())
    }
}

/// `HISTOGRAM_DATA` (`IN 89`).
public struct IBHistogramDataEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var entries: [IBHistogramEntry]

    public init(reqId: Int32, entries: [IBHistogramEntry]) {
        self.reqId = reqId
        self.entries = entries
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for entry in entries {
            writer.writeNestedMessage(fieldNumber: 2) { entry.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistogramDataEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var entries: [IBHistogramEntry] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                entries.append(try IBHistogramEntry.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistogramDataEvent(reqId: reqId, entries: entries)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt(entries.count)
        for entry in entries {
            try writer.writeDouble(entry.price)
            writer.writeDecimal(entry.size)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistogramDataEvent {
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var entries: [IBHistogramEntry] = []
        if count > 0 {
            for _ in 0..<count {
                entries.append(IBHistogramEntry(price: try reader.readDouble(), size: try reader.readOptionalDecimal()))
            }
        }
        return IBHistogramDataEvent(reqId: reqId, entries: entries)
    }
}

/// `HISTORICAL_TICKS` (`IN 96`, midpoint).
public struct IBHistoricalTicksEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var ticks: [IBHistoricalTickMidPoint]
    public var isDone: Bool

    public init(reqId: Int32, ticks: [IBHistoricalTickMidPoint], isDone: Bool) {
        self.reqId = reqId
        self.ticks = ticks
        self.isDone = isDone
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for tick in ticks {
            writer.writeNestedMessage(fieldNumber: 2) { tick.encodeProto(into: &$0) }
        }
        writer.writeBool(fieldNumber: 3, isDone)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTicksEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var ticks: [IBHistoricalTickMidPoint] = []
        var isDone = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                ticks.append(try IBHistoricalTickMidPoint.decodeProto(from: &sub))
            case (3, .varint): isDone = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalTicksEvent(reqId: reqId, ticks: ticks, isDone: isDone)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt(ticks.count)
        for tick in ticks {
            writer.writeInt64(tick.time)
            writer.writeInt(0) // unused consistency placeholder in classic IN 96
            try writer.writeDouble(tick.price)
            writer.writeDecimal(tick.size)
        }
        writer.writeBool(isDone)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalTicksEvent {
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var ticks: [IBHistoricalTickMidPoint] = []
        if count > 0 {
            for _ in 0..<count {
                let time = try reader.readInt64()
                _ = try reader.readString() // unused consistency field
                let price = try reader.readDouble()
                let size = try reader.readOptionalDecimal()
                ticks.append(IBHistoricalTickMidPoint(time: time, price: price, size: size))
            }
        }
        let done = try reader.readBool()
        return IBHistoricalTicksEvent(reqId: reqId, ticks: ticks, isDone: done)
    }
}

/// `HISTORICAL_TICKS_BID_ASK` (`IN 97`).
public struct IBHistoricalTicksBidAskEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var ticks: [IBHistoricalTickBidAsk]
    public var isDone: Bool

    public init(reqId: Int32, ticks: [IBHistoricalTickBidAsk], isDone: Bool) {
        self.reqId = reqId
        self.ticks = ticks
        self.isDone = isDone
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for tick in ticks {
            writer.writeNestedMessage(fieldNumber: 2) { tick.encodeProto(into: &$0) }
        }
        writer.writeBool(fieldNumber: 3, isDone)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTicksBidAskEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var ticks: [IBHistoricalTickBidAsk] = []
        var isDone = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                ticks.append(try IBHistoricalTickBidAsk.decodeProto(from: &sub))
            case (3, .varint): isDone = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalTicksBidAskEvent(reqId: reqId, ticks: ticks, isDone: isDone)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt(ticks.count)
        for tick in ticks {
            writer.writeInt64(tick.time)
            writer.writeInt32(tick.attrib.historicalTicksMask)
            try writer.writeDouble(tick.priceBid)
            try writer.writeDouble(tick.priceAsk)
            writer.writeDecimal(tick.sizeBid)
            writer.writeDecimal(tick.sizeAsk)
        }
        writer.writeBool(isDone)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalTicksBidAskEvent {
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var ticks: [IBHistoricalTickBidAsk] = []
        if count > 0 {
            for _ in 0..<count {
                let time = try reader.readInt64()
                let mask = try reader.readInt32()
                let bidPx = try reader.readDouble()
                let askPx = try reader.readDouble()
                let bidSz = try reader.readOptionalDecimal()
                let askSz = try reader.readOptionalDecimal()
                ticks.append(
                    IBHistoricalTickBidAsk(
                        time: time,
                        attrib: IBTickAttribBidAsk(historicalTicksMask: mask),
                        priceBid: bidPx,
                        priceAsk: askPx,
                        sizeBid: bidSz,
                        sizeAsk: askSz
                    )
                )
            }
        }
        let done = try reader.readBool()
        return IBHistoricalTicksBidAskEvent(reqId: reqId, ticks: ticks, isDone: done)
    }
}

/// `HISTORICAL_TICKS_LAST` (`IN 98`).
public struct IBHistoricalTicksLastEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var ticks: [IBHistoricalTickLast]
    public var isDone: Bool

    public init(reqId: Int32, ticks: [IBHistoricalTickLast], isDone: Bool) {
        self.reqId = reqId
        self.ticks = ticks
        self.isDone = isDone
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for tick in ticks {
            writer.writeNestedMessage(fieldNumber: 2) { tick.encodeProto(into: &$0) }
        }
        writer.writeBool(fieldNumber: 3, isDone)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalTicksLastEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var ticks: [IBHistoricalTickLast] = []
        var isDone = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                ticks.append(try IBHistoricalTickLast.decodeProto(from: &sub))
            case (3, .varint): isDone = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalTicksLastEvent(reqId: reqId, ticks: ticks, isDone: isDone)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt(ticks.count)
        for tick in ticks {
            writer.writeInt64(tick.time)
            writer.writeInt32(tick.attrib.classicMask)
            try writer.writeDouble(tick.price)
            writer.writeDecimal(tick.size)
            try writer.writeString(tick.exchange)
            try writer.writeString(tick.specialConditions)
        }
        writer.writeBool(isDone)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalTicksLastEvent {
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var ticks: [IBHistoricalTickLast] = []
        if count > 0 {
            for _ in 0..<count {
                let time = try reader.readInt64()
                let mask = try reader.readInt32()
                let px = try reader.readDouble()
                let sz = try reader.readOptionalDecimal()
                let exch = try reader.readString()
                let cond = try reader.readString()
                ticks.append(
                    IBHistoricalTickLast(
                        time: time,
                        attrib: IBTickAttribLast(classicMask: mask),
                        price: px,
                        size: sz,
                        exchange: exch,
                        specialConditions: cond
                    )
                )
            }
        }
        let done = try reader.readBool()
        return IBHistoricalTicksLastEvent(reqId: reqId, ticks: ticks, isDone: done)
    }
}

/// `SCANNER_PARAMETERS` (`IN 19`).
public struct IBScannerParametersEvent: Sendable, Equatable, Hashable {
    public var xml: String

    public init(xml: String) {
        self.xml = xml
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeString(fieldNumber: 1, xml)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBScannerParametersEvent {
        var xml = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): xml = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBScannerParametersEvent(xml: xml)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        try writer.writeRawUTF8String(xml)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBScannerParametersEvent {
        _ = try reader.readInt()
        return IBScannerParametersEvent(xml: try reader.readString())
    }
}

/// `SCANNER_DATA` (`IN 20`).
public struct IBScannerDataEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var elements: [IBScannerDataElement]

    public init(reqId: Int32, elements: [IBScannerDataElement]) {
        self.reqId = reqId
        self.elements = elements
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        for element in elements {
            writer.writeNestedMessage(fieldNumber: 2) { element.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBScannerDataEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var elements: [IBScannerDataElement] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                elements.append(try IBScannerDataElement.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBScannerDataEvent(reqId: reqId, elements: elements)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(3) // VERSION = 3
        writer.writeInt32(reqId)
        writer.writeInt(elements.count)
        for el in elements {
            writer.writeInt32(el.rank)
            writer.writeInt32(el.contract.conId ?? 0)
            try writer.writeString(el.contract.symbol)
            try writer.writeString(el.contract.secType)
            try writer.writeString(el.contract.lastTradeDateOrContractMonth ?? "")
            writer.writeOptionalDouble(el.contract.strike)
            try writer.writeString(el.contract.right ?? "")
            try writer.writeString(el.contract.exchange)
            try writer.writeString(el.contract.currency)
            try writer.writeString(el.contract.localSymbol ?? "")
            try writer.writeString(el.marketName ?? "")
            try writer.writeString(el.contract.tradingClass ?? "")
            try writer.writeString(el.distance ?? "")
            try writer.writeString(el.benchmark ?? "")
            try writer.writeString(el.projection ?? "")
            try writer.writeString(el.comboKey ?? "")
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBScannerDataEvent {
        _ = try reader.readInt() // VERSION = 3
        let reqId = try reader.readInt32()
        let count = try reader.readInt()
        var elements: [IBScannerDataElement] = []
        if count > 0 {
            for _ in 0..<count {
                let rank = try reader.readInt32()
                let conId = try reader.readInt32()
                let symbol = try reader.readString()
                let secType = try reader.readString()
                let expiry = try reader.readOptionalString()
                let strike = try reader.readOptionalDouble()
                let right = try reader.readOptionalString()
                let exch = try reader.readString()
                let curr = try reader.readString()
                let local = try reader.readOptionalString()
                let marketName = try reader.readOptionalString()
                let tradingClass = try reader.readOptionalString()
                let distance = try reader.readOptionalString()
                let benchmark = try reader.readOptionalString()
                let projection = try reader.readOptionalString()
                let comboKey = try reader.readOptionalString()
                let contract = IBWireContract(
                    conId: conId == 0 ? nil : conId,
                    symbol: symbol,
                    secType: secType,
                    lastTradeDateOrContractMonth: expiry,
                    strike: strike,
                    right: right,
                    exchange: exch,
                    currency: curr,
                    localSymbol: local,
                    tradingClass: tradingClass
                )
                elements.append(
                    IBScannerDataElement(
                        rank: rank,
                        contract: contract,
                        marketName: marketName,
                        distance: distance,
                        benchmark: benchmark,
                        projection: projection,
                        comboKey: comboKey
                    )
                )
            }
        }
        return IBScannerDataEvent(reqId: reqId, elements: elements)
    }
}

/// `NEWS_PROVIDERS` (`IN 85`).
public struct IBNewsProvidersEvent: Sendable, Equatable, Hashable {
    public var providers: [IBNewsProvider]

    public init(providers: [IBNewsProvider]) {
        self.providers = providers
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        for p in providers {
            writer.writeNestedMessage(fieldNumber: 1) { p.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNewsProvidersEvent {
        var providers: [IBNewsProvider] = []
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                providers.append(try IBNewsProvider.decodeProto(from: &sub))
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBNewsProvidersEvent(providers: providers)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(providers.count)
        for p in providers {
            try writer.writeString(p.providerCode)
            try writer.writeRawUTF8String(p.providerName)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBNewsProvidersEvent {
        let count = try reader.readInt()
        var providers: [IBNewsProvider] = []
        if count > 0 {
            for _ in 0..<count {
                providers.append(
                    IBNewsProvider(
                        providerCode: try reader.readString(),
                        providerName: try reader.readUnicodeUnescapedString()
                    )
                )
            }
        }
        return IBNewsProvidersEvent(providers: providers)
    }
}

/// `NEWS_ARTICLE` (`IN 83`).
public struct IBNewsArticleEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var articleType: Int32
    public var articleText: String

    public init(reqId: Int32, articleType: Int32, articleText: String) {
        self.reqId = reqId
        self.articleType = articleType
        self.articleText = articleText
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt32(fieldNumber: 2, articleType)
        writer.writeString(fieldNumber: 3, articleText)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNewsArticleEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var articleType: Int32 = 0
        var text = ""
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): articleType = try reader.readInt32()
            case (3, .lengthDelimited): text = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBNewsArticleEvent(reqId: reqId, articleType: articleType, articleText: text)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt32(articleType)
        try writer.writeRawUTF8String(articleText)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBNewsArticleEvent {
        IBNewsArticleEvent(
            reqId: try reader.readInt32(),
            articleType: try reader.readInt32(),
            articleText: try reader.readUnicodeUnescapedString()
        )
    }
}

/// `TICK_NEWS` (`IN 84`).
public struct IBTickNewsEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var timestamp: Int64
    public var providerCode: String
    public var articleId: String
    public var headline: String
    public var extraData: String

    public init(
        reqId: Int32,
        timestamp: Int64,
        providerCode: String,
        articleId: String,
        headline: String,
        extraData: String = ""
    ) {
        self.reqId = reqId
        self.timestamp = timestamp
        self.providerCode = providerCode
        self.articleId = articleId
        self.headline = headline
        self.extraData = extraData
    }

    /// Headline with IB's leading `{...}!` metadata stripped (`GATEWAY-FACTS.md` §Search, news, scanners).
    public var cleanedHeadline: String {
        IBNewsHeadlineCleaner.clean(headline)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeInt64(fieldNumber: 2, timestamp)
        writer.writeNonEmptyString(fieldNumber: 3, providerCode)
        writer.writeNonEmptyString(fieldNumber: 4, articleId)
        writer.writeString(fieldNumber: 5, headline)
        writer.writeNonEmptyString(fieldNumber: 6, extraData)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBTickNewsEvent {
        var ev = IBTickNewsEvent(reqId: IBWireSentinels.noValidId, timestamp: 0, providerCode: "", articleId: "", headline: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .varint): ev.timestamp = try reader.readInt64()
            case (3, .lengthDelimited): ev.providerCode = try reader.readString()
            case (4, .lengthDelimited): ev.articleId = try reader.readString()
            case (5, .lengthDelimited): ev.headline = try reader.readString()
            case (6, .lengthDelimited): ev.extraData = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        writer.writeInt64(timestamp)
        try writer.writeString(providerCode)
        try writer.writeString(articleId)
        try writer.writeRawUTF8String(headline)
        try writer.writeRawUTF8String(extraData)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBTickNewsEvent {
        IBTickNewsEvent(
            reqId: try reader.readInt32(),
            timestamp: try reader.readInt64(),
            providerCode: try reader.readString(),
            articleId: try reader.readString(),
            headline: try reader.readUnicodeUnescapedString(),
            extraData: try reader.readUnicodeUnescapedString()
        )
    }
}

/// `HISTORICAL_NEWS` (`IN 86`).
public struct IBHistoricalNewsEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var time: String
    public var providerCode: String
    public var articleId: String
    public var headline: String

    public init(
        reqId: Int32,
        time: String,
        providerCode: String,
        articleId: String,
        headline: String
    ) {
        self.reqId = reqId
        self.time = time
        self.providerCode = providerCode
        self.articleId = articleId
        self.headline = headline
    }

    /// Headline with IB's leading `{...}!` metadata stripped (`GATEWAY-FACTS.md` §Search, news, scanners).
    public var cleanedHeadline: String {
        IBNewsHeadlineCleaner.clean(headline)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNonEmptyString(fieldNumber: 2, time)
        writer.writeNonEmptyString(fieldNumber: 3, providerCode)
        writer.writeNonEmptyString(fieldNumber: 4, articleId)
        writer.writeString(fieldNumber: 5, headline)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalNewsEvent {
        var ev = IBHistoricalNewsEvent(reqId: IBWireSentinels.noValidId, time: "", providerCode: "", articleId: "", headline: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.reqId = try reader.readInt32()
            case (2, .lengthDelimited): ev.time = try reader.readString()
            case (3, .lengthDelimited): ev.providerCode = try reader.readString()
            case (4, .lengthDelimited): ev.articleId = try reader.readString()
            case (5, .lengthDelimited): ev.headline = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(reqId)
        try writer.writeString(time)
        try writer.writeString(providerCode)
        try writer.writeString(articleId)
        try writer.writeRawUTF8String(headline)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalNewsEvent {
        IBHistoricalNewsEvent(
            reqId: try reader.readInt32(),
            time: try reader.readString(),
            providerCode: try reader.readString(),
            articleId: try reader.readString(),
            headline: try reader.readUnicodeUnescapedString()
        )
    }
}

/// `HISTORICAL_NEWS_END` (`IN 87`).
public struct IBHistoricalNewsEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var hasMore: Bool

    public init(reqId: Int32, hasMore: Bool) {
        self.reqId = reqId
        self.hasMore = hasMore
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeBool(fieldNumber: 2, hasMore)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBHistoricalNewsEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var hasMore = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .varint): hasMore = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBHistoricalNewsEndEvent(reqId: reqId, hasMore: hasMore)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt32(reqId)
        writer.writeBool(hasMore)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBHistoricalNewsEndEvent {
        IBHistoricalNewsEndEvent(reqId: try reader.readInt32(), hasMore: try reader.readBool())
    }
}

/// `NEWS_BULLETINS` (`IN 14`).
public struct IBNewsBulletinEvent: Sendable, Equatable, Hashable {
    public var newsMsgId: Int32
    public var newsMsgType: Int32
    public var newsMessage: String
    public var originatingExch: String

    public init(
        newsMsgId: Int32,
        newsMsgType: Int32,
        newsMessage: String,
        originatingExch: String
    ) {
        self.newsMsgId = newsMsgId
        self.newsMsgType = newsMsgType
        self.newsMessage = newsMessage
        self.originatingExch = originatingExch
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, newsMsgId)
        writer.writeInt32(fieldNumber: 2, newsMsgType)
        writer.writeString(fieldNumber: 3, newsMessage)
        writer.writeString(fieldNumber: 4, originatingExch)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBNewsBulletinEvent {
        var ev = IBNewsBulletinEvent(newsMsgId: 0, newsMsgType: 0, newsMessage: "", originatingExch: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.newsMsgId = try reader.readInt32()
            case (2, .varint): ev.newsMsgType = try reader.readInt32()
            case (3, .lengthDelimited): ev.newsMessage = try reader.readString()
            case (4, .lengthDelimited): ev.originatingExch = try reader.readString()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(newsMsgId)
        writer.writeInt32(newsMsgType)
        try writer.writeRawUTF8String(newsMessage)
        try writer.writeString(originatingExch)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBNewsBulletinEvent {
        _ = try reader.readInt()
        return IBNewsBulletinEvent(
            newsMsgId: try reader.readInt32(),
            newsMsgType: try reader.readInt32(),
            newsMessage: try reader.readUnicodeUnescapedString(),
            originatingExch: try reader.readString()
        )
    }
}
