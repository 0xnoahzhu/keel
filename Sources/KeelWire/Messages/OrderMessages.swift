import Foundation
import KeelDomain

// MARK: - Order Offset Wire Conventions (`ANSWERS.md`, `T03` Wire Questions)

/// Single-source wire sign and scale conventions for IB relative, trailing-limit, and snap offsets (`ANSWERS.md`).
///
/// - **Relative (`REL`) `percentOffset`:** `Order.java:77` specifies decimal fraction (`0.04` for `4%`, contrasting with `trailingPercent` `3` for `3%`),
///   whereas Keel's ticket UI stores percentage points (`0 < pct < 100`).
/// - **Trailing Stop Limit (`TRAIL LIMIT`) `lmtPriceOffset`:** `reference/` only ships a `BUY +2` sample (`Program.py:1861`), while `ord-object.md:39`
///   documents IB's algebraic relation `lmtPrice = trailStopPrice + lmtPriceOffset` (positive for `BUY` where `limit >= stop`, negative for `SELL` where `limit <= stop`).
///   Encoded here in one place (`BUY: +abs(offset)`, `SELL: -abs(offset)`), untested against a real Gateway fill.
/// - **Snap (`SNAP MID`, `SNAP MKT`) `auxPrice`:** `OrderType.java:52-53` confirms wire tokens `"SNAP MID"` and `"SNAP MKT"`, with non-negative `auxPrice >= 0`
///   following `ORDER-WINDOW-TYPES.md` §1.3/§2.1 F7 (`SNAP MID`: `Buy = Mid - offset`, `Sell = Mid + offset`), untested against a real Gateway fill.
public enum IBOrderOffsetConvention {
    /// Converts UI percentage points (`0 < pct < 100`, e.g. `1.0` for `1%`) to IB wire `Order.percentOffset` decimal fraction (`0.01`).
    public static func wireRelativePercentOffset(fromUIPercentagePoints uiPercent: Double) -> Double {
        uiPercent / 100.0
    }

    /// Converts IB wire `Order.percentOffset` decimal fraction (`0.01`) back to UI percentage points (`1.0`).
    public static func uiRelativePercentagePoints(fromWirePercentOffset wireFraction: Double) -> Double {
        wireFraction * 100.0
    }

    /// Converts unsigned UI `limitOffset >= 0` past the trailing stop to signed IB wire `Order.lmtPriceOffset` (`BUY: +offset`, `SELL: -offset`).
    public static func wireTrailLimitPriceOffset(fromUILimitOffset uiOffset: Double, side: OrderSide) -> Double {
        let magnitude = abs(uiOffset)
        switch side {
        case .buy:
            return magnitude
        case .sell:
            return magnitude == 0 ? 0.0 : -magnitude
        }
    }

    /// Converts signed IB wire `Order.lmtPriceOffset` back to unsigned UI `limitOffset >= 0`.
    public static func uiTrailLimitPriceOffset(fromWireLimitOffset wireOffset: Double) -> Double {
        abs(wireOffset)
    }

    /// Normalizes UI snap offset (`SNAP MID` / `SNAP MKT`) to non-negative wire `Order.auxPrice`.
    public static func wireSnapOffset(fromUIOffset uiOffset: Double) -> Double {
        abs(uiOffset)
    }
}

// MARK: - Order Conditions, Soft Dollar Tier, Attached Orders & Cancel Metadata

/// Numeric IB condition kinds (`OrderCondition.type`, `IB-INTERFACES.md` §2.1, `ord-object.md`).
public enum IBOrderConditionType: RawRepresentable, Sendable, Hashable {
    case price
    case time
    case margin
    case execution
    case volume
    case percentChange
    /// A number this client has no name for. It stays what it is and is never read as another kind.
    case unknown(Int32)

    public init(rawValue: Int32) {
        switch rawValue {
        case 1: self = .price
        case 3: self = .time
        case 4: self = .margin
        case 5: self = .execution
        case 6: self = .volume
        case 7: self = .percentChange
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: Int32 {
        switch self {
        case .price: 1
        case .time: 3
        case .margin: 4
        case .execution: 5
        case .volume: 6
        case .percentChange: 7
        case .unknown(let number): number
        }
    }
}

/// Wire order condition (`OrderCondition`, tags `1..13`).
public struct IBWireOrderCondition: Sendable, Equatable, Hashable {
    public var type: IBOrderConditionType
    /// `true` = `AND` with following condition, `false` = `OR`. Proto tag `2`.
    public var isConjunctionConnection: Bool
    /// `true` = greater-than (`>`), `false` = less-than (`<`). Proto tag `3`.
    public var isMore: Bool?
    public var conId: Int32?
    public var exchange: String?
    public var symbol: String?
    public var secType: String?
    /// Margin cushion integer percentage (`0..100`). Proto tag `8`.
    public var percent: Int32?
    /// Percentage change threshold (`percentChange` condition). Proto tag `9`.
    public var changePercent: Double?
    /// Price threshold (`price` condition). Proto tag `10`.
    public var price: Double?
    /// Trigger method (`price` condition, `0..8`). Proto tag `11`.
    public var triggerMethod: Int32?
    /// Formatted time string (`time` condition). Proto tag `12`.
    public var time: String?
    /// Share/contract volume threshold (`volume` condition). Proto tag `13`.
    public var volume: Int32?

    public init(
        type: IBOrderConditionType,
        isConjunctionConnection: Bool = true,
        isMore: Bool? = nil,
        conId: Int32? = nil,
        exchange: String? = nil,
        symbol: String? = nil,
        secType: String? = nil,
        percent: Int32? = nil,
        changePercent: Double? = nil,
        price: Double? = nil,
        triggerMethod: Int32? = nil,
        time: String? = nil,
        volume: Int32? = nil
    ) {
        self.type = type
        self.isConjunctionConnection = isConjunctionConnection
        self.isMore = isMore
        self.conId = IBWireSentinels.normalizeOptionalInt32(conId)
        self.exchange = (exchange?.isEmpty == true) ? nil : exchange
        self.symbol = (symbol?.isEmpty == true) ? nil : symbol
        self.secType = (secType?.isEmpty == true) ? nil : secType
        self.percent = IBWireSentinels.normalizeOptionalInt32(percent)
        self.changePercent = IBWireSentinels.normalizeOptionalDouble(changePercent)
        self.price = IBWireSentinels.normalizeOptionalDouble(price)
        self.triggerMethod = IBWireSentinels.normalizeOptionalInt32(triggerMethod)
        self.time = (time?.isEmpty == true) ? nil : time
        self.volume = IBWireSentinels.normalizeOptionalInt32(volume)
    }

    public init(domainCondition: OrderConditionSpec) {
        let isMore = (domainCondition.operator == .above)
        switch domainCondition.kind {
        case .price:
            self.init(
                type: .price,
                isConjunctionConnection: domainCondition.conjunctionIsAnd,
                isMore: isMore,
                conId: domainCondition.conId.map(Int32.init),
                exchange: domainCondition.exchange ?? "SMART",
                price: domainCondition.threshold,
                triggerMethod: 0
            )
        case .percent:
            self.init(
                type: .percentChange,
                isConjunctionConnection: domainCondition.conjunctionIsAnd,
                isMore: isMore,
                conId: domainCondition.conId.map(Int32.init),
                exchange: domainCondition.exchange ?? "SMART",
                changePercent: domainCondition.threshold
            )
        case .time:
            self.init(
                type: .time,
                isConjunctionConnection: domainCondition.conjunctionIsAnd,
                isMore: isMore,
                time: domainCondition.timeString
            )
        case .volume:
            self.init(
                type: .volume,
                isConjunctionConnection: domainCondition.conjunctionIsAnd,
                isMore: isMore,
                conId: domainCondition.conId.map(Int32.init),
                exchange: domainCondition.exchange ?? "SMART",
                volume: domainCondition.threshold.map { Int32($0.rounded()) }
            )
        case .margin:
            self.init(
                type: .margin,
                isConjunctionConnection: domainCondition.conjunctionIsAnd,
                isMore: isMore,
                percent: domainCondition.threshold.map { Int32($0.rounded()) }
            )
        }
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, type.rawValue)
        writer.writeBool(fieldNumber: 2, isConjunctionConnection)
        writer.writeBool(fieldNumber: 3, isMore)
        writer.writeInt32(fieldNumber: 4, conId)
        writer.writeNonEmptyString(fieldNumber: 5, exchange)
        writer.writeNonEmptyString(fieldNumber: 6, symbol)
        writer.writeNonEmptyString(fieldNumber: 7, secType)
        writer.writeInt32(fieldNumber: 8, percent)
        writer.writeDouble(fieldNumber: 9, changePercent)
        writer.writeDouble(fieldNumber: 10, price)
        writer.writeInt32(fieldNumber: 11, triggerMethod)
        writer.writeNonEmptyString(fieldNumber: 12, time)
        writer.writeInt32(fieldNumber: 13, volume)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireOrderCondition {
        var rawType: Int32 = 1
        var isAnd = true
        var isMore: Bool?
        var conId: Int32?
        var exchange: String?
        var symbol: String?
        var secType: String?
        var percent: Int32?
        var changePercent: Double?
        var price: Double?
        var triggerMethod: Int32?
        var time: String?
        var volume: Int32?

        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): rawType = try reader.readInt32()
            case (2, .varint): isAnd = try reader.readBool()
            case (3, .varint): isMore = try reader.readBool()
            case (4, .varint): conId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (5, .lengthDelimited):
                let s = try reader.readString()
                exchange = s.isEmpty ? nil : s
            case (6, .lengthDelimited):
                let s = try reader.readString()
                symbol = s.isEmpty ? nil : s
            case (7, .lengthDelimited):
                let s = try reader.readString()
                secType = s.isEmpty ? nil : s
            case (8, .varint): percent = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (9, .fixed64): changePercent = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (10, .fixed64): price = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (11, .varint): triggerMethod = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (12, .lengthDelimited):
                let s = try reader.readString()
                time = s.isEmpty ? nil : s
            case (13, .varint): volume = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        let condType = IBOrderConditionType(rawValue: rawType)
        return IBWireOrderCondition(
            type: condType,
            isConjunctionConnection: isAnd,
            isMore: isMore,
            conId: conId,
            exchange: exchange,
            symbol: symbol,
            secType: secType,
            percent: percent,
            changePercent: changePercent,
            price: price,
            triggerMethod: triggerMethod,
            time: time,
            volume: volume
        )
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(type.rawValue)
        try writer.writeString(isConjunctionConnection ? "a" : "o")
        switch type {
        case .execution:
            try writer.writeString(secType ?? "")
            try writer.writeString(exchange ?? "")
            try writer.writeString(symbol ?? "")
        case .margin:
            writer.writeBool(isMore ?? true)
            try writer.writeString(percent.map(String.init) ?? "0")
        case .time:
            writer.writeBool(isMore ?? true)
            try writer.writeString(time ?? "")
        case .price:
            writer.writeBool(isMore ?? true)
            try writer.writeString(price.map { String($0) } ?? "0")
            writer.writeInt32(conId ?? 0)
            try writer.writeString(exchange ?? "")
            writer.writeInt32(triggerMethod ?? 0)
        case .percentChange:
            writer.writeBool(isMore ?? true)
            try writer.writeString(changePercent.map { String($0) } ?? "0")
            writer.writeInt32(conId ?? 0)
            try writer.writeString(exchange ?? "")
        case .volume:
            writer.writeBool(isMore ?? true)
            try writer.writeString(volume.map(String.init) ?? "0")
            writer.writeInt32(conId ?? 0)
            try writer.writeString(exchange ?? "")
        case .unknown(let number):
            throw IBWireError.invalidClassicInteger(String(number))
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBWireOrderCondition {
        let rawType = try reader.readInt32()
        let condType = IBOrderConditionType(rawValue: rawType)
        let connector = try reader.readString()
        let isAnd = (connector == "a")
        switch condType {
        case .execution:
            let secType = try reader.readOptionalString()
            let exch = try reader.readOptionalString()
            let sym = try reader.readOptionalString()
            return IBWireOrderCondition(
                type: .execution,
                isConjunctionConnection: isAnd,
                exchange: exch,
                symbol: sym,
                secType: secType
            )
        case .margin:
            let isMore = try reader.readBool()
            let pctText = try reader.readString()
            let pct = Int32(pctText) ?? Double(pctText).map { Int32($0.rounded()) }
            return IBWireOrderCondition(type: .margin, isConjunctionConnection: isAnd, isMore: isMore, percent: pct)
        case .time:
            let isMore = try reader.readBool()
            let tm = try reader.readOptionalString()
            return IBWireOrderCondition(type: .time, isConjunctionConnection: isAnd, isMore: isMore, time: tm)
        case .price:
            let isMore = try reader.readBool()
            let px = Double(try reader.readString())
            let conId = try reader.readInt32()
            let exch = try reader.readOptionalString()
            let trig = try reader.readInt32()
            return IBWireOrderCondition(
                type: .price,
                isConjunctionConnection: isAnd,
                isMore: isMore,
                conId: conId,
                exchange: exch,
                price: px,
                triggerMethod: trig
            )
        case .percentChange:
            let isMore = try reader.readBool()
            let chg = Double(try reader.readString())
            let conId = try reader.readInt32()
            let exch = try reader.readOptionalString()
            return IBWireOrderCondition(
                type: .percentChange,
                isConjunctionConnection: isAnd,
                isMore: isMore,
                conId: conId,
                exchange: exch,
                changePercent: chg
            )
        case .volume:
            let isMore = try reader.readBool()
            let vol = Int32(try reader.readString())
            let conId = try reader.readInt32()
            let exch = try reader.readOptionalString()
            return IBWireOrderCondition(
                type: .volume,
                isConjunctionConnection: isAnd,
                isMore: isMore,
                conId: conId,
                exchange: exch,
                volume: vol
            )
        case .unknown(let number):
            // Fields without tags: nothing says where a kind without a name ends, so the rest cannot be read either.
            throw IBWireError.invalidClassicInteger(String(number))
        }
    }
}

/// Soft-dollar tier (`SoftDollarTier`, tags `1..3`).
public struct IBWireSoftDollarTier: Sendable, Equatable, Hashable {
    public var name: String?
    public var value: String?
    public var displayName: String?

    public init(name: String? = nil, value: String? = nil, displayName: String? = nil) {
        self.name = (name?.isEmpty == true) ? nil : name
        self.value = (value?.isEmpty == true) ? nil : value
        self.displayName = (displayName?.isEmpty == true) ? nil : displayName
    }

    public var isEmpty: Bool {
        name == nil && value == nil && displayName == nil
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, name)
        writer.writeNonEmptyString(fieldNumber: 2, value)
        writer.writeNonEmptyString(fieldNumber: 3, displayName)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireSoftDollarTier {
        var tier = IBWireSoftDollarTier()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                let s = try reader.readString()
                tier.name = s.isEmpty ? nil : s
            case (2, .lengthDelimited):
                let s = try reader.readString()
                tier.value = s.isEmpty ? nil : s
            case (3, .lengthDelimited):
                let s = try reader.readString()
                tier.displayName = s.isEmpty ? nil : s
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return tier
    }
}

/// Attached preset orders on `PlaceOrderRequest` (`AttachedOrders`, tags `1..4`, `sv >= 218`).
public struct IBWireAttachedOrders: Sendable, Equatable, Hashable {
    public var slOrderId: Int32?
    public var slOrderType: String?
    public var ptOrderId: Int32?
    public var ptOrderType: String?

    public init(
        slOrderId: Int32? = nil,
        slOrderType: String? = nil,
        ptOrderId: Int32? = nil,
        ptOrderType: String? = nil
    ) {
        self.slOrderId = IBWireSentinels.normalizeOptionalInt32(slOrderId)
        self.slOrderType = (slOrderType?.isEmpty == true) ? nil : slOrderType
        self.ptOrderId = IBWireSentinels.normalizeOptionalInt32(ptOrderId)
        self.ptOrderType = (ptOrderType?.isEmpty == true) ? nil : ptOrderType
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, slOrderId)
        writer.writeNonEmptyString(fieldNumber: 2, slOrderType)
        writer.writeInt32(fieldNumber: 3, ptOrderId)
        writer.writeNonEmptyString(fieldNumber: 4, ptOrderType)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireAttachedOrders {
        var attached = IBWireAttachedOrders()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): attached.slOrderId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (2, .lengthDelimited):
                let s = try reader.readString()
                attached.slOrderType = s.isEmpty ? nil : s
            case (3, .varint): attached.ptOrderId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (4, .lengthDelimited):
                let s = try reader.readString()
                attached.ptOrderType = s.isEmpty ? nil : s
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return attached
    }
}

/// Optional cancel parameters (`OrderCancel`, tags `1..3`).
public struct IBWireOrderCancel: Sendable, Equatable, Hashable {
    public var manualOrderCancelTime: String?
    public var extOperator: String?
    public var manualOrderIndicator: Int32?

    public init(
        manualOrderCancelTime: String? = nil,
        extOperator: String? = nil,
        manualOrderIndicator: Int32? = nil
    ) {
        self.manualOrderCancelTime = (manualOrderCancelTime?.isEmpty == true) ? nil : manualOrderCancelTime
        self.extOperator = (extOperator?.isEmpty == true) ? nil : extOperator
        self.manualOrderIndicator = IBWireSentinels.normalizeOptionalInt32(manualOrderIndicator)
    }

    public var isEmpty: Bool {
        manualOrderCancelTime == nil && extOperator == nil && manualOrderIndicator == nil
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, manualOrderCancelTime)
        writer.writeNonEmptyString(fieldNumber: 2, extOperator)
        writer.writeInt32(fieldNumber: 3, manualOrderIndicator)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireOrderCancel {
        var cancel = IBWireOrderCancel()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                let s = try reader.readString()
                cancel.manualOrderCancelTime = s.isEmpty ? nil : s
            case (2, .lengthDelimited):
                let s = try reader.readString()
                cancel.extOperator = s.isEmpty ? nil : s
            case (3, .varint):
                cancel.manualOrderIndicator = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return cancel
    }
}

// MARK: - Wire Order Schema (`Order`, tags `1..147`)

/// Wire order payload supporting all 18 US stock/ETF and 10 option order types, `BAG` combos, brackets, `OCA`, algos, conditions, adjustable stops, and `sv 228` Early session flags.
public struct IBWireOrder: Sendable, Equatable, Hashable {
    public var clientId: Int32?
    public var orderId: Int32?
    public var permId: Int64?
    public var parentId: Int32?
    public var action: String
    public var totalQuantity: Decimal?
    public var displaySize: Int32?
    public var orderType: String
    public var lmtPrice: Double?
    public var auxPrice: Double?
    public var tif: String?
    public var account: String?
    public var allOrNone: Bool?
    public var blockOrder: Bool?
    public var hidden: Bool?
    public var outsideRth: Bool?
    public var sweepToFill: Bool?
    public var percentOffset: Double?
    public var trailingPercent: Double?
    public var trailStopPrice: Double?
    public var minQty: Int32?
    public var goodAfterTime: String?
    public var goodTillDate: String?
    public var ocaGroup: String?
    public var orderRef: String?
    public var ocaType: Int32?
    public var triggerMethod: Int32?
    public var activeStartTime: String?
    public var activeStopTime: String?
    public var algoStrategy: String?
    public var algoParams: [String: String]
    public var algoId: String?
    public var smartComboRoutingParams: [String: String]
    public var whatIf: Bool?
    /// Explicit transmission flag (`Order.transmit`, tag `66`; must be explicitly emitted in Protobuf orders, `ord-object.md`).
    public var transmit: Bool?
    public var discretionaryAmt: Double?
    public var notHeld: Bool?
    public var orderMiscOptions: [String: String]
    public var adjustedOrderType: String?
    public var triggerPrice: Double?
    public var adjustedStopPrice: Double?
    public var adjustedStopLimitPrice: Double?
    public var adjustedTrailingAmount: Double?
    public var adjustableTrailingUnit: Int32?
    public var lmtPriceOffset: Double?
    public var conditions: [IBWireOrderCondition]
    public var conditionsCancelOrder: Bool?
    public var conditionsIgnoreRth: Bool?
    public var softDollarTier: IBWireSoftDollarTier?
    /// Native cash-quantity amount (`Order.cashQty`, tag `106`, decoded for orders Keel does not show; never sent by Keel).
    public var cashQty: Double?
    public var autoCancelDate: String?
    public var filledQuantity: Decimal?
    public var autoCancelParent: Bool?
    public var imbalanceOnly: Bool?
    public var parentPermId: Int64?
    public var duration: Int32?
    public var advancedErrorOverride: String?
    public var submitter: String?
    public var deactivate: Bool?
    public var postOnly: Bool?
    public var allowPreOpen: Bool?
    public var ignoreOpenAuction: Bool?
    /// Retired legacy overnight flag (tag `135`, decoded for historical compatibility, never sent by Keel).
    public var includeOvernight: Bool?
    /// Early + Day flag (`Order.includeEarly`, tag `146`, requires `sv >= 228`).
    public var includeEarly: Bool?
    /// Early-session condition evaluation flag (`Order.conditionsIncludeEarly`, tag `147`, requires `sv >= 228`).
    public var conditionsIncludeEarly: Bool?

    public init(
        clientId: Int32? = nil,
        orderId: Int32? = nil,
        permId: Int64? = nil,
        parentId: Int32? = nil,
        action: String = "BUY",
        totalQuantity: Decimal? = nil,
        displaySize: Int32? = nil,
        orderType: String = "LMT",
        lmtPrice: Double? = nil,
        auxPrice: Double? = nil,
        tif: String? = "DAY",
        account: String? = nil,
        allOrNone: Bool? = nil,
        blockOrder: Bool? = nil,
        hidden: Bool? = nil,
        outsideRth: Bool? = nil,
        sweepToFill: Bool? = nil,
        percentOffset: Double? = nil,
        trailingPercent: Double? = nil,
        trailStopPrice: Double? = nil,
        minQty: Int32? = nil,
        goodAfterTime: String? = nil,
        goodTillDate: String? = nil,
        ocaGroup: String? = nil,
        orderRef: String? = nil,
        ocaType: Int32? = nil,
        triggerMethod: Int32? = nil,
        activeStartTime: String? = nil,
        activeStopTime: String? = nil,
        algoStrategy: String? = nil,
        algoParams: [String: String] = [:],
        algoId: String? = nil,
        smartComboRoutingParams: [String: String] = [:],
        whatIf: Bool? = nil,
        transmit: Bool? = true,
        discretionaryAmt: Double? = nil,
        notHeld: Bool? = nil,
        orderMiscOptions: [String: String] = [:],
        adjustedOrderType: String? = nil,
        triggerPrice: Double? = nil,
        adjustedStopPrice: Double? = nil,
        adjustedStopLimitPrice: Double? = nil,
        adjustedTrailingAmount: Double? = nil,
        adjustableTrailingUnit: Int32? = nil,
        lmtPriceOffset: Double? = nil,
        conditions: [IBWireOrderCondition] = [],
        conditionsCancelOrder: Bool? = nil,
        conditionsIgnoreRth: Bool? = nil,
        softDollarTier: IBWireSoftDollarTier? = nil,
        cashQty: Double? = nil,
        autoCancelDate: String? = nil,
        filledQuantity: Decimal? = nil,
        autoCancelParent: Bool? = nil,
        imbalanceOnly: Bool? = nil,
        parentPermId: Int64? = nil,
        duration: Int32? = nil,
        advancedErrorOverride: String? = nil,
        submitter: String? = nil,
        deactivate: Bool? = nil,
        postOnly: Bool? = nil,
        allowPreOpen: Bool? = nil,
        ignoreOpenAuction: Bool? = nil,
        includeOvernight: Bool? = nil,
        includeEarly: Bool? = nil,
        conditionsIncludeEarly: Bool? = nil
    ) {
        self.clientId = IBWireSentinels.normalizeOptionalInt32(clientId)
        self.orderId = IBWireSentinels.normalizeOptionalInt32(orderId)
        self.permId = (permId == 0) ? nil : IBWireSentinels.normalizeOptionalInt64(permId)
        self.parentId = (parentId == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(parentId)
        self.action = action
        self.totalQuantity = totalQuantity
        self.displaySize = (displaySize == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(displaySize)
        self.orderType = orderType
        self.lmtPrice = IBWireSentinels.normalizeOptionalDouble(lmtPrice)
        self.auxPrice = IBWireSentinels.normalizeOptionalDouble(auxPrice)
        self.tif = Self.nonEmpty(tif)
        self.account = Self.nonEmpty(account)
        self.allOrNone = allOrNone
        self.blockOrder = blockOrder
        self.hidden = hidden
        self.outsideRth = outsideRth
        self.sweepToFill = sweepToFill
        self.percentOffset = IBWireSentinels.normalizeOptionalDouble(percentOffset)
        self.trailingPercent = IBWireSentinels.normalizeOptionalDouble(trailingPercent)
        self.trailStopPrice = IBWireSentinels.normalizeOptionalDouble(trailStopPrice)
        self.minQty = IBWireSentinels.normalizeOptionalInt32(minQty)
        self.goodAfterTime = Self.nonEmpty(goodAfterTime)
        self.goodTillDate = Self.nonEmpty(goodTillDate)
        self.ocaGroup = Self.nonEmpty(ocaGroup)
        self.orderRef = Self.nonEmpty(orderRef)
        self.ocaType = (ocaType == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(ocaType)
        self.triggerMethod = IBWireSentinels.normalizeOptionalInt32(triggerMethod)
        self.activeStartTime = Self.nonEmpty(activeStartTime)
        self.activeStopTime = Self.nonEmpty(activeStopTime)
        self.algoStrategy = Self.nonEmpty(algoStrategy)
        self.algoParams = algoParams
        self.algoId = Self.nonEmpty(algoId)
        self.smartComboRoutingParams = smartComboRoutingParams
        self.whatIf = whatIf
        self.transmit = transmit
        self.discretionaryAmt = IBWireSentinels.normalizeOptionalDouble(discretionaryAmt)
        self.notHeld = notHeld
        self.orderMiscOptions = orderMiscOptions
        self.adjustedOrderType = Self.nonEmpty(adjustedOrderType)
        self.triggerPrice = IBWireSentinels.normalizeOptionalDouble(triggerPrice)
        self.adjustedStopPrice = IBWireSentinels.normalizeOptionalDouble(adjustedStopPrice)
        self.adjustedStopLimitPrice = IBWireSentinels.normalizeOptionalDouble(adjustedStopLimitPrice)
        self.adjustedTrailingAmount = IBWireSentinels.normalizeOptionalDouble(adjustedTrailingAmount)
        self.adjustableTrailingUnit = IBWireSentinels.normalizeOptionalInt32(adjustableTrailingUnit)
        self.lmtPriceOffset = IBWireSentinels.normalizeOptionalDouble(lmtPriceOffset)
        self.conditions = conditions
        self.conditionsCancelOrder = conditionsCancelOrder
        self.conditionsIgnoreRth = conditionsIgnoreRth
        self.softDollarTier = (softDollarTier?.isEmpty == true) ? nil : softDollarTier
        self.cashQty = IBWireSentinels.normalizeOptionalDouble(cashQty)
        self.autoCancelDate = Self.nonEmpty(autoCancelDate)
        self.filledQuantity = filledQuantity
        self.autoCancelParent = autoCancelParent
        self.imbalanceOnly = imbalanceOnly
        self.parentPermId = (parentPermId == 0) ? nil : IBWireSentinels.normalizeOptionalInt64(parentPermId)
        self.duration = IBWireSentinels.normalizeOptionalInt32(duration)
        self.advancedErrorOverride = Self.nonEmpty(advancedErrorOverride)
        self.submitter = Self.nonEmpty(submitter)
        self.deactivate = deactivate
        self.postOnly = postOnly
        self.allowPreOpen = allowPreOpen
        self.ignoreOpenAuction = ignoreOpenAuction
        self.includeOvernight = includeOvernight
        self.includeEarly = includeEarly
        self.conditionsIncludeEarly = conditionsIncludeEarly
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, clientId)
        writer.writeInt32(fieldNumber: 2, orderId)
        writer.writeInt64(fieldNumber: 3, permId)
        writer.writeInt32(fieldNumber: 4, parentId)
        writer.writeNonEmptyString(fieldNumber: 5, action)
        writer.writeNonEmptyString(fieldNumber: 6, totalQuantity.map(IBWireSentinels.formatDecimal))
        writer.writeInt32(fieldNumber: 7, displaySize)
        writer.writeNonEmptyString(fieldNumber: 8, orderType)
        writer.writeDouble(fieldNumber: 9, lmtPrice)
        writer.writeDouble(fieldNumber: 10, auxPrice)
        writer.writeNonEmptyString(fieldNumber: 11, tif)
        writer.writeNonEmptyString(fieldNumber: 12, account)
        writer.writeBool(fieldNumber: 16, allOrNone)
        writer.writeBool(fieldNumber: 17, blockOrder)
        writer.writeBool(fieldNumber: 18, hidden)
        writer.writeBool(fieldNumber: 19, outsideRth)
        writer.writeBool(fieldNumber: 20, sweepToFill)
        writer.writeDouble(fieldNumber: 21, percentOffset)
        writer.writeDouble(fieldNumber: 22, trailingPercent)
        writer.writeDouble(fieldNumber: 23, trailStopPrice)
        writer.writeInt32(fieldNumber: 24, minQty)
        writer.writeNonEmptyString(fieldNumber: 25, goodAfterTime)
        writer.writeNonEmptyString(fieldNumber: 26, goodTillDate)
        writer.writeNonEmptyString(fieldNumber: 27, ocaGroup)
        writer.writeNonEmptyString(fieldNumber: 28, orderRef)
        writer.writeInt32(fieldNumber: 30, ocaType)
        writer.writeInt32(fieldNumber: 31, triggerMethod)
        writer.writeNonEmptyString(fieldNumber: 32, activeStartTime)
        writer.writeNonEmptyString(fieldNumber: 33, activeStopTime)
        writer.writeNonEmptyString(fieldNumber: 61, algoStrategy)
        writer.writeStringMap(fieldNumber: 62, algoParams)
        writer.writeNonEmptyString(fieldNumber: 63, algoId)
        writer.writeStringMap(fieldNumber: 64, smartComboRoutingParams)
        writer.writeBool(fieldNumber: 65, whatIf)
        writer.writeBool(fieldNumber: 66, transmit)
        writer.writeDouble(fieldNumber: 76, discretionaryAmt)
        writer.writeBool(fieldNumber: 83, notHeld)
        writer.writeStringMap(fieldNumber: 84, orderMiscOptions)
        writer.writeNonEmptyString(fieldNumber: 93, adjustedOrderType)
        writer.writeDouble(fieldNumber: 94, triggerPrice)
        writer.writeDouble(fieldNumber: 95, adjustedStopPrice)
        writer.writeDouble(fieldNumber: 96, adjustedStopLimitPrice)
        writer.writeDouble(fieldNumber: 97, adjustedTrailingAmount)
        writer.writeInt32(fieldNumber: 98, adjustableTrailingUnit)
        writer.writeDouble(fieldNumber: 99, lmtPriceOffset)
        for cond in conditions {
            writer.writeNestedMessage(fieldNumber: 100) { cond.encodeProto(into: &$0) }
        }
        writer.writeBool(fieldNumber: 101, conditionsCancelOrder)
        writer.writeBool(fieldNumber: 102, conditionsIgnoreRth)
        if let softDollarTier, !softDollarTier.isEmpty {
            writer.writeNestedMessage(fieldNumber: 105) { softDollarTier.encodeProto(into: &$0) }
        }
        writer.writeDouble(fieldNumber: 106, cashQty)
        writer.writeNonEmptyString(fieldNumber: 114, autoCancelDate)
        writer.writeNonEmptyString(fieldNumber: 115, filledQuantity.map(IBWireSentinels.formatDecimal))
        writer.writeBool(fieldNumber: 117, autoCancelParent)
        writer.writeBool(fieldNumber: 119, imbalanceOnly)
        writer.writeInt64(fieldNumber: 121, parentPermId)
        writer.writeInt32(fieldNumber: 123, duration)
        writer.writeNonEmptyString(fieldNumber: 125, advancedErrorOverride)
        writer.writeBool(fieldNumber: 135, includeOvernight)
        writer.writeNonEmptyString(fieldNumber: 137, submitter)
        writer.writeBool(fieldNumber: 138, deactivate)
        writer.writeBool(fieldNumber: 139, postOnly)
        writer.writeBool(fieldNumber: 140, allowPreOpen)
        writer.writeBool(fieldNumber: 141, ignoreOpenAuction)
        writer.writeBool(fieldNumber: 146, includeEarly)
        writer.writeBool(fieldNumber: 147, conditionsIncludeEarly)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireOrder {
        var o = IBWireOrder(action: "", orderType: "", tif: nil, transmit: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): o.clientId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (2, .varint): o.orderId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (3, .varint):
                let p = try reader.readInt64()
                o.permId = (p == 0) ? nil : IBWireSentinels.normalizeOptionalInt64(p)
            case (4, .varint):
                let p = try reader.readInt32()
                o.parentId = (p == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(p)
            case (5, .lengthDelimited): o.action = try reader.readString()
            case (6, .lengthDelimited): o.totalQuantity = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (7, .varint):
                let d = try reader.readInt32()
                o.displaySize = (d == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(d)
            case (8, .lengthDelimited): o.orderType = try reader.readString()
            case (9, .fixed64): o.lmtPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (10, .fixed64): o.auxPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (11, .lengthDelimited): o.tif = nonEmpty(try reader.readString())
            case (12, .lengthDelimited): o.account = nonEmpty(try reader.readString())
            case (16, .varint): o.allOrNone = try reader.readBool()
            case (17, .varint): o.blockOrder = try reader.readBool()
            case (18, .varint): o.hidden = try reader.readBool()
            case (19, .varint): o.outsideRth = try reader.readBool()
            case (20, .varint): o.sweepToFill = try reader.readBool()
            case (21, .fixed64): o.percentOffset = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (22, .fixed64): o.trailingPercent = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (23, .fixed64): o.trailStopPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (24, .varint): o.minQty = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (25, .lengthDelimited): o.goodAfterTime = nonEmpty(try reader.readString())
            case (26, .lengthDelimited): o.goodTillDate = nonEmpty(try reader.readString())
            case (27, .lengthDelimited): o.ocaGroup = nonEmpty(try reader.readString())
            case (28, .lengthDelimited): o.orderRef = nonEmpty(try reader.readString())
            case (30, .varint):
                let t = try reader.readInt32()
                o.ocaType = (t == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(t)
            case (31, .varint): o.triggerMethod = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (32, .lengthDelimited): o.activeStartTime = nonEmpty(try reader.readString())
            case (33, .lengthDelimited): o.activeStopTime = nonEmpty(try reader.readString())
            case (61, .lengthDelimited): o.algoStrategy = nonEmpty(try reader.readString())
            case (62, .lengthDelimited): try reader.readStringMapEntry(into: &o.algoParams)
            case (63, .lengthDelimited): o.algoId = nonEmpty(try reader.readString())
            case (64, .lengthDelimited): try reader.readStringMapEntry(into: &o.smartComboRoutingParams)
            case (65, .varint): o.whatIf = try reader.readBool()
            case (66, .varint): o.transmit = try reader.readBool()
            case (76, .fixed64): o.discretionaryAmt = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (83, .varint): o.notHeld = try reader.readBool()
            case (84, .lengthDelimited): try reader.readStringMapEntry(into: &o.orderMiscOptions)
            case (93, .lengthDelimited): o.adjustedOrderType = nonEmpty(try reader.readString())
            case (94, .fixed64): o.triggerPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (95, .fixed64): o.adjustedStopPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (96, .fixed64): o.adjustedStopLimitPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (97, .fixed64): o.adjustedTrailingAmount = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (98, .varint): o.adjustableTrailingUnit = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (99, .fixed64): o.lmtPriceOffset = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (100, .lengthDelimited):
                var sub = try reader.readSubmessage()
                o.conditions.append(try IBWireOrderCondition.decodeProto(from: &sub))
            case (101, .varint): o.conditionsCancelOrder = try reader.readBool()
            case (102, .varint): o.conditionsIgnoreRth = try reader.readBool()
            case (105, .lengthDelimited):
                var sub = try reader.readSubmessage()
                let tier = try IBWireSoftDollarTier.decodeProto(from: &sub)
                o.softDollarTier = tier.isEmpty ? nil : tier
            case (106, .fixed64): o.cashQty = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (114, .lengthDelimited): o.autoCancelDate = nonEmpty(try reader.readString())
            case (115, .lengthDelimited): o.filledQuantity = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (117, .varint): o.autoCancelParent = try reader.readBool()
            case (119, .varint): o.imbalanceOnly = try reader.readBool()
            case (121, .varint):
                let pp = try reader.readInt64()
                o.parentPermId = (pp == 0) ? nil : IBWireSentinels.normalizeOptionalInt64(pp)
            case (123, .varint): o.duration = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (125, .lengthDelimited): o.advancedErrorOverride = nonEmpty(try reader.readString())
            case (135, .varint): o.includeOvernight = try reader.readBool()
            case (137, .lengthDelimited): o.submitter = nonEmpty(try reader.readString())
            case (138, .varint): o.deactivate = try reader.readBool()
            case (139, .varint): o.postOnly = try reader.readBool()
            case (140, .varint): o.allowPreOpen = try reader.readBool()
            case (141, .varint): o.ignoreOpenAuction = try reader.readBool()
            case (146, .varint): o.includeEarly = try reader.readBool()
            case (147, .varint): o.conditionsIncludeEarly = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return o
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

// MARK: - Wire Order State, Execution & Commission Schemas

/// Allocation entry inside `OrderState.orderAllocations` (`OrderAllocation`, tags `1..7`).
public struct IBWireOrderAllocation: Sendable, Equatable, Hashable {
    public var account: String?
    public var position: Decimal?
    public var positionDesired: Decimal?
    public var positionAfter: Decimal?
    public var desiredAllocQty: Decimal?
    public var allowedAllocQty: Decimal?
    public var isMonetary: Bool?

    public init(
        account: String? = nil,
        position: Decimal? = nil,
        positionDesired: Decimal? = nil,
        positionAfter: Decimal? = nil,
        desiredAllocQty: Decimal? = nil,
        allowedAllocQty: Decimal? = nil,
        isMonetary: Bool? = nil
    ) {
        self.account = (account?.isEmpty == true) ? nil : account
        self.position = position
        self.positionDesired = positionDesired
        self.positionAfter = positionAfter
        self.desiredAllocQty = desiredAllocQty
        self.allowedAllocQty = allowedAllocQty
        self.isMonetary = isMonetary
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, account)
        writer.writeNonEmptyString(fieldNumber: 2, position.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 3, positionDesired.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 4, positionAfter.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 5, desiredAllocQty.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 6, allowedAllocQty.map(IBWireSentinels.formatDecimal))
        writer.writeBool(fieldNumber: 7, isMonetary)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireOrderAllocation {
        var alloc = IBWireOrderAllocation()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                let s = try reader.readString()
                alloc.account = s.isEmpty ? nil : s
            case (2, .lengthDelimited): alloc.position = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (3, .lengthDelimited): alloc.positionDesired = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (4, .lengthDelimited): alloc.positionAfter = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (5, .lengthDelimited): alloc.desiredAllocQty = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (6, .lengthDelimited): alloc.allowedAllocQty = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (7, .varint): alloc.isMonetary = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return alloc
    }
}

/// Wire order state & what-if preview snapshot (`OrderState`, tags `1..43`; `IB-INTERFACES.md` §2.1, `GATEWAY-FACTS.md` §Previews).
public struct IBWireOrderState: Sendable, Equatable, Hashable {
    public var status: String?
    public var initMarginBefore: Double?
    public var maintMarginBefore: Double?
    public var equityWithLoanBefore: Double?
    public var initMarginChange: Double?
    public var maintMarginChange: Double?
    public var equityWithLoanChange: Double?
    public var initMarginAfter: Double?
    public var maintMarginAfter: Double?
    public var equityWithLoanAfter: Double?
    public var commissionAndFees: Double?
    public var minCommissionAndFees: Double?
    public var maxCommissionAndFees: Double?
    public var commissionAndFeesCurrency: String?
    public var marginCurrency: String?
    // Nine OutsideRTH margin fields (`sv >= 195`, tags `16..24`):
    public var initMarginBeforeOutsideRTH: Double?
    public var maintMarginBeforeOutsideRTH: Double?
    public var equityWithLoanBeforeOutsideRTH: Double?
    public var initMarginChangeOutsideRTH: Double?
    public var maintMarginChangeOutsideRTH: Double?
    public var equityWithLoanChangeOutsideRTH: Double?
    public var initMarginAfterOutsideRTH: Double?
    public var maintMarginAfterOutsideRTH: Double?
    public var equityWithLoanAfterOutsideRTH: Double?
    public var suggestedSize: Decimal?
    public var rejectReason: String?
    public var orderAllocations: [IBWireOrderAllocation]
    public var warningText: String?
    public var completedTime: String?
    public var completedStatus: String?

    public init(
        status: String? = nil,
        initMarginBefore: Double? = nil,
        maintMarginBefore: Double? = nil,
        equityWithLoanBefore: Double? = nil,
        initMarginChange: Double? = nil,
        maintMarginChange: Double? = nil,
        equityWithLoanChange: Double? = nil,
        initMarginAfter: Double? = nil,
        maintMarginAfter: Double? = nil,
        equityWithLoanAfter: Double? = nil,
        commissionAndFees: Double? = nil,
        minCommissionAndFees: Double? = nil,
        maxCommissionAndFees: Double? = nil,
        commissionAndFeesCurrency: String? = nil,
        marginCurrency: String? = nil,
        initMarginBeforeOutsideRTH: Double? = nil,
        maintMarginBeforeOutsideRTH: Double? = nil,
        equityWithLoanBeforeOutsideRTH: Double? = nil,
        initMarginChangeOutsideRTH: Double? = nil,
        maintMarginChangeOutsideRTH: Double? = nil,
        equityWithLoanChangeOutsideRTH: Double? = nil,
        initMarginAfterOutsideRTH: Double? = nil,
        maintMarginAfterOutsideRTH: Double? = nil,
        equityWithLoanAfterOutsideRTH: Double? = nil,
        suggestedSize: Decimal? = nil,
        rejectReason: String? = nil,
        orderAllocations: [IBWireOrderAllocation] = [],
        warningText: String? = nil,
        completedTime: String? = nil,
        completedStatus: String? = nil
    ) {
        self.status = Self.nonEmpty(status)
        self.initMarginBefore = IBWireSentinels.normalizeOptionalDouble(initMarginBefore)
        self.maintMarginBefore = IBWireSentinels.normalizeOptionalDouble(maintMarginBefore)
        self.equityWithLoanBefore = IBWireSentinels.normalizeOptionalDouble(equityWithLoanBefore)
        self.initMarginChange = IBWireSentinels.normalizeOptionalDouble(initMarginChange)
        self.maintMarginChange = IBWireSentinels.normalizeOptionalDouble(maintMarginChange)
        self.equityWithLoanChange = IBWireSentinels.normalizeOptionalDouble(equityWithLoanChange)
        self.initMarginAfter = IBWireSentinels.normalizeOptionalDouble(initMarginAfter)
        self.maintMarginAfter = IBWireSentinels.normalizeOptionalDouble(maintMarginAfter)
        self.equityWithLoanAfter = IBWireSentinels.normalizeOptionalDouble(equityWithLoanAfter)
        self.commissionAndFees = IBWireSentinels.normalizeOptionalDouble(commissionAndFees)
        self.minCommissionAndFees = IBWireSentinels.normalizeOptionalDouble(minCommissionAndFees)
        self.maxCommissionAndFees = IBWireSentinels.normalizeOptionalDouble(maxCommissionAndFees)
        self.commissionAndFeesCurrency = Self.nonEmpty(commissionAndFeesCurrency)
        self.marginCurrency = Self.nonEmpty(marginCurrency)
        self.initMarginBeforeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(initMarginBeforeOutsideRTH)
        self.maintMarginBeforeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(maintMarginBeforeOutsideRTH)
        self.equityWithLoanBeforeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(equityWithLoanBeforeOutsideRTH)
        self.initMarginChangeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(initMarginChangeOutsideRTH)
        self.maintMarginChangeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(maintMarginChangeOutsideRTH)
        self.equityWithLoanChangeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(equityWithLoanChangeOutsideRTH)
        self.initMarginAfterOutsideRTH = IBWireSentinels.normalizeOptionalDouble(initMarginAfterOutsideRTH)
        self.maintMarginAfterOutsideRTH = IBWireSentinels.normalizeOptionalDouble(maintMarginAfterOutsideRTH)
        self.equityWithLoanAfterOutsideRTH = IBWireSentinels.normalizeOptionalDouble(equityWithLoanAfterOutsideRTH)
        self.suggestedSize = suggestedSize
        self.rejectReason = Self.nonEmpty(rejectReason)
        self.orderAllocations = orderAllocations
        self.warningText = Self.nonEmpty(warningText)
        self.completedTime = Self.nonEmpty(completedTime)
        self.completedStatus = Self.nonEmpty(completedStatus)
    }

    /// True when the second step of IB's two-step what-if preview has populated margin figures (`ANSWERS.md`, `GATEWAY-FACTS.md` §Previews).
    public var hasMarginFigures: Bool {
        initMarginAfter != nil || maintMarginAfter != nil || initMarginChange != nil || maintMarginChange != nil
    }

    /// True when any of the 9 OutsideRTH margin fields carries a finite value.
    public var hasOutsideRTHMarginFigures: Bool {
        initMarginBeforeOutsideRTH != nil
            || maintMarginBeforeOutsideRTH != nil
            || equityWithLoanBeforeOutsideRTH != nil
            || initMarginChangeOutsideRTH != nil
            || maintMarginChangeOutsideRTH != nil
            || equityWithLoanChangeOutsideRTH != nil
            || initMarginAfterOutsideRTH != nil
            || maintMarginAfterOutsideRTH != nil
            || equityWithLoanAfterOutsideRTH != nil
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, status)
        writer.writeDouble(fieldNumber: 2, initMarginBefore)
        writer.writeDouble(fieldNumber: 3, maintMarginBefore)
        writer.writeDouble(fieldNumber: 4, equityWithLoanBefore)
        writer.writeDouble(fieldNumber: 5, initMarginChange)
        writer.writeDouble(fieldNumber: 6, maintMarginChange)
        writer.writeDouble(fieldNumber: 7, equityWithLoanChange)
        writer.writeDouble(fieldNumber: 8, initMarginAfter)
        writer.writeDouble(fieldNumber: 9, maintMarginAfter)
        writer.writeDouble(fieldNumber: 10, equityWithLoanAfter)
        writer.writeDouble(fieldNumber: 11, commissionAndFees)
        writer.writeDouble(fieldNumber: 12, minCommissionAndFees)
        writer.writeDouble(fieldNumber: 13, maxCommissionAndFees)
        writer.writeNonEmptyString(fieldNumber: 14, commissionAndFeesCurrency)
        writer.writeNonEmptyString(fieldNumber: 15, marginCurrency)
        writer.writeDouble(fieldNumber: 16, initMarginBeforeOutsideRTH)
        writer.writeDouble(fieldNumber: 17, maintMarginBeforeOutsideRTH)
        writer.writeDouble(fieldNumber: 18, equityWithLoanBeforeOutsideRTH)
        writer.writeDouble(fieldNumber: 19, initMarginChangeOutsideRTH)
        writer.writeDouble(fieldNumber: 20, maintMarginChangeOutsideRTH)
        writer.writeDouble(fieldNumber: 21, equityWithLoanChangeOutsideRTH)
        writer.writeDouble(fieldNumber: 22, initMarginAfterOutsideRTH)
        writer.writeDouble(fieldNumber: 23, maintMarginAfterOutsideRTH)
        writer.writeDouble(fieldNumber: 24, equityWithLoanAfterOutsideRTH)
        writer.writeNonEmptyString(fieldNumber: 25, suggestedSize.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 26, rejectReason)
        for alloc in orderAllocations {
            writer.writeNestedMessage(fieldNumber: 27) { alloc.encodeProto(into: &$0) }
        }
        writer.writeNonEmptyString(fieldNumber: 28, warningText)
        writer.writeNonEmptyString(fieldNumber: 29, completedTime)
        writer.writeNonEmptyString(fieldNumber: 30, completedStatus)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireOrderState {
        var s = IBWireOrderState()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): s.status = nonEmpty(try reader.readString())
            case (2, .fixed64): s.initMarginBefore = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (3, .fixed64): s.maintMarginBefore = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (4, .fixed64): s.equityWithLoanBefore = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (5, .fixed64): s.initMarginChange = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (6, .fixed64): s.maintMarginChange = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (7, .fixed64): s.equityWithLoanChange = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (8, .fixed64): s.initMarginAfter = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (9, .fixed64): s.maintMarginAfter = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (10, .fixed64): s.equityWithLoanAfter = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (11, .fixed64): s.commissionAndFees = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (12, .fixed64): s.minCommissionAndFees = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (13, .fixed64): s.maxCommissionAndFees = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (14, .lengthDelimited): s.commissionAndFeesCurrency = nonEmpty(try reader.readString())
            case (15, .lengthDelimited): s.marginCurrency = nonEmpty(try reader.readString())
            case (16, .fixed64): s.initMarginBeforeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (17, .fixed64): s.maintMarginBeforeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (18, .fixed64): s.equityWithLoanBeforeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (19, .fixed64): s.initMarginChangeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (20, .fixed64): s.maintMarginChangeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (21, .fixed64): s.equityWithLoanChangeOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (22, .fixed64): s.initMarginAfterOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (23, .fixed64): s.maintMarginAfterOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (24, .fixed64): s.equityWithLoanAfterOutsideRTH = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (25, .lengthDelimited): s.suggestedSize = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (26, .lengthDelimited): s.rejectReason = nonEmpty(try reader.readString())
            case (27, .lengthDelimited):
                var sub = try reader.readSubmessage()
                s.orderAllocations.append(try IBWireOrderAllocation.decodeProto(from: &sub))
            case (28, .lengthDelimited): s.warningText = nonEmpty(try reader.readString())
            case (29, .lengthDelimited): s.completedTime = nonEmpty(try reader.readString())
            case (30, .lengthDelimited): s.completedStatus = nonEmpty(try reader.readString())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return s
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}

/// Execution filter (`ExecutionFilter`, tags `1..9`; `lastNDays` & `specificDates` require `sv >= 200`).
public struct IBWireExecutionFilter: Sendable, Equatable, Hashable {
    public var clientId: Int32?
    public var acctCode: String?
    public var time: String?
    public var symbol: String?
    public var secType: String?
    public var exchange: String?
    public var side: String?
    public var lastNDays: Int32?
    public var specificDates: [Int32]

    public init(
        clientId: Int32? = nil,
        acctCode: String? = nil,
        time: String? = nil,
        symbol: String? = nil,
        secType: String? = nil,
        exchange: String? = nil,
        side: String? = nil,
        lastNDays: Int32? = nil,
        specificDates: [Int32] = []
    ) {
        self.clientId = IBWireSentinels.normalizeOptionalInt32(clientId)
        self.acctCode = (acctCode?.isEmpty == true) ? nil : acctCode
        self.time = (time?.isEmpty == true) ? nil : time
        self.symbol = (symbol?.isEmpty == true) ? nil : symbol
        self.secType = (secType?.isEmpty == true) ? nil : secType
        self.exchange = (exchange?.isEmpty == true) ? nil : exchange
        self.side = (side?.isEmpty == true) ? nil : side
        self.lastNDays = IBWireSentinels.normalizeOptionalInt32(lastNDays)
        self.specificDates = specificDates
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, clientId)
        writer.writeNonEmptyString(fieldNumber: 2, acctCode)
        writer.writeNonEmptyString(fieldNumber: 3, time)
        writer.writeNonEmptyString(fieldNumber: 4, symbol)
        writer.writeNonEmptyString(fieldNumber: 5, secType)
        writer.writeNonEmptyString(fieldNumber: 6, exchange)
        writer.writeNonEmptyString(fieldNumber: 7, side)
        writer.writeInt32(fieldNumber: 8, lastNDays)
        writer.writePackedInt32(fieldNumber: 9, specificDates)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireExecutionFilter {
        var filter = IBWireExecutionFilter()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): filter.clientId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (2, .lengthDelimited):
                let s = try reader.readString()
                filter.acctCode = s.isEmpty ? nil : s
            case (3, .lengthDelimited):
                let s = try reader.readString()
                filter.time = s.isEmpty ? nil : s
            case (4, .lengthDelimited):
                let s = try reader.readString()
                filter.symbol = s.isEmpty ? nil : s
            case (5, .lengthDelimited):
                let s = try reader.readString()
                filter.secType = s.isEmpty ? nil : s
            case (6, .lengthDelimited):
                let s = try reader.readString()
                filter.exchange = s.isEmpty ? nil : s
            case (7, .lengthDelimited):
                let s = try reader.readString()
                filter.side = s.isEmpty ? nil : s
            case (8, .varint): filter.lastNDays = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (9, _): try reader.readRepeatedInt32(wireType: tag.wireType, into: &filter.specificDates)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return filter
    }
}

/// Wire trade execution record (`Execution`, tags `1..21`; `IB-INTERFACES.md` §2.2, `GATEWAY-FACTS.md` §Real orders).
public struct IBWireExecution: Sendable, Equatable, Hashable {
    public var orderId: Int32
    public var execId: String
    public var time: String
    public var acctNumber: String
    public var exchange: String
    public var side: String
    public var shares: Decimal?
    public var price: Double
    public var permId: Int64
    public var clientId: Int32
    public var isLiquidation: Bool
    public var cumQty: Decimal?
    public var avgPrice: Double
    public var orderRef: String?
    public var evRule: String?
    public var evMultiplier: Double?
    public var modelCode: String?
    public var lastLiquidity: Int32?
    public var isPriceRevisionPending: Bool
    public var submitter: String?
    public var optExerciseOrLapseType: Int32?

    public init(
        orderId: Int32,
        execId: String,
        time: String,
        acctNumber: String,
        exchange: String,
        side: String,
        shares: Decimal?,
        price: Double,
        permId: Int64 = 0,
        clientId: Int32 = 0,
        isLiquidation: Bool = false,
        cumQty: Decimal? = nil,
        avgPrice: Double = 0,
        orderRef: String? = nil,
        evRule: String? = nil,
        evMultiplier: Double? = nil,
        modelCode: String? = nil,
        lastLiquidity: Int32? = nil,
        isPriceRevisionPending: Bool = false,
        submitter: String? = nil,
        optExerciseOrLapseType: Int32? = nil
    ) {
        self.orderId = orderId
        self.execId = execId
        self.time = time
        self.acctNumber = acctNumber
        self.exchange = exchange
        self.side = side
        self.shares = shares
        self.price = price
        self.permId = permId
        self.clientId = clientId
        self.isLiquidation = isLiquidation
        self.cumQty = cumQty
        self.avgPrice = avgPrice
        self.orderRef = (orderRef?.isEmpty == true) ? nil : orderRef
        self.evRule = (evRule?.isEmpty == true) ? nil : evRule
        self.evMultiplier = IBWireSentinels.normalizeOptionalDouble(evMultiplier)
        self.modelCode = (modelCode?.isEmpty == true) ? nil : modelCode
        self.lastLiquidity = IBWireSentinels.normalizeOptionalInt32(lastLiquidity)
        self.isPriceRevisionPending = isPriceRevisionPending
        self.submitter = (submitter?.isEmpty == true) ? nil : submitter
        self.optExerciseOrLapseType = IBWireSentinels.normalizeOptionalInt32(optExerciseOrLapseType)
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
        writer.writeNonEmptyString(fieldNumber: 2, execId)
        writer.writeNonEmptyString(fieldNumber: 3, time)
        writer.writeNonEmptyString(fieldNumber: 4, acctNumber)
        writer.writeNonEmptyString(fieldNumber: 5, exchange)
        writer.writeNonEmptyString(fieldNumber: 6, side)
        writer.writeNonEmptyString(fieldNumber: 7, shares.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 8, price)
        writer.writeInt64(fieldNumber: 9, permId)
        writer.writeInt32(fieldNumber: 10, clientId)
        writer.writeTrueBool(fieldNumber: 11, isLiquidation)
        writer.writeNonEmptyString(fieldNumber: 12, cumQty.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 13, avgPrice)
        writer.writeNonEmptyString(fieldNumber: 14, orderRef)
        writer.writeNonEmptyString(fieldNumber: 15, evRule)
        writer.writeDouble(fieldNumber: 16, evMultiplier)
        writer.writeNonEmptyString(fieldNumber: 17, modelCode)
        writer.writeInt32(fieldNumber: 18, lastLiquidity)
        writer.writeTrueBool(fieldNumber: 19, isPriceRevisionPending)
        writer.writeNonEmptyString(fieldNumber: 20, submitter)
        writer.writeInt32(fieldNumber: 21, optExerciseOrLapseType)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireExecution {
        var ex = IBWireExecution(orderId: 0, execId: "", time: "", acctNumber: "", exchange: "", side: "", shares: nil, price: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ex.orderId = try reader.readInt32()
            case (2, .lengthDelimited): ex.execId = try reader.readString()
            case (3, .lengthDelimited): ex.time = try reader.readString()
            case (4, .lengthDelimited): ex.acctNumber = try reader.readString()
            case (5, .lengthDelimited): ex.exchange = try reader.readString()
            case (6, .lengthDelimited): ex.side = try reader.readString()
            case (7, .lengthDelimited): ex.shares = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (8, .fixed64): ex.price = try reader.readDouble()
            case (9, .varint): ex.permId = try reader.readInt64()
            case (10, .varint): ex.clientId = try reader.readInt32()
            case (11, .varint): ex.isLiquidation = try reader.readBool()
            case (12, .lengthDelimited): ex.cumQty = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (13, .fixed64): ex.avgPrice = try reader.readDouble()
            case (14, .lengthDelimited):
                let s = try reader.readString()
                ex.orderRef = s.isEmpty ? nil : s
            case (15, .lengthDelimited):
                let s = try reader.readString()
                ex.evRule = s.isEmpty ? nil : s
            case (16, .fixed64): ex.evMultiplier = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (17, .lengthDelimited):
                let s = try reader.readString()
                ex.modelCode = s.isEmpty ? nil : s
            case (18, .varint): ex.lastLiquidity = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (19, .varint): ex.isPriceRevisionPending = try reader.readBool()
            case (20, .lengthDelimited):
                let s = try reader.readString()
                ex.submitter = s.isEmpty ? nil : s
            case (21, .varint): ex.optExerciseOrLapseType = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ex
    }
}

/// Wire commission and fees report (`CommissionAndFeesReport`, tags `1..6`; `DBL_MAX` `realizedPNL` on opening fills normalized to `nil`).
public struct IBWireCommissionReport: Sendable, Equatable, Hashable {
    public var execId: String
    public var commissionAndFees: Double
    public var currency: String
    public var realizedPNL: Double?
    public var bondYield: Double?
    public var yieldRedemptionDate: String?

    public init(
        execId: String,
        commissionAndFees: Double,
        currency: String = "USD",
        realizedPNL: Double? = nil,
        bondYield: Double? = nil,
        yieldRedemptionDate: String? = nil
    ) {
        self.execId = execId
        self.commissionAndFees = commissionAndFees
        self.currency = currency
        self.realizedPNL = IBWireSentinels.normalizeOptionalDouble(realizedPNL)
        self.bondYield = IBWireSentinels.normalizeOptionalDouble(bondYield)
        let trimmedDate = (yieldRedemptionDate == "0" || yieldRedemptionDate?.isEmpty == true) ? nil : yieldRedemptionDate
        self.yieldRedemptionDate = trimmedDate
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNonEmptyString(fieldNumber: 1, execId)
        writer.writeDouble(fieldNumber: 2, commissionAndFees)
        writer.writeNonEmptyString(fieldNumber: 3, currency)
        writer.writeDouble(fieldNumber: 4, realizedPNL)
        writer.writeDouble(fieldNumber: 5, bondYield)
        writer.writeNonEmptyString(fieldNumber: 6, yieldRedemptionDate)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBWireCommissionReport {
        var rep = IBWireCommissionReport(execId: "", commissionAndFees: 0, currency: "")
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited): rep.execId = try reader.readString()
            case (2, .fixed64): rep.commissionAndFees = try reader.readDouble()
            case (3, .lengthDelimited): rep.currency = try reader.readString()
            case (4, .fixed64): rep.realizedPNL = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (5, .fixed64): rep.bondYield = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (6, .lengthDelimited):
                let d = try reader.readString()
                rep.yieldRedemptionDate = (d.isEmpty || d == "0") ? nil : d
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return rep
    }
}

// MARK: - Outgoing Order & Execution Requests

/// `PLACE_ORDER` (`OUT 3`, Protobuf from `sv 203`).
public struct IBPlaceOrderRequest: Sendable, Equatable, Hashable {
    public var orderId: Int32
    public var contract: IBWireContract
    public var order: IBWireOrder
    public var attachedOrders: IBWireAttachedOrders?

    public init(
        orderId: Int32,
        contract: IBWireContract,
        order: IBWireOrder,
        attachedOrders: IBWireAttachedOrders? = nil
    ) {
        self.orderId = orderId
        self.contract = contract
        self.order = order
        self.attachedOrders = attachedOrders
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 3) { order.encodeProto(into: &$0) }
        if let attachedOrders {
            writer.writeNestedMessage(fieldNumber: 4, omitIfEmpty: true) { attachedOrders.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBPlaceOrderRequest {
        var orderId: Int32 = 0
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        var order = IBWireOrder(action: "", orderType: "", tif: nil, transmit: nil)
        var attached: IBWireAttachedOrders?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): orderId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                order = try IBWireOrder.decodeProto(from: &sub)
            case (4, .lengthDelimited):
                var sub = try reader.readSubmessage()
                attached = try IBWireAttachedOrders.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBPlaceOrderRequest(orderId: orderId, contract: contract, order: order, attachedOrders: attached)
    }

    /// Encodes `PLACE_ORDER` in classic field order (`sv >= 176..202`, no leading `version` since `sv >= 145`).
    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt32(orderId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: true)
        try writer.writeString(contract.secIdType ?? "")
        try writer.writeString(contract.secId ?? "")
        try writer.writeString(order.action)
        writer.writeDecimal(order.totalQuantity)
        try writer.writeString(order.orderType)
        writer.writeOptionalDouble(order.lmtPrice)
        writer.writeOptionalDouble(order.auxPrice)
        try writer.writeString(order.tif ?? "")
        try writer.writeString(order.ocaGroup ?? "")
        try writer.writeString(order.account ?? "")
        try writer.writeString("") // openClose
        writer.writeInt(0) // origin = CUSTOMER
        try writer.writeString(order.orderRef ?? "")
        writer.writeBool(order.transmit ?? true)
        writer.writeInt32(order.parentId ?? 0)
        writer.writeBool(order.blockOrder ?? false)
        writer.writeBool(order.sweepToFill ?? false)
        writer.writeInt32(order.displaySize ?? 0)
        writer.writeInt32(order.triggerMethod ?? 0)
        writer.writeBool(order.outsideRth ?? false)
        writer.writeBool(order.hidden ?? false)

        if contract.secType == "BAG" {
            writer.writeInt(contract.comboLegs.count)
            for leg in contract.comboLegs {
                writer.writeInt32(leg.conId)
                writer.writeInt32(leg.ratio)
                try writer.writeString(leg.action)
                try writer.writeString(leg.exchange)
                writer.writeInt32(leg.openClose ?? 0)
                writer.writeInt32(leg.shortSalesSlot ?? 0)
                try writer.writeString(leg.designatedLocation ?? "")
                writer.writeInt32(leg.exemptCode ?? -1)
            }
            let hasPerLegPrice = contract.comboLegs.contains { $0.perLegPrice != nil }
            if hasPerLegPrice {
                writer.writeInt(contract.comboLegs.count)
                for leg in contract.comboLegs {
                    writer.writeOptionalDouble(leg.perLegPrice)
                }
            } else {
                writer.writeInt(0)
            }
            let sortedRouting = order.smartComboRoutingParams.keys.sorted()
            writer.writeInt(sortedRouting.count)
            for key in sortedRouting {
                try writer.writeString(key)
                try writer.writeString(order.smartComboRoutingParams[key] ?? "")
            }
        }

        try writer.writeString("") // deprecated sharesAllocation
        writer.writeOptionalDouble(order.discretionaryAmt)
        try writer.writeString(order.goodAfterTime ?? "")
        try writer.writeString(order.goodTillDate ?? "")
        try writer.writeString("") // faGroup
        try writer.writeString("") // faMethod
        try writer.writeString("") // faPercentage
        if serverVersion < .faProfileDesupport {
            try writer.writeString("")
        }
        try writer.writeString("") // modelCode
        writer.writeInt(0) // shortSaleSlot
        try writer.writeString("") // designatedLocation
        writer.writeInt(-1) // exemptCode
        writer.writeInt32(order.ocaType ?? 0)
        try writer.writeString("") // rule80A
        try writer.writeString("") // settlingFirm
        writer.writeBool(order.allOrNone ?? false)
        writer.writeOptionalInt32(order.minQty)
        writer.writeOptionalDouble(order.percentOffset)
        writer.writeBool(false) // deprecated eTradeOnly
        writer.writeBool(false) // deprecated firmQuoteOnly
        writer.writeOptionalDouble(nil) // deprecated nbboPriceCap
        writer.writeOptionalInt32(nil) // auctionStrategy
        writer.writeOptionalDouble(nil) // startingPrice
        writer.writeOptionalDouble(nil) // stockRefPrice
        writer.writeOptionalDouble(nil) // delta
        writer.writeOptionalDouble(nil) // stockRangeLower
        writer.writeOptionalDouble(nil) // stockRangeUpper
        writer.writeBool(false) // overridePercentageConstraints
        writer.writeOptionalDouble(nil) // volatility
        writer.writeOptionalInt32(nil) // volatilityType
        try writer.writeString("") // deltaNeutralOrderType
        writer.writeOptionalDouble(nil) // deltaNeutralAuxPrice
        writer.writeBool(false) // continuousUpdate
        writer.writeOptionalInt32(nil) // referencePriceType
        writer.writeOptionalDouble(order.trailStopPrice)
        writer.writeOptionalDouble(order.trailingPercent)
        writer.writeOptionalInt32(nil) // scaleInitLevelSize
        writer.writeOptionalInt32(nil) // scaleSubsLevelSize
        writer.writeOptionalDouble(nil) // scalePriceIncrement
        try writer.writeString("") // scaleTable
        try writer.writeString(order.activeStartTime ?? "")
        try writer.writeString(order.activeStopTime ?? "")
        try writer.writeString("") // hedgeType
        writer.writeBool(false) // optOutSmartRouting
        try writer.writeString("") // clearingAccount
        try writer.writeString("") // clearingIntent
        writer.writeBool(order.notHeld ?? false)

        if let dn = contract.deltaNeutralContract {
            writer.writeBool(true)
            writer.writeInt32(dn.conId)
            try writer.writeDouble(dn.delta)
            try writer.writeDouble(dn.price)
        } else {
            writer.writeBool(false)
        }

        try writer.writeString(order.algoStrategy ?? "")
        if let strat = order.algoStrategy, !strat.isEmpty {
            let sortedAlgo = order.algoParams.keys.sorted()
            writer.writeInt(sortedAlgo.count)
            for key in sortedAlgo {
                try writer.writeString(key)
                try writer.writeString(order.algoParams[key] ?? "")
            }
        }
        try writer.writeString(order.algoId ?? "")
        writer.writeBool(order.whatIf ?? false)
        try writer.writeTagValues(order.orderMiscOptions.keys.sorted().map { ($0, order.orderMiscOptions[$0] ?? "") })
        writer.writeBool(false) // solicited
        writer.writeBool(false) // randomizeSize
        writer.writeBool(false) // randomizePrice

        writer.writeInt(order.conditions.count)
        if !order.conditions.isEmpty {
            for cond in order.conditions {
                try cond.encodeClassic(into: &writer)
            }
            writer.writeBool(order.conditionsIgnoreRth ?? false)
            writer.writeBool(order.conditionsCancelOrder ?? false)
        }

        try writer.writeString(order.adjustedOrderType ?? "")
        writer.writeOptionalDouble(order.triggerPrice)
        writer.writeOptionalDouble(order.lmtPriceOffset)
        writer.writeOptionalDouble(order.adjustedStopPrice)
        writer.writeOptionalDouble(order.adjustedStopLimitPrice)
        writer.writeOptionalDouble(order.adjustedTrailingAmount)
        writer.writeInt32(order.adjustableTrailingUnit ?? 0)
        try writer.writeString("") // extOperator
        try writer.writeString(order.softDollarTier?.name ?? "")
        try writer.writeString(order.softDollarTier?.value ?? "")
        writer.writeOptionalDouble(order.cashQty) // cashQty
        try writer.writeString("") // mifid2DecisionMaker
        try writer.writeString("") // mifid2DecisionAlgo
        try writer.writeString("") // mifid2ExecutionTrader
        try writer.writeString("") // mifid2ExecutionAlgo
        writer.writeBool(false) // dontUseAutoPriceForHedge
        writer.writeBool(false) // isOmsContainer
        writer.writeBool(false) // discretionaryUpToLimitPrice
        try writer.writeString("") // usePriceMgmtAlgo
        writer.writeOptionalInt32(order.duration)
        writer.writeOptionalInt32(nil) // postToAts
        writer.writeBool(order.autoCancelParent ?? false)
        try writer.writeString(order.advancedErrorOverride ?? "")
        try writer.writeString("") // manualOrderTime
        writer.writeOptionalInt32(nil) // minTradeQty
        writer.writeOptionalInt32(nil) // minCompeteSize
        writer.writeOptionalDouble(nil) // competeAgainstBestOffset
        writer.writeOptionalDouble(nil) // midOffsetAtWhole
        writer.writeOptionalDouble(nil) // midOffsetAtHalf
        if serverVersion >= .customerAccount {
            try writer.writeString("")
        }
        if serverVersion >= .professionalCustomer {
            writer.writeBool(false)
        }
        if serverVersion >= .rfqFields && serverVersion < .undoRfqFields {
            try writer.writeString("")
            writer.writeOptionalInt32(nil)
        }
        if serverVersion >= .includeOvernight {
            writer.writeBool(order.includeOvernight ?? false)
        }
        if serverVersion >= .cmeTaggingFields {
            writer.writeOptionalInt32(nil)
        }
        if serverVersion >= .imbalanceOnly {
            writer.writeBool(order.imbalanceOnly ?? false)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBPlaceOrderRequest {
        let orderId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: true)
        contract.secIdType = try reader.readOptionalString()
        contract.secId = try reader.readOptionalString()

        var order = IBWireOrder(action: "", orderType: "", tif: nil, transmit: nil)
        order.action = try reader.readString()
        order.totalQuantity = try reader.readOptionalDecimal()
        order.orderType = try reader.readString()
        order.lmtPrice = try reader.readOptionalDouble()
        order.auxPrice = try reader.readOptionalDouble()
        order.tif = try reader.readOptionalString()
        order.ocaGroup = try reader.readOptionalString()
        order.account = try reader.readOptionalString()
        _ = try reader.readString() // openClose
        _ = try reader.readInt() // origin
        order.orderRef = try reader.readOptionalString()
        order.transmit = try reader.readBool()
        let parentId = try reader.readInt32()
        order.parentId = (parentId == 0) ? nil : parentId
        order.blockOrder = (try reader.readBool()) ? true : nil
        order.sweepToFill = (try reader.readBool()) ? true : nil
        let disp = try reader.readInt32()
        order.displaySize = (disp == 0) ? nil : disp
        let trig = try reader.readInt32()
        order.triggerMethod = (trig == 0) ? nil : trig
        order.outsideRth = (try reader.readBool()) ? true : nil
        order.hidden = (try reader.readBool()) ? true : nil

        if contract.secType == "BAG" {
            let legCount = try reader.readInt()
            if legCount > 0 {
                for _ in 0..<legCount {
                    let cId = try reader.readInt32()
                    let ratio = try reader.readInt32()
                    let act = try reader.readString()
                    let exch = try reader.readString()
                    let oc = try reader.readInt32()
                    let slot = try reader.readInt32()
                    let loc = try reader.readOptionalString()
                    let exempt = try reader.readInt32()
                    contract.comboLegs.append(
                        IBWireComboLeg(
                            conId: cId,
                            ratio: ratio,
                            action: act,
                            exchange: exch,
                            openClose: oc == 0 ? nil : oc,
                            shortSalesSlot: slot == 0 ? nil : slot,
                            designatedLocation: loc,
                            exemptCode: exempt == -1 ? nil : exempt
                        )
                    )
                }
            }
            let priceCount = try reader.readInt()
            if priceCount > 0 {
                for idx in 0..<priceCount {
                    let px = try reader.readOptionalDouble()
                    if idx < contract.comboLegs.count {
                        contract.comboLegs[idx].perLegPrice = px
                    }
                }
            }
            let routeCount = try reader.readInt()
            if routeCount > 0 {
                for _ in 0..<routeCount {
                    let k = try reader.readString()
                    let v = try reader.readString()
                    order.smartComboRoutingParams[k] = v
                }
            }
        }

        _ = try reader.readString() // deprecated sharesAllocation
        order.discretionaryAmt = try reader.readOptionalDouble()
        order.goodAfterTime = try reader.readOptionalString()
        order.goodTillDate = try reader.readOptionalString()
        _ = try reader.readString() // faGroup
        _ = try reader.readString() // faMethod
        _ = try reader.readString() // faPercentage
        if serverVersion < .faProfileDesupport {
            _ = try reader.readString()
        }
        _ = try reader.readString() // modelCode
        _ = try reader.readInt() // shortSaleSlot
        _ = try reader.readString() // designatedLocation
        _ = try reader.readInt() // exemptCode
        let ocaType = try reader.readInt32()
        order.ocaType = (ocaType == 0) ? nil : ocaType
        _ = try reader.readString() // rule80A
        _ = try reader.readString() // settlingFirm
        order.allOrNone = (try reader.readBool()) ? true : nil
        order.minQty = try reader.readOptionalInt32()
        order.percentOffset = try reader.readOptionalDouble()
        _ = try reader.readBool() // eTradeOnly
        _ = try reader.readBool() // firmQuoteOnly
        _ = try reader.readOptionalDouble() // nbboPriceCap
        _ = try reader.readOptionalInt32() // auctionStrategy
        _ = try reader.readOptionalDouble() // startingPrice
        _ = try reader.readOptionalDouble() // stockRefPrice
        _ = try reader.readOptionalDouble() // delta
        _ = try reader.readOptionalDouble() // stockRangeLower
        _ = try reader.readOptionalDouble() // stockRangeUpper
        _ = try reader.readBool() // overridePercentageConstraints
        _ = try reader.readOptionalDouble() // volatility
        _ = try reader.readOptionalInt32() // volatilityType
        let dnType = try reader.readString()
        _ = try reader.readOptionalDouble() // deltaNeutralAuxPrice
        if !dnType.isEmpty {
            _ = try reader.readInt32()
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readBool()
            _ = try reader.readInt()
            _ = try reader.readString()
        }
        _ = try reader.readBool() // continuousUpdate
        _ = try reader.readOptionalInt32() // referencePriceType
        order.trailStopPrice = try reader.readOptionalDouble()
        order.trailingPercent = try reader.readOptionalDouble()
        _ = try reader.readOptionalInt32() // scaleInitLevelSize
        _ = try reader.readOptionalInt32() // scaleSubsLevelSize
        let scaleInc = try reader.readOptionalDouble()
        if let scaleInc, scaleInc > 0 {
            _ = try reader.readOptionalDouble()
            _ = try reader.readOptionalInt32()
            _ = try reader.readOptionalDouble()
            _ = try reader.readBool()
            _ = try reader.readOptionalInt32()
            _ = try reader.readOptionalInt32()
            _ = try reader.readBool()
        }
        _ = try reader.readString() // scaleTable
        order.activeStartTime = try reader.readOptionalString()
        order.activeStopTime = try reader.readOptionalString()
        let hedgeType = try reader.readString()
        if !hedgeType.isEmpty {
            _ = try reader.readString()
        }
        _ = try reader.readBool() // optOutSmartRouting
        _ = try reader.readString() // clearingAccount
        _ = try reader.readString() // clearingIntent
        order.notHeld = (try reader.readBool()) ? true : nil
        if try reader.readBool() {
            contract.deltaNeutralContract = IBWireDeltaNeutralContract(
                conId: try reader.readInt32(),
                delta: try reader.readDouble(),
                price: try reader.readDouble()
            )
        }
        order.algoStrategy = try reader.readOptionalString()
        if let strat = order.algoStrategy, !strat.isEmpty {
            let count = try reader.readInt()
            if count > 0 {
                for _ in 0..<count {
                    let k = try reader.readString()
                    let v = try reader.readString()
                    order.algoParams[k] = v
                }
            }
        }
        order.algoId = try reader.readOptionalString()
        order.whatIf = (try reader.readBool()) ? true : nil
        for pair in try reader.readTagValues() {
            order.orderMiscOptions[pair.key] = pair.value
        }
        _ = try reader.readBool() // solicited
        _ = try reader.readBool() // randomizeSize
        _ = try reader.readBool() // randomizePrice

        let condCount = try reader.readInt()
        if condCount > 0 {
            for _ in 0..<condCount {
                order.conditions.append(try IBWireOrderCondition.decodeClassic(from: &reader))
            }
            order.conditionsIgnoreRth = (try reader.readBool()) ? true : nil
            order.conditionsCancelOrder = (try reader.readBool()) ? true : nil
        }

        order.adjustedOrderType = try reader.readOptionalString()
        order.triggerPrice = try reader.readOptionalDouble()
        order.lmtPriceOffset = try reader.readOptionalDouble()
        order.adjustedStopPrice = try reader.readOptionalDouble()
        order.adjustedStopLimitPrice = try reader.readOptionalDouble()
        order.adjustedTrailingAmount = try reader.readOptionalDouble()
        let adjUnit = try reader.readInt32()
        order.adjustableTrailingUnit = (adjUnit == 0 && order.adjustedOrderType == nil) ? nil : adjUnit
        _ = try reader.readString() // extOperator
        let sdName = try reader.readOptionalString()
        let sdVal = try reader.readOptionalString()
        if sdName != nil || sdVal != nil {
            order.softDollarTier = IBWireSoftDollarTier(name: sdName, value: sdVal)
        }
        order.cashQty = try reader.readOptionalDouble() // cashQty
        _ = try reader.readString()
        _ = try reader.readString()
        _ = try reader.readString()
        _ = try reader.readString()
        _ = try reader.readBool()
        _ = try reader.readBool()
        _ = try reader.readBool()
        _ = try reader.readString()
        order.duration = try reader.readOptionalInt32()
        _ = try reader.readOptionalInt32()
        order.autoCancelParent = (try reader.readBool()) ? true : nil
        order.advancedErrorOverride = try reader.readOptionalString()
        _ = try reader.readString()
        _ = try reader.readOptionalInt32()
        _ = try reader.readOptionalInt32()
        _ = try reader.readOptionalDouble()
        _ = try reader.readOptionalDouble()
        _ = try reader.readOptionalDouble()
        if serverVersion >= .customerAccount, reader.hasMore {
            _ = try reader.readString()
        }
        if serverVersion >= .professionalCustomer, reader.hasMore {
            _ = try reader.readBool()
        }
        if serverVersion >= .rfqFields && serverVersion < .undoRfqFields, reader.hasMore {
            _ = try reader.readString()
            _ = try reader.readOptionalInt32()
        }
        if serverVersion >= .includeOvernight, reader.hasMore {
            order.includeOvernight = (try reader.readBool()) ? true : nil
        }
        if serverVersion >= .cmeTaggingFields, reader.hasMore {
            _ = try reader.readOptionalInt32()
        }
        if serverVersion >= .imbalanceOnly, reader.hasMore {
            order.imbalanceOnly = (try reader.readBool()) ? true : nil
        }
        return IBPlaceOrderRequest(orderId: orderId, contract: contract, order: order)
    }
}

/// `CANCEL_ORDER` (`OUT 4`, Protobuf from `sv 203`).
public struct IBCancelOrderRequest: Sendable, Equatable, Hashable {
    public var orderId: Int32
    public var orderCancel: IBWireOrderCancel?

    public init(orderId: Int32, orderCancel: IBWireOrderCancel? = nil) {
        self.orderId = orderId
        self.orderCancel = (orderCancel?.isEmpty == true) ? nil : orderCancel
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
        if let orderCancel, !orderCancel.isEmpty {
            writer.writeNestedMessage(fieldNumber: 2) { orderCancel.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCancelOrderRequest {
        var orderId: Int32 = 0
        var cancel: IBWireOrderCancel?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): orderId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                let parsed = try IBWireOrderCancel.decodeProto(from: &sub)
                cancel = parsed.isEmpty ? nil : parsed
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCancelOrderRequest(orderId: orderId, orderCancel: cancel)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        if serverVersion < .cmeTaggingFields {
            writer.writeInt(1) // VERSION = 1
        }
        writer.writeInt32(orderId)
        try writer.writeString(orderCancel?.manualOrderCancelTime ?? "")
        if serverVersion >= .rfqFields && serverVersion < .undoRfqFields {
            try writer.writeString("")
            try writer.writeString("")
            writer.writeOptionalInt32(nil)
        }
        if serverVersion >= .cmeTaggingFields {
            try writer.writeString(orderCancel?.extOperator ?? "")
            writer.writeOptionalInt32(orderCancel?.manualOrderIndicator)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBCancelOrderRequest {
        if serverVersion < .cmeTaggingFields {
            _ = try reader.readInt()
        }
        let orderId = try reader.readInt32()
        let cancelTime = reader.hasMore ? try reader.readOptionalString() : nil
        if serverVersion >= .rfqFields && serverVersion < .undoRfqFields, reader.hasMore {
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readOptionalInt32()
        }
        var extOp: String?
        var manualInd: Int32?
        if serverVersion >= .cmeTaggingFields, reader.hasMore {
            extOp = try reader.readOptionalString()
            manualInd = reader.hasMore ? try reader.readOptionalInt32() : nil
        }
        let cancel = IBWireOrderCancel(manualOrderCancelTime: cancelTime, extOperator: extOp, manualOrderIndicator: manualInd)
        return IBCancelOrderRequest(orderId: orderId, orderCancel: cancel.isEmpty ? nil : cancel)
    }
}

/// `REQ_AUTO_OPEN_ORDERS` (`OUT 15`, Protobuf from `sv 204`).
public struct IBAutoOpenOrdersRequest: Sendable, Equatable, Hashable {
    public var autoBind: Bool

    public init(autoBind: Bool) {
        self.autoBind = autoBind
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeTrueBool(fieldNumber: 1, autoBind)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBAutoOpenOrdersRequest {
        var autoBind = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): autoBind = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBAutoOpenOrdersRequest(autoBind: autoBind)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeBool(autoBind)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBAutoOpenOrdersRequest {
        _ = try reader.readInt()
        return IBAutoOpenOrdersRequest(autoBind: try reader.readBool())
    }
}

/// `REQ_COMPLETED_ORDERS` (`OUT 99`, Protobuf from `sv 204`).
public struct IBCompletedOrdersRequest: Sendable, Equatable, Hashable {
    public var apiOnly: Bool

    public init(apiOnly: Bool = false) {
        self.apiOnly = apiOnly
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeTrueBool(fieldNumber: 1, apiOnly)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCompletedOrdersRequest {
        var apiOnly = false
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): apiOnly = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCompletedOrdersRequest(apiOnly: apiOnly)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeBool(apiOnly)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCompletedOrdersRequest {
        IBCompletedOrdersRequest(apiOnly: try reader.readBool())
    }
}

/// `REQ_GLOBAL_CANCEL` (`OUT 58`, Protobuf from `sv 203`).
public struct IBGlobalCancelRequest: Sendable, Equatable, Hashable {
    public var orderCancel: IBWireOrderCancel?

    public init(orderCancel: IBWireOrderCancel? = nil) {
        self.orderCancel = (orderCancel?.isEmpty == true) ? nil : orderCancel
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        if let orderCancel, !orderCancel.isEmpty {
            writer.writeNestedMessage(fieldNumber: 1) { orderCancel.encodeProto(into: &$0) }
        }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBGlobalCancelRequest {
        var cancel: IBWireOrderCancel?
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                let parsed = try IBWireOrderCancel.decodeProto(from: &sub)
                cancel = parsed.isEmpty ? nil : parsed
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBGlobalCancelRequest(orderCancel: cancel)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        if serverVersion < .cmeTaggingFields {
            writer.writeInt(1) // VERSION = 1
        } else {
            try writer.writeString(orderCancel?.extOperator ?? "")
            writer.writeOptionalInt32(orderCancel?.manualOrderIndicator)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBGlobalCancelRequest {
        if serverVersion < .cmeTaggingFields {
            _ = try reader.readInt()
            return IBGlobalCancelRequest()
        }
        let extOp = reader.hasMore ? try reader.readOptionalString() : nil
        let ind = reader.hasMore ? try reader.readOptionalInt32() : nil
        let cancel = IBWireOrderCancel(extOperator: extOp, manualOrderIndicator: ind)
        return IBGlobalCancelRequest(orderCancel: cancel.isEmpty ? nil : cancel)
    }
}

/// `REQ_EXECUTIONS` (`OUT 7`, Protobuf from `sv 201`).
public struct IBExecutionRequest: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var filter: IBWireExecutionFilter

    public init(reqId: Int32, filter: IBWireExecutionFilter = IBWireExecutionFilter()) {
        self.reqId = reqId
        self.filter = filter
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { filter.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBExecutionRequest {
        var reqId: Int32 = 0
        var filter = IBWireExecutionFilter()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                filter = try IBWireExecutionFilter.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBExecutionRequest(reqId: reqId, filter: filter)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt(3) // VERSION = 3
        writer.writeInt32(reqId)
        writer.writeInt32(filter.clientId ?? 0)
        try writer.writeString(filter.acctCode ?? "")
        try writer.writeString(filter.time ?? "")
        try writer.writeString(filter.symbol ?? "")
        try writer.writeString(filter.secType ?? "")
        try writer.writeString(filter.exchange ?? "")
        try writer.writeString(filter.side ?? "")
        if serverVersion.supportsExecutionDaysFilter {
            writer.writeOptionalInt32(filter.lastNDays)
            writer.writeInt(filter.specificDates.count)
            for date in filter.specificDates {
                writer.writeInt32(date)
            }
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBExecutionRequest {
        _ = try reader.readInt() // VERSION = 3
        let reqId = try reader.readInt32()
        let clientIdRaw = try reader.readInt32()
        let acct = try reader.readOptionalString()
        let time = try reader.readOptionalString()
        let sym = try reader.readOptionalString()
        let sec = try reader.readOptionalString()
        let exch = try reader.readOptionalString()
        let side = try reader.readOptionalString()
        var lastNDays: Int32?
        var dates: [Int32] = []
        if serverVersion.supportsExecutionDaysFilter, reader.hasMore {
            lastNDays = try reader.readOptionalInt32()
            let count = try reader.readInt()
            if count > 0 {
                for _ in 0..<count {
                    dates.append(try reader.readInt32())
                }
            }
        }
        return IBExecutionRequest(
            reqId: reqId,
            filter: IBWireExecutionFilter(
                clientId: clientIdRaw == 0 ? nil : clientIdRaw,
                acctCode: acct,
                time: time,
                symbol: sym,
                secType: sec,
                exchange: exch,
                side: side,
                lastNDays: lastNDays,
                specificDates: dates
            )
        )
    }
}

/// `EXERCISE_OPTIONS` (`OUT 21`, Protobuf from `sv 211`; `1 = exercise`, `2 = lapse`).
public struct IBExerciseOptionsRequest: Sendable, Equatable, Hashable {
    public var orderId: Int32
    public var contract: IBWireContract
    public var exerciseAction: Int32
    public var exerciseQuantity: Int32
    public var account: String
    public var override: Bool
    public var manualOrderTime: String?
    public var customerAccount: String?
    public var professionalCustomer: Bool?

    public init(
        orderId: Int32,
        contract: IBWireContract,
        exerciseAction: Int32,
        exerciseQuantity: Int32,
        account: String,
        override: Bool = false,
        manualOrderTime: String? = nil,
        customerAccount: String? = nil,
        professionalCustomer: Bool? = nil
    ) {
        self.orderId = orderId
        self.contract = contract
        self.exerciseAction = exerciseAction
        self.exerciseQuantity = exerciseQuantity
        self.account = account
        self.override = override
        self.manualOrderTime = (manualOrderTime?.isEmpty == true) ? nil : manualOrderTime
        self.customerAccount = (customerAccount?.isEmpty == true) ? nil : customerAccount
        self.professionalCustomer = professionalCustomer
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeInt32(fieldNumber: 3, exerciseAction)
        writer.writeInt32(fieldNumber: 4, exerciseQuantity)
        writer.writeNonEmptyString(fieldNumber: 5, account)
        writer.writeTrueBool(fieldNumber: 6, override)
        writer.writeNonEmptyString(fieldNumber: 7, manualOrderTime)
        writer.writeNonEmptyString(fieldNumber: 8, customerAccount)
        writer.writeBool(fieldNumber: 9, professionalCustomer)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBExerciseOptionsRequest {
        var req = IBExerciseOptionsRequest(
            orderId: 0,
            contract: IBWireContract(symbol: "", secType: "", exchange: "", currency: ""),
            exerciseAction: 1,
            exerciseQuantity: 0,
            account: ""
        )
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): req.orderId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                req.contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .varint): req.exerciseAction = try reader.readInt32()
            case (4, .varint): req.exerciseQuantity = try reader.readInt32()
            case (5, .lengthDelimited): req.account = try reader.readString()
            case (6, .varint): req.override = try reader.readBool()
            case (7, .lengthDelimited):
                let s = try reader.readString()
                req.manualOrderTime = s.isEmpty ? nil : s
            case (8, .lengthDelimited):
                let s = try reader.readString()
                req.customerAccount = s.isEmpty ? nil : s
            case (9, .varint):
                req.professionalCustomer = try reader.readBool()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return req
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt(2) // VERSION = 2
        writer.writeInt32(orderId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: false)
        writer.writeInt32(exerciseAction)
        writer.writeInt32(exerciseQuantity)
        try writer.writeString(account)
        writer.writeBool(override)
        if serverVersion >= .manualOrderTimeExerciseOptions {
            try writer.writeString(manualOrderTime ?? "")
        }
        if serverVersion >= .customerAccount {
            try writer.writeString(customerAccount ?? "")
        }
        if serverVersion >= .professionalCustomer {
            writer.writeBool(professionalCustomer ?? false)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBExerciseOptionsRequest {
        _ = try reader.readInt() // VERSION = 2
        let orderId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: false)
        let action = try reader.readInt32()
        let qty = try reader.readInt32()
        let acct = try reader.readString()
        let ovrd = try reader.readBool()
        let manualTime = (serverVersion >= .manualOrderTimeExerciseOptions && reader.hasMore) ? try reader.readOptionalString() : nil
        let custAcct = (serverVersion >= .customerAccount && reader.hasMore) ? try reader.readOptionalString() : nil
        let profCust = (serverVersion >= .professionalCustomer && reader.hasMore) ? ((try reader.readBool()) ? true : nil) : nil
        return IBExerciseOptionsRequest(
            orderId: orderId,
            contract: contract,
            exerciseAction: action,
            exerciseQuantity: qty,
            account: acct,
            override: ovrd,
            manualOrderTime: manualTime,
            customerAccount: custAcct,
            professionalCustomer: profCust
        )
    }
}

// MARK: - Incoming Order & Execution Events

/// `ORDER_STATUS` (`IN 3`, tags `1..11`).
public struct IBOrderStatusEvent: Sendable, Equatable, Hashable {
    public var orderId: Int32
    public var status: String
    public var filled: Decimal?
    public var remaining: Decimal?
    public var avgFillPrice: Double?
    public var permId: Int64?
    public var parentId: Int32?
    public var lastFillPrice: Double?
    public var clientId: Int32?
    public var whyHeld: String?
    public var mktCapPrice: Double?

    public init(
        orderId: Int32,
        status: String,
        filled: Decimal?,
        remaining: Decimal?,
        avgFillPrice: Double? = nil,
        permId: Int64? = nil,
        parentId: Int32? = nil,
        lastFillPrice: Double? = nil,
        clientId: Int32? = nil,
        whyHeld: String? = nil,
        mktCapPrice: Double? = nil
    ) {
        self.orderId = orderId
        self.status = status
        self.filled = filled
        self.remaining = remaining
        self.avgFillPrice = IBWireSentinels.normalizeOptionalDouble(avgFillPrice)
        self.permId = (permId == 0) ? nil : IBWireSentinels.normalizeOptionalInt64(permId)
        self.parentId = (parentId == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(parentId)
        self.lastFillPrice = IBWireSentinels.normalizeOptionalDouble(lastFillPrice)
        self.clientId = IBWireSentinels.normalizeOptionalInt32(clientId)
        self.whyHeld = (whyHeld?.isEmpty == true) ? nil : whyHeld
        let cap = IBWireSentinels.normalizeOptionalDouble(mktCapPrice)
        self.mktCapPrice = (cap == 0) ? nil : cap
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
        writer.writeNonEmptyString(fieldNumber: 2, status)
        writer.writeNonEmptyString(fieldNumber: 3, filled.map(IBWireSentinels.formatDecimal))
        writer.writeNonEmptyString(fieldNumber: 4, remaining.map(IBWireSentinels.formatDecimal))
        writer.writeDouble(fieldNumber: 5, avgFillPrice)
        writer.writeInt64(fieldNumber: 6, permId)
        writer.writeInt32(fieldNumber: 7, parentId)
        writer.writeDouble(fieldNumber: 8, lastFillPrice)
        writer.writeInt32(fieldNumber: 9, clientId)
        writer.writeNonEmptyString(fieldNumber: 10, whyHeld)
        writer.writeDouble(fieldNumber: 11, mktCapPrice)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBOrderStatusEvent {
        var ev = IBOrderStatusEvent(orderId: 0, status: "", filled: nil, remaining: nil)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): ev.orderId = try reader.readInt32()
            case (2, .lengthDelimited): ev.status = try reader.readString()
            case (3, .lengthDelimited): ev.filled = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (4, .lengthDelimited): ev.remaining = IBWireSentinels.parseOptionalDecimal(try reader.readString())
            case (5, .fixed64): ev.avgFillPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (6, .varint):
                let p = try reader.readInt64()
                ev.permId = (p == 0) ? nil : IBWireSentinels.normalizeOptionalInt64(p)
            case (7, .varint):
                let p = try reader.readInt32()
                ev.parentId = (p == 0) ? nil : IBWireSentinels.normalizeOptionalInt32(p)
            case (8, .fixed64): ev.lastFillPrice = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
            case (9, .varint): ev.clientId = IBWireSentinels.normalizeOptionalInt32(try reader.readInt32())
            case (10, .lengthDelimited):
                let s = try reader.readString()
                ev.whyHeld = s.isEmpty ? nil : s
            case (11, .fixed64):
                let cap = IBWireSentinels.normalizeOptionalDouble(try reader.readDouble())
                ev.mktCapPrice = (cap == 0) ? nil : cap
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return ev
    }

    /// Encodes `ORDER_STATUS` in classic field order (`sv >= 176`, no leading `version` since `sv >= 131`).
    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt32(orderId)
        try writer.writeString(status)
        writer.writeDecimal(filled)
        writer.writeDecimal(remaining)
        writer.writeOptionalDouble(avgFillPrice)
        writer.writeInt64(permId ?? 0)
        writer.writeInt32(parentId ?? 0)
        writer.writeOptionalDouble(lastFillPrice)
        writer.writeInt32(clientId ?? 0)
        try writer.writeString(whyHeld ?? "")
        writer.writeOptionalDouble(mktCapPrice)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBOrderStatusEvent {
        let orderId = try reader.readInt32()
        let status = try reader.readString()
        let filled = try reader.readOptionalDecimal()
        let remaining = try reader.readOptionalDecimal()
        let avgPx = try reader.readOptionalDouble()
        let permId = try reader.readInt64()
        let parentId = try reader.readInt32()
        let lastPx = try reader.readOptionalDouble()
        let clientId = try reader.readInt32()
        let whyHeld = try reader.readOptionalString()
        let cap = reader.hasMore ? try reader.readOptionalDouble() : nil
        return IBOrderStatusEvent(
            orderId: orderId,
            status: status,
            filled: filled,
            remaining: remaining,
            avgFillPrice: avgPx,
            permId: permId == 0 ? nil : permId,
            parentId: parentId == 0 ? nil : parentId,
            lastFillPrice: lastPx,
            clientId: clientId,
            whyHeld: whyHeld,
            mktCapPrice: cap
        )
    }
}

/// `OPEN_ORDER` (`IN 5`, tags `1..4`).
public struct IBOpenOrderEvent: Sendable, Equatable, Hashable {
    public var orderId: Int32
    public var contract: IBWireContract
    public var order: IBWireOrder
    public var orderState: IBWireOrderState

    public init(
        orderId: Int32,
        contract: IBWireContract,
        order: IBWireOrder,
        orderState: IBWireOrderState
    ) {
        self.orderId = orderId
        self.contract = contract
        self.order = order
        self.orderState = orderState
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, orderId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 3) { order.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 4) { orderState.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBOpenOrderEvent {
        var orderId: Int32 = 0
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        var order = IBWireOrder(action: "", orderType: "", tif: nil, transmit: nil)
        var state = IBWireOrderState()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): orderId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                order = try IBWireOrder.decodeProto(from: &sub)
            case (4, .lengthDelimited):
                var sub = try reader.readSubmessage()
                state = try IBWireOrderState.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        if order.orderId == nil {
            order.orderId = orderId
        }
        return IBOpenOrderEvent(orderId: orderId, contract: contract, order: order, orderState: state)
    }

    /// Encodes `OPEN_ORDER` in classic field order (`sv >= 176`, no leading `version` since `sv >= 145`).
    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt32(orderId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: false)
        try writer.writeString(order.action)
        writer.writeDecimal(order.totalQuantity)
        try writer.writeString(order.orderType)
        writer.writeOptionalDouble(order.lmtPrice)
        writer.writeOptionalDouble(order.auxPrice)
        try writer.writeString(order.tif ?? "")
        try writer.writeString(order.ocaGroup ?? "")
        try writer.writeString(order.account ?? "")
        try writer.writeString("") // openClose
        writer.writeInt(0) // origin
        try writer.writeString(order.orderRef ?? "")
        writer.writeInt32(order.clientId ?? 0)
        writer.writeInt64(order.permId ?? 0)
        writer.writeBool(order.outsideRth ?? false)
        writer.writeBool(order.hidden ?? false)
        writer.writeOptionalDouble(order.discretionaryAmt)
        try writer.writeString(order.goodAfterTime ?? "")
        try writer.writeString("") // deprecated sharesAllocation
        try writer.writeString("") // faGroup
        try writer.writeString("") // faMethod
        try writer.writeString("") // faPercentage
        if serverVersion < .faProfileDesupport {
            try writer.writeString("")
        }
        try writer.writeString("") // modelCode
        try writer.writeString(order.goodTillDate ?? "")
        try writer.writeString("") // rule80A
        writer.writeOptionalDouble(order.percentOffset)
        try writer.writeString("") // settlingFirm
        writer.writeInt(0) // shortSaleSlot
        try writer.writeString("") // designatedLocation
        writer.writeInt(-1) // exemptCode
        writer.writeInt(0) // auctionStrategy
        writer.writeOptionalDouble(nil) // startingPrice
        writer.writeOptionalDouble(nil) // stockRefPrice
        writer.writeOptionalDouble(nil) // delta
        writer.writeOptionalDouble(nil) // stockRangeLower
        writer.writeOptionalDouble(nil) // stockRangeUpper
        writer.writeOptionalInt32(order.displaySize)
        writer.writeBool(order.blockOrder ?? false)
        writer.writeBool(order.sweepToFill ?? false)
        writer.writeBool(order.allOrNone ?? false)
        writer.writeOptionalInt32(order.minQty)
        writer.writeInt32(order.ocaType ?? 0)
        writer.writeBool(false) // eTradeOnly
        writer.writeBool(false) // firmQuoteOnly
        writer.writeOptionalDouble(nil) // nbboPriceCap
        writer.writeInt32(order.parentId ?? 0)
        writer.writeInt32(order.triggerMethod ?? 0)
        writer.writeOptionalDouble(nil) // volatility
        writer.writeInt(0) // volatilityType
        try writer.writeString("") // deltaNeutralOrderType
        writer.writeOptionalDouble(nil) // deltaNeutralAuxPrice
        writer.writeBool(false) // continuousUpdate
        writer.writeInt(0) // referencePriceType
        writer.writeOptionalDouble(order.trailStopPrice)
        writer.writeOptionalDouble(order.trailingPercent)
        writer.writeOptionalDouble(nil) // basisPoints
        writer.writeOptionalInt32(nil) // basisPointsType

        try writer.writeString(contract.comboLegsDescrip ?? "")
        writer.writeInt(contract.comboLegs.count)
        for leg in contract.comboLegs {
            writer.writeInt32(leg.conId)
            writer.writeInt32(leg.ratio)
            try writer.writeString(leg.action)
            try writer.writeString(leg.exchange)
            writer.writeInt32(leg.openClose ?? 0)
            writer.writeInt32(leg.shortSalesSlot ?? 0)
            try writer.writeString(leg.designatedLocation ?? "")
            writer.writeInt32(leg.exemptCode ?? -1)
        }
        let hasPerLegPx = contract.comboLegs.contains { $0.perLegPrice != nil }
        if hasPerLegPx {
            writer.writeInt(contract.comboLegs.count)
            for leg in contract.comboLegs {
                writer.writeOptionalDouble(leg.perLegPrice)
            }
        } else {
            writer.writeInt(0)
        }
        let sortedRoute = order.smartComboRoutingParams.keys.sorted()
        writer.writeInt(sortedRoute.count)
        for k in sortedRoute {
            try writer.writeString(k)
            try writer.writeString(order.smartComboRoutingParams[k] ?? "")
        }

        writer.writeOptionalInt32(nil) // scaleInitLevelSize
        writer.writeOptionalInt32(nil) // scaleSubsLevelSize
        writer.writeOptionalDouble(nil) // scalePriceIncrement
        try writer.writeString("") // hedgeType
        writer.writeBool(false) // optOutSmartRouting
        try writer.writeString("") // clearingAccount
        try writer.writeString("") // clearingIntent
        writer.writeBool(order.notHeld ?? false)

        if let dn = contract.deltaNeutralContract {
            writer.writeBool(true)
            writer.writeInt32(dn.conId)
            try writer.writeDouble(dn.delta)
            try writer.writeDouble(dn.price)
        } else {
            writer.writeBool(false)
        }

        try writer.writeString(order.algoStrategy ?? "")
        if let strat = order.algoStrategy, !strat.isEmpty {
            let sortedAlgo = order.algoParams.keys.sorted()
            writer.writeInt(sortedAlgo.count)
            for k in sortedAlgo {
                try writer.writeString(k)
                try writer.writeString(order.algoParams[k] ?? "")
            }
        }
        writer.writeBool(false) // solicited

        // What-if & OrderState
        writer.writeBool(order.whatIf ?? false)
        try writer.writeString(orderState.status ?? "")
        writer.writeOptionalDouble(orderState.initMarginBefore)
        writer.writeOptionalDouble(orderState.maintMarginBefore)
        writer.writeOptionalDouble(orderState.equityWithLoanBefore)
        writer.writeOptionalDouble(orderState.initMarginChange)
        writer.writeOptionalDouble(orderState.maintMarginChange)
        writer.writeOptionalDouble(orderState.equityWithLoanChange)
        writer.writeOptionalDouble(orderState.initMarginAfter)
        writer.writeOptionalDouble(orderState.maintMarginAfter)
        writer.writeOptionalDouble(orderState.equityWithLoanAfter)
        writer.writeOptionalDouble(orderState.commissionAndFees)
        writer.writeOptionalDouble(orderState.minCommissionAndFees)
        writer.writeOptionalDouble(orderState.maxCommissionAndFees)
        try writer.writeString(orderState.commissionAndFeesCurrency ?? "")

        if serverVersion.supportsFullOrderPreview {
            try writer.writeString(orderState.marginCurrency ?? "")
            writer.writeOptionalDouble(orderState.initMarginBeforeOutsideRTH)
            writer.writeOptionalDouble(orderState.maintMarginBeforeOutsideRTH)
            writer.writeOptionalDouble(orderState.equityWithLoanBeforeOutsideRTH)
            writer.writeOptionalDouble(orderState.initMarginChangeOutsideRTH)
            writer.writeOptionalDouble(orderState.maintMarginChangeOutsideRTH)
            writer.writeOptionalDouble(orderState.equityWithLoanChangeOutsideRTH)
            writer.writeOptionalDouble(orderState.initMarginAfterOutsideRTH)
            writer.writeOptionalDouble(orderState.maintMarginAfterOutsideRTH)
            writer.writeOptionalDouble(orderState.equityWithLoanAfterOutsideRTH)
            writer.writeDecimal(orderState.suggestedSize)
            try writer.writeRawUTF8String(orderState.rejectReason ?? "")
            writer.writeInt(orderState.orderAllocations.count)
            for alloc in orderState.orderAllocations {
                try writer.writeString(alloc.account ?? "")
                writer.writeDecimal(alloc.position)
                writer.writeDecimal(alloc.positionDesired)
                writer.writeDecimal(alloc.positionAfter)
                writer.writeDecimal(alloc.desiredAllocQty)
                writer.writeDecimal(alloc.allowedAllocQty)
                writer.writeBool(alloc.isMonetary ?? false)
            }
        }
        try writer.writeRawUTF8String(orderState.warningText ?? "")

        writer.writeBool(false) // randomizeSize
        writer.writeBool(false) // randomizePrice

        writer.writeInt(order.conditions.count)
        if !order.conditions.isEmpty {
            for cond in order.conditions {
                try cond.encodeClassic(into: &writer)
            }
            writer.writeBool(order.conditionsIgnoreRth ?? false)
            writer.writeBool(order.conditionsCancelOrder ?? false)
        }

        try writer.writeString(order.adjustedOrderType ?? "")
        writer.writeOptionalDouble(order.triggerPrice)
        writer.writeOptionalDouble(order.trailStopPrice)
        writer.writeOptionalDouble(order.lmtPriceOffset)
        writer.writeOptionalDouble(order.adjustedStopPrice)
        writer.writeOptionalDouble(order.adjustedStopLimitPrice)
        writer.writeOptionalDouble(order.adjustedTrailingAmount)
        writer.writeInt32(order.adjustableTrailingUnit ?? 0)

        try writer.writeString(order.softDollarTier?.name ?? "")
        try writer.writeString(order.softDollarTier?.value ?? "")
        try writer.writeString(order.softDollarTier?.displayName ?? "")
        writer.writeOptionalDouble(order.cashQty) // cashQty
        writer.writeBool(false) // dontUseAutoPriceForHedge
        writer.writeBool(false) // isOmsContainer
        writer.writeBool(false) // discretionaryUpToLimitPrice
        writer.writeBool(false) // usePriceMgmtAlgo
        writer.writeOptionalInt32(order.duration)
        writer.writeOptionalInt32(nil) // postToAts
        writer.writeBool(order.autoCancelParent ?? false)
        writer.writeOptionalInt32(nil) // minTradeQty
        writer.writeOptionalInt32(nil) // minCompeteSize
        writer.writeOptionalDouble(nil) // competeAgainstBestOffset
        writer.writeOptionalDouble(nil) // midOffsetAtWhole
        writer.writeOptionalDouble(nil) // midOffsetAtHalf

        if serverVersion >= .customerAccount {
            try writer.writeString("")
        }
        if serverVersion >= .professionalCustomer {
            writer.writeBool(false)
        }
        if serverVersion >= .bondAccruedInterest {
            try writer.writeString("")
        }
        if serverVersion >= .includeOvernight {
            writer.writeBool(order.includeOvernight ?? false)
        }
        if serverVersion >= .cmeTaggingFieldsInOpenOrder {
            try writer.writeString("")
            writer.writeOptionalInt32(nil)
        }
        if serverVersion >= .submitter {
            try writer.writeString(order.submitter ?? "")
        }
        if serverVersion >= .imbalanceOnly {
            writer.writeBool(order.imbalanceOnly ?? false)
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBOpenOrderEvent {
        let orderId = try reader.readInt32()
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: false)
        var order = IBWireOrder(orderId: orderId, action: "", orderType: "", tif: nil, transmit: nil)
        var state = IBWireOrderState()

        order.action = try reader.readString()
        order.totalQuantity = try reader.readOptionalDecimal()
        order.orderType = try reader.readString()
        order.lmtPrice = try reader.readOptionalDouble()
        order.auxPrice = try reader.readOptionalDouble()
        order.tif = try reader.readOptionalString()
        order.ocaGroup = try reader.readOptionalString()
        order.account = try reader.readOptionalString()
        _ = try reader.readString() // openClose
        _ = try reader.readInt() // origin
        order.orderRef = try reader.readOptionalString()
        let clientId = try reader.readInt32()
        order.clientId = clientId
        let permId = try reader.readInt64()
        order.permId = (permId == 0) ? nil : permId
        order.outsideRth = (try reader.readBool()) ? true : nil
        order.hidden = (try reader.readBool()) ? true : nil
        order.discretionaryAmt = try reader.readOptionalDouble()
        order.goodAfterTime = try reader.readOptionalString()
        _ = try reader.readString() // sharesAllocation
        _ = try reader.readString() // faGroup
        _ = try reader.readString() // faMethod
        _ = try reader.readString() // faPercentage
        if serverVersion < .faProfileDesupport {
            _ = try reader.readString()
        }
        _ = try reader.readString() // modelCode
        order.goodTillDate = try reader.readOptionalString()
        _ = try reader.readString() // rule80A
        order.percentOffset = try reader.readOptionalDouble()
        _ = try reader.readString() // settlingFirm
        _ = try reader.readInt() // shortSaleSlot
        _ = try reader.readString() // designatedLocation
        _ = try reader.readInt() // exemptCode
        _ = try reader.readInt() // auctionStrategy
        _ = try reader.readOptionalDouble() // startingPrice
        _ = try reader.readOptionalDouble() // stockRefPrice
        _ = try reader.readOptionalDouble() // delta
        _ = try reader.readOptionalDouble() // stockRangeLower
        _ = try reader.readOptionalDouble() // stockRangeUpper
        let disp = try reader.readOptionalInt32()
        order.displaySize = (disp == 0) ? nil : disp
        order.blockOrder = (try reader.readBool()) ? true : nil
        order.sweepToFill = (try reader.readBool()) ? true : nil
        order.allOrNone = (try reader.readBool()) ? true : nil
        order.minQty = try reader.readOptionalInt32()
        let ocaType = try reader.readInt32()
        order.ocaType = (ocaType == 0) ? nil : ocaType
        _ = try reader.readBool() // eTradeOnly
        _ = try reader.readBool() // firmQuoteOnly
        _ = try reader.readOptionalDouble() // nbboPriceCap
        let parentId = try reader.readInt32()
        order.parentId = (parentId == 0) ? nil : parentId
        let trigMethod = try reader.readInt32()
        order.triggerMethod = (trigMethod == 0) ? nil : trigMethod

        // Vol order params
        _ = try reader.readOptionalDouble() // volatility
        _ = try reader.readOptionalInt32() // volatilityType
        let dnType = try reader.readString()
        _ = try reader.readOptionalDouble() // deltaNeutralAuxPrice
        if !dnType.isEmpty {
            _ = try reader.readInt32()
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readString()
            _ = try reader.readBool()
            _ = try reader.readInt()
            _ = try reader.readString()
        }
        _ = try reader.readBool() // continuousUpdate
        _ = try reader.readOptionalInt32() // referencePriceType
        let firstTrailStop = try reader.readOptionalDouble()
        order.trailingPercent = try reader.readOptionalDouble()
        _ = try reader.readOptionalDouble() // basisPoints
        _ = try reader.readOptionalInt32() // basisPointsType

        contract.comboLegsDescrip = try reader.readOptionalString()
        let comboCount = try reader.readInt()
        if comboCount > 0 {
            for _ in 0..<comboCount {
                let cId = try reader.readInt32()
                let ratio = try reader.readInt32()
                let act = try reader.readString()
                let exch = try reader.readString()
                let oc = try reader.readInt32()
                let slot = try reader.readInt32()
                let loc = try reader.readOptionalString()
                let exempt = try reader.readInt32()
                contract.comboLegs.append(
                    IBWireComboLeg(
                        conId: cId,
                        ratio: ratio,
                        action: act,
                        exchange: exch,
                        openClose: oc == 0 ? nil : oc,
                        shortSalesSlot: slot == 0 ? nil : slot,
                        designatedLocation: loc,
                        exemptCode: exempt == -1 ? nil : exempt
                    )
                )
            }
        }
        let orderComboCount = try reader.readInt()
        if orderComboCount > 0 {
            for idx in 0..<orderComboCount {
                let px = try reader.readOptionalDouble()
                if idx < contract.comboLegs.count {
                    contract.comboLegs[idx].perLegPrice = px
                }
            }
        }
        let routeCount = try reader.readInt()
        if routeCount > 0 {
            for _ in 0..<routeCount {
                let k = try reader.readString()
                let v = try reader.readString()
                order.smartComboRoutingParams[k] = v
            }
        }

        _ = try reader.readOptionalInt32() // scaleInitLevelSize
        _ = try reader.readOptionalInt32() // scaleSubsLevelSize
        let scaleInc = try reader.readOptionalDouble()
        if let scaleInc, scaleInc > 0 {
            _ = try reader.readOptionalDouble()
            _ = try reader.readOptionalInt32()
            _ = try reader.readOptionalDouble()
            _ = try reader.readBool()
            _ = try reader.readOptionalInt32()
            _ = try reader.readOptionalInt32()
            _ = try reader.readBool()
        }
        let hedgeType = try reader.readString()
        if !hedgeType.isEmpty {
            _ = try reader.readString()
        }
        _ = try reader.readBool() // optOutSmartRouting
        _ = try reader.readString() // clearingAccount
        _ = try reader.readString() // clearingIntent
        order.notHeld = (try reader.readBool()) ? true : nil
        if try reader.readBool() {
            contract.deltaNeutralContract = IBWireDeltaNeutralContract(
                conId: try reader.readInt32(),
                delta: try reader.readDouble(),
                price: try reader.readDouble()
            )
        }
        order.algoStrategy = try reader.readOptionalString()
        if let strat = order.algoStrategy, !strat.isEmpty {
            let count = try reader.readInt()
            if count > 0 {
                for _ in 0..<count {
                    let k = try reader.readString()
                    let v = try reader.readString()
                    order.algoParams[k] = v
                }
            }
        }
        _ = try reader.readBool() // solicited

        order.whatIf = (try reader.readBool()) ? true : nil
        state.status = try reader.readOptionalString()
        state.initMarginBefore = try reader.readOptionalDecimalDouble()
        state.maintMarginBefore = try reader.readOptionalDecimalDouble()
        state.equityWithLoanBefore = try reader.readOptionalDecimalDouble()
        state.initMarginChange = try reader.readOptionalDecimalDouble()
        state.maintMarginChange = try reader.readOptionalDecimalDouble()
        state.equityWithLoanChange = try reader.readOptionalDecimalDouble()
        state.initMarginAfter = try reader.readOptionalDecimalDouble()
        state.maintMarginAfter = try reader.readOptionalDecimalDouble()
        state.equityWithLoanAfter = try reader.readOptionalDecimalDouble()
        state.commissionAndFees = try reader.readOptionalDouble()
        state.minCommissionAndFees = try reader.readOptionalDouble()
        state.maxCommissionAndFees = try reader.readOptionalDouble()
        state.commissionAndFeesCurrency = try reader.readOptionalString()

        if serverVersion.supportsFullOrderPreview {
            state.marginCurrency = try reader.readOptionalString()
            state.initMarginBeforeOutsideRTH = try reader.readOptionalDouble()
            state.maintMarginBeforeOutsideRTH = try reader.readOptionalDouble()
            state.equityWithLoanBeforeOutsideRTH = try reader.readOptionalDouble()
            state.initMarginChangeOutsideRTH = try reader.readOptionalDouble()
            state.maintMarginChangeOutsideRTH = try reader.readOptionalDouble()
            state.equityWithLoanChangeOutsideRTH = try reader.readOptionalDouble()
            state.initMarginAfterOutsideRTH = try reader.readOptionalDouble()
            state.maintMarginAfterOutsideRTH = try reader.readOptionalDouble()
            state.equityWithLoanAfterOutsideRTH = try reader.readOptionalDouble()
            state.suggestedSize = try reader.readOptionalDecimal()
            let rej = try reader.readUnicodeUnescapedString()
            state.rejectReason = rej.isEmpty ? nil : rej
            let allocCount = try reader.readInt()
            if allocCount > 0 {
                for _ in 0..<allocCount {
                    state.orderAllocations.append(
                        IBWireOrderAllocation(
                            account: try reader.readOptionalString(),
                            position: try reader.readOptionalDecimal(),
                            positionDesired: try reader.readOptionalDecimal(),
                            positionAfter: try reader.readOptionalDecimal(),
                            desiredAllocQty: try reader.readOptionalDecimal(),
                            allowedAllocQty: try reader.readOptionalDecimal(),
                            isMonetary: try reader.readBool()
                        )
                    )
                }
            }
        }
        let warn = try reader.readUnicodeUnescapedString()
        state.warningText = warn.isEmpty ? nil : warn

        _ = try reader.readBool() // randomizeSize
        _ = try reader.readBool() // randomizePrice

        let upperType = order.orderType.uppercased()
        if upperType == "PEG BENCH" || upperType == "PEGBENCH" {
            _ = try reader.readInt32()
            _ = try reader.readBool()
            _ = try reader.readOptionalDouble()
            _ = try reader.readOptionalDouble()
            _ = try reader.readString()
        }

        let condCount = try reader.readInt()
        if condCount > 0 {
            for _ in 0..<condCount {
                order.conditions.append(try IBWireOrderCondition.decodeClassic(from: &reader))
            }
            order.conditionsIgnoreRth = (try reader.readBool()) ? true : nil
            order.conditionsCancelOrder = (try reader.readBool()) ? true : nil
        }

        order.adjustedOrderType = try reader.readOptionalString()
        order.triggerPrice = try reader.readOptionalDouble()
        let secondTrailStop = try reader.readOptionalDouble()
        order.trailStopPrice = secondTrailStop ?? firstTrailStop
        order.lmtPriceOffset = try reader.readOptionalDouble()
        order.adjustedStopPrice = try reader.readOptionalDouble()
        order.adjustedStopLimitPrice = try reader.readOptionalDouble()
        order.adjustedTrailingAmount = try reader.readOptionalDouble()
        let adjUnit = try reader.readInt32()
        order.adjustableTrailingUnit = (adjUnit == 0 && order.adjustedOrderType == nil) ? nil : adjUnit

        let sdName = try reader.readOptionalString()
        let sdVal = try reader.readOptionalString()
        let sdDisp = try reader.readOptionalString()
        let tier = IBWireSoftDollarTier(name: sdName, value: sdVal, displayName: sdDisp)
        order.softDollarTier = tier.isEmpty ? nil : tier

        order.cashQty = try reader.readOptionalDouble() // cashQty
        _ = try reader.readBool() // dontUseAutoPriceForHedge
        _ = try reader.readBool() // isOmsContainer
        _ = try reader.readBool() // discretionaryUpToLimitPrice
        _ = try reader.readOptionalBool() // usePriceMgmtAlgo
        order.duration = try reader.readOptionalInt32()
        _ = try reader.readOptionalInt32() // postToAts
        order.autoCancelParent = (try reader.readBool()) ? true : nil
        _ = try reader.readOptionalInt32() // minTradeQty
        _ = try reader.readOptionalInt32() // minCompeteSize
        _ = try reader.readOptionalDouble() // competeAgainstBestOffset
        _ = try reader.readOptionalDouble() // midOffsetAtWhole
        _ = try reader.readOptionalDouble() // midOffsetAtHalf

        if serverVersion >= .customerAccount, reader.hasMore {
            _ = try reader.readString()
        }
        if serverVersion >= .professionalCustomer, reader.hasMore {
            _ = try reader.readBool()
        }
        if serverVersion >= .bondAccruedInterest, reader.hasMore {
            _ = try reader.readString()
        }
        if serverVersion >= .includeOvernight, reader.hasMore {
            order.includeOvernight = (try reader.readBool()) ? true : nil
        }
        if serverVersion >= .cmeTaggingFieldsInOpenOrder, reader.hasMore {
            _ = try reader.readString()
            _ = try reader.readOptionalInt32()
        }
        if serverVersion >= .submitter, reader.hasMore {
            order.submitter = try reader.readOptionalString()
        }
        if serverVersion >= .imbalanceOnly, reader.hasMore {
            order.imbalanceOnly = (try reader.readBool()) ? true : nil
        }

        return IBOpenOrderEvent(orderId: orderId, contract: contract, order: order, orderState: state)
    }
}

/// `COMPLETED_ORDER` (`IN 101`, tags `1..3`; `GATEWAY-FACTS.md` §Real orders).
public struct IBCompletedOrderEvent: Sendable, Equatable, Hashable {
    public var contract: IBWireContract
    public var order: IBWireOrder
    public var orderState: IBWireOrderState

    public init(
        contract: IBWireContract,
        order: IBWireOrder,
        orderState: IBWireOrderState
    ) {
        self.contract = contract
        self.order = order
        self.orderState = orderState
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeNestedMessage(fieldNumber: 1) { contract.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 2) { order.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 3) { orderState.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCompletedOrderEvent {
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        var order = IBWireOrder(action: "", orderType: "", tif: nil, transmit: nil)
        var state = IBWireOrderState()
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                order = try IBWireOrder.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                state = try IBWireOrderState.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBCompletedOrderEvent(contract: contract, order: order, orderState: state)
    }

    /// Encodes `COMPLETED_ORDER` in classic field order (`sv >= 176..203`).
    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: false)
        try writer.writeString(order.action)
        writer.writeDecimal(order.totalQuantity)
        try writer.writeString(order.orderType)
        writer.writeOptionalDouble(order.lmtPrice)
        writer.writeOptionalDouble(order.auxPrice)
        try writer.writeString(order.tif ?? "")
        try writer.writeString(order.ocaGroup ?? "")
        try writer.writeString(order.account ?? "")
        try writer.writeString("") // openClose
        writer.writeInt(0) // origin
        try writer.writeString(order.orderRef ?? "")
        writer.writeInt64(order.permId ?? 0)
        writer.writeBool(order.outsideRth ?? false)
        writer.writeBool(order.hidden ?? false)
        writer.writeOptionalDouble(order.discretionaryAmt)
        try writer.writeString(order.goodAfterTime ?? "")
        try writer.writeString("") // faGroup
        try writer.writeString("") // faMethod
        try writer.writeString("") // faPercentage
        if serverVersion < .faProfileDesupport {
            try writer.writeString("")
        }
        try writer.writeString("") // modelCode
        try writer.writeString(order.goodTillDate ?? "")
        try writer.writeString("") // rule80A
        writer.writeOptionalDouble(order.percentOffset)
        try writer.writeString("") // settlingFirm
        writer.writeInt(0) // shortSaleSlot
        try writer.writeString("") // designatedLocation
        writer.writeInt(-1) // exemptCode
        writer.writeOptionalDouble(nil) // startingPrice
        writer.writeOptionalDouble(nil) // stockRefPrice
        writer.writeOptionalDouble(nil) // delta
        writer.writeOptionalDouble(nil) // stockRangeLower
        writer.writeOptionalDouble(nil) // stockRangeUpper
        writer.writeOptionalInt32(order.displaySize)
        writer.writeBool(order.sweepToFill ?? false)
        writer.writeBool(order.allOrNone ?? false)
        writer.writeOptionalInt32(order.minQty)
        writer.writeInt32(order.ocaType ?? 0)
        writer.writeInt32(order.triggerMethod ?? 0)
        writer.writeOptionalDouble(nil) // volatility
        writer.writeInt(0) // volatilityType
        try writer.writeString("") // deltaNeutralOrderType
        writer.writeOptionalDouble(nil) // deltaNeutralAuxPrice
        writer.writeBool(false) // continuousUpdate
        writer.writeInt(0) // referencePriceType
        writer.writeOptionalDouble(order.trailStopPrice)
        writer.writeOptionalDouble(order.trailingPercent)

        try writer.writeString(contract.comboLegsDescrip ?? "")
        writer.writeInt(contract.comboLegs.count)
        for leg in contract.comboLegs {
            writer.writeInt32(leg.conId)
            writer.writeInt32(leg.ratio)
            try writer.writeString(leg.action)
            try writer.writeString(leg.exchange)
            writer.writeInt32(leg.openClose ?? 0)
            writer.writeInt32(leg.shortSalesSlot ?? 0)
            try writer.writeString(leg.designatedLocation ?? "")
            writer.writeInt32(leg.exemptCode ?? -1)
        }
        let hasPerLegPx = contract.comboLegs.contains { $0.perLegPrice != nil }
        if hasPerLegPx {
            writer.writeInt(contract.comboLegs.count)
            for leg in contract.comboLegs {
                writer.writeOptionalDouble(leg.perLegPrice)
            }
        } else {
            writer.writeInt(0)
        }
        let sortedRoute = order.smartComboRoutingParams.keys.sorted()
        writer.writeInt(sortedRoute.count)
        for k in sortedRoute {
            try writer.writeString(k)
            try writer.writeString(order.smartComboRoutingParams[k] ?? "")
        }

        writer.writeOptionalInt32(nil) // scaleInitLevelSize
        writer.writeOptionalInt32(nil) // scaleSubsLevelSize
        writer.writeOptionalDouble(nil) // scalePriceIncrement
        try writer.writeString("") // hedgeType
        try writer.writeString("") // clearingAccount
        try writer.writeString("") // clearingIntent
        writer.writeBool(order.notHeld ?? false)

        if let dn = contract.deltaNeutralContract {
            writer.writeBool(true)
            writer.writeInt32(dn.conId)
            try writer.writeDouble(dn.delta)
            try writer.writeDouble(dn.price)
        } else {
            writer.writeBool(false)
        }

        try writer.writeString(order.algoStrategy ?? "")
        if let strat = order.algoStrategy, !strat.isEmpty {
            let sortedAlgo = order.algoParams.keys.sorted()
            writer.writeInt(sortedAlgo.count)
            for k in sortedAlgo {
                try writer.writeString(k)
                try writer.writeString(order.algoParams[k] ?? "")
            }
        }
        writer.writeBool(false) // solicited
        try writer.writeString(orderState.status ?? "")
        writer.writeBool(false) // randomizeSize
        writer.writeBool(false) // randomizePrice

        writer.writeInt(order.conditions.count)
        if !order.conditions.isEmpty {
            for cond in order.conditions {
                try cond.encodeClassic(into: &writer)
            }
            writer.writeBool(order.conditionsIgnoreRth ?? false)
            writer.writeBool(order.conditionsCancelOrder ?? false)
        }

        writer.writeOptionalDouble(order.trailStopPrice)
        writer.writeOptionalDouble(order.lmtPriceOffset)
        writer.writeOptionalDouble(order.cashQty) // cashQty
        writer.writeBool(false) // dontUseAutoPriceForHedge
        writer.writeBool(false) // isOmsContainer
        try writer.writeString(order.autoCancelDate ?? "")
        writer.writeDecimal(order.filledQuantity)
        writer.writeOptionalInt32(nil) // refFuturesConId
        writer.writeBool(order.autoCancelParent ?? false)
        try writer.writeString("") // shareholder
        writer.writeBool(order.imbalanceOnly ?? false)
        writer.writeBool(false) // routeMarketableToBbo
        writer.writeInt64(order.parentPermId ?? 0)
        try writer.writeString(orderState.completedTime ?? "")
        try writer.writeRawUTF8String(orderState.completedStatus ?? "")
        writer.writeOptionalInt32(nil) // minTradeQty
        writer.writeOptionalInt32(nil) // minCompeteSize
        writer.writeOptionalDouble(nil) // competeAgainstBestOffset
        writer.writeOptionalDouble(nil) // midOffsetAtWhole
        writer.writeOptionalDouble(nil) // midOffsetAtHalf
        if serverVersion >= .customerAccount {
            try writer.writeString("")
        }
        if serverVersion >= .professionalCustomer {
            writer.writeBool(false)
        }
        if serverVersion >= .submitter {
            try writer.writeString(order.submitter ?? "")
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBCompletedOrderEvent {
        var contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: false)
        var order = IBWireOrder(action: "", orderType: "", tif: nil, transmit: nil)
        var state = IBWireOrderState()

        order.action = try reader.readString()
        order.totalQuantity = try reader.readOptionalDecimal()
        order.orderType = try reader.readString()
        order.lmtPrice = try reader.readOptionalDouble()
        order.auxPrice = try reader.readOptionalDouble()
        order.tif = try reader.readOptionalString()
        order.ocaGroup = try reader.readOptionalString()
        order.account = try reader.readOptionalString()
        _ = try reader.readString() // openClose
        _ = try reader.readInt() // origin
        order.orderRef = try reader.readOptionalString()
        let permId = try reader.readInt64()
        order.permId = (permId == 0) ? nil : permId
        order.outsideRth = (try reader.readBool()) ? true : nil
        order.hidden = (try reader.readBool()) ? true : nil
        order.discretionaryAmt = try reader.readOptionalDouble()
        order.goodAfterTime = try reader.readOptionalString()
        _ = try reader.readString() // faGroup
        _ = try reader.readString() // faMethod
        _ = try reader.readString() // faPercentage
        if serverVersion < .faProfileDesupport {
            _ = try reader.readString()
        }
        _ = try reader.readString() // modelCode
        order.goodTillDate = try reader.readOptionalString()
        _ = try reader.readString() // rule80A
        order.percentOffset = try reader.readOptionalDouble()
        _ = try reader.readString() // settlingFirm
        _ = try reader.readInt() // shortSaleSlot
        _ = try reader.readString() // designatedLocation
        _ = try reader.readInt() // exemptCode
        _ = try reader.readOptionalDouble() // startingPrice
        _ = try reader.readOptionalDouble() // stockRefPrice
        _ = try reader.readOptionalDouble() // delta
        _ = try reader.readOptionalDouble() // stockRangeLower
        _ = try reader.readOptionalDouble() // stockRangeUpper
        let disp = try reader.readOptionalInt32()
        order.displaySize = (disp == 0) ? nil : disp
        order.sweepToFill = (try reader.readBool()) ? true : nil
        order.allOrNone = (try reader.readBool()) ? true : nil
        order.minQty = try reader.readOptionalInt32()
        let ocaType = try reader.readInt32()
        order.ocaType = (ocaType == 0) ? nil : ocaType
        let trigMethod = try reader.readInt32()
        order.triggerMethod = (trigMethod == 0) ? nil : trigMethod

        _ = try reader.readOptionalDouble() // volatility
        _ = try reader.readOptionalInt32() // volatilityType
        let dnType = try reader.readString()
        _ = try reader.readOptionalDouble() // deltaNeutralAuxPrice
        if !dnType.isEmpty {
            _ = try reader.readInt32()
            _ = try reader.readBool()
            _ = try reader.readInt()
            _ = try reader.readString()
        }
        _ = try reader.readBool() // continuousUpdate
        _ = try reader.readOptionalInt32() // referencePriceType
        let firstTrail = try reader.readOptionalDouble()
        order.trailingPercent = try reader.readOptionalDouble()

        contract.comboLegsDescrip = try reader.readOptionalString()
        let comboCount = try reader.readInt()
        if comboCount > 0 {
            for _ in 0..<comboCount {
                let cId = try reader.readInt32()
                let ratio = try reader.readInt32()
                let act = try reader.readString()
                let exch = try reader.readString()
                let oc = try reader.readInt32()
                let slot = try reader.readInt32()
                let loc = try reader.readOptionalString()
                let exempt = try reader.readInt32()
                contract.comboLegs.append(
                    IBWireComboLeg(
                        conId: cId,
                        ratio: ratio,
                        action: act,
                        exchange: exch,
                        openClose: oc == 0 ? nil : oc,
                        shortSalesSlot: slot == 0 ? nil : slot,
                        designatedLocation: loc,
                        exemptCode: exempt == -1 ? nil : exempt
                    )
                )
            }
        }
        let pxCount = try reader.readInt()
        if pxCount > 0 {
            for idx in 0..<pxCount {
                let px = try reader.readOptionalDouble()
                if idx < contract.comboLegs.count {
                    contract.comboLegs[idx].perLegPrice = px
                }
            }
        }
        let routeCount = try reader.readInt()
        if routeCount > 0 {
            for _ in 0..<routeCount {
                let k = try reader.readString()
                let v = try reader.readString()
                order.smartComboRoutingParams[k] = v
            }
        }

        _ = try reader.readOptionalInt32() // scaleInitLevelSize
        _ = try reader.readOptionalInt32() // scaleSubsLevelSize
        let scaleInc = try reader.readOptionalDouble()
        if let scaleInc, scaleInc > 0 {
            _ = try reader.readOptionalDouble()
            _ = try reader.readOptionalInt32()
            _ = try reader.readOptionalDouble()
            _ = try reader.readBool()
            _ = try reader.readOptionalInt32()
            _ = try reader.readOptionalInt32()
            _ = try reader.readBool()
        }
        let hedgeType = try reader.readString()
        if !hedgeType.isEmpty {
            _ = try reader.readString()
        }
        _ = try reader.readString() // clearingAccount
        _ = try reader.readString() // clearingIntent
        order.notHeld = (try reader.readBool()) ? true : nil
        if try reader.readBool() {
            contract.deltaNeutralContract = IBWireDeltaNeutralContract(
                conId: try reader.readInt32(),
                delta: try reader.readDouble(),
                price: try reader.readDouble()
            )
        }
        order.algoStrategy = try reader.readOptionalString()
        if let strat = order.algoStrategy, !strat.isEmpty {
            let count = try reader.readInt()
            if count > 0 {
                for _ in 0..<count {
                    let k = try reader.readString()
                    let v = try reader.readString()
                    order.algoParams[k] = v
                }
            }
        }
        _ = try reader.readBool() // solicited
        state.status = try reader.readOptionalString()
        _ = try reader.readBool() // randomizeSize
        _ = try reader.readBool() // randomizePrice

        let upperType = order.orderType.uppercased()
        if upperType == "PEG BENCH" || upperType == "PEGBENCH" {
            _ = try reader.readInt32()
            _ = try reader.readBool()
            _ = try reader.readOptionalDouble()
            _ = try reader.readOptionalDouble()
            _ = try reader.readString()
        }

        let condCount = try reader.readInt()
        if condCount > 0 {
            for _ in 0..<condCount {
                order.conditions.append(try IBWireOrderCondition.decodeClassic(from: &reader))
            }
            order.conditionsIgnoreRth = (try reader.readBool()) ? true : nil
            order.conditionsCancelOrder = (try reader.readBool()) ? true : nil
        }

        let secondTrail = try reader.readOptionalDouble()
        order.trailStopPrice = secondTrail ?? firstTrail
        order.lmtPriceOffset = try reader.readOptionalDouble()
        order.cashQty = try reader.readOptionalDouble() // cashQty
        _ = try reader.readBool() // dontUseAutoPriceForHedge
        _ = try reader.readBool() // isOmsContainer
        order.autoCancelDate = try reader.readOptionalString()
        order.filledQuantity = try reader.readOptionalDecimal()
        _ = try reader.readOptionalInt32() // refFuturesConId
        order.autoCancelParent = (try reader.readBool()) ? true : nil
        _ = try reader.readString() // shareholder
        order.imbalanceOnly = (try reader.readBool()) ? true : nil
        _ = try reader.readBool() // routeMarketableToBbo
        let parentPerm = try reader.readInt64()
        order.parentPermId = (parentPerm == 0) ? nil : parentPerm
        state.completedTime = try reader.readOptionalString()
        let compStatus = try reader.readUnicodeUnescapedString()
        state.completedStatus = compStatus.isEmpty ? nil : compStatus
        _ = try reader.readOptionalInt32() // minTradeQty
        _ = try reader.readOptionalInt32() // minCompeteSize
        _ = try reader.readOptionalDouble() // competeAgainstBestOffset
        _ = try reader.readOptionalDouble() // midOffsetAtWhole
        _ = try reader.readOptionalDouble() // midOffsetAtHalf
        if serverVersion >= .customerAccount, reader.hasMore {
            _ = try reader.readString()
        }
        if serverVersion >= .professionalCustomer, reader.hasMore {
            _ = try reader.readBool()
        }
        if serverVersion >= .submitter, reader.hasMore {
            order.submitter = try reader.readOptionalString()
        }
        return IBCompletedOrderEvent(contract: contract, order: order, orderState: state)
    }
}

/// `ORDER_BOUND` (`IN 100`).
public struct IBOrderBoundEvent: Sendable, Equatable, Hashable {
    public var permId: Int64
    public var clientId: Int32
    public var orderId: Int32

    public init(permId: Int64, clientId: Int32, orderId: Int32) {
        self.permId = permId
        self.clientId = clientId
        self.orderId = orderId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt64(fieldNumber: 1, permId)
        writer.writeInt32(fieldNumber: 2, clientId)
        writer.writeInt32(fieldNumber: 3, orderId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBOrderBoundEvent {
        var permId: Int64 = 0
        var clientId: Int32 = 0
        var orderId: Int32 = 0
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): permId = try reader.readInt64()
            case (2, .varint): clientId = try reader.readInt32()
            case (3, .varint): orderId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBOrderBoundEvent(permId: permId, clientId: clientId, orderId: orderId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt64(permId)
        writer.writeInt32(clientId)
        writer.writeInt32(orderId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBOrderBoundEvent {
        IBOrderBoundEvent(
            permId: try reader.readInt64(),
            clientId: try reader.readInt32(),
            orderId: try reader.readInt32()
        )
    }
}

/// `EXECUTION_DATA` (`IN 11`, tags `1..3`).
public struct IBExecutionDetailsEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32
    public var contract: IBWireContract
    public var execution: IBWireExecution

    public init(reqId: Int32, contract: IBWireContract, execution: IBWireExecution) {
        self.reqId = reqId
        self.contract = contract
        self.execution = execution
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
        writer.writeNestedMessage(fieldNumber: 2) { contract.encodeProto(into: &$0) }
        writer.writeNestedMessage(fieldNumber: 3) { execution.encodeProto(into: &$0) }
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBExecutionDetailsEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        var contract = IBWireContract(symbol: "", secType: "", exchange: "", currency: "")
        var execution = IBWireExecution(orderId: 0, execId: "", time: "", acctNumber: "", exchange: "", side: "", shares: nil, price: 0)
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            case (2, .lengthDelimited):
                var sub = try reader.readSubmessage()
                contract = try IBWireContract.decodeProto(from: &sub)
            case (3, .lengthDelimited):
                var sub = try reader.readSubmessage()
                execution = try IBWireExecution.decodeProto(from: &sub)
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBExecutionDetailsEvent(reqId: reqId, contract: contract, execution: execution)
    }

    /// Encodes `EXECUTION_DATA` in classic field order (`sv >= 176`, no leading `version` since `sv >= 136`).
    public func encodeClassic(into writer: inout ClassicFieldWriter, serverVersion: IBServerVersion) throws {
        writer.writeInt32(reqId)
        writer.writeInt32(execution.orderId)
        try contract.writeClassicStandardFields(into: &writer, includePrimaryExch: false)
        try writer.writeString(execution.execId)
        try writer.writeString(execution.time)
        try writer.writeString(execution.acctNumber)
        try writer.writeString(execution.exchange)
        try writer.writeString(execution.side)
        writer.writeDecimal(execution.shares)
        try writer.writeDouble(execution.price)
        writer.writeInt64(execution.permId)
        writer.writeInt32(execution.clientId)
        writer.writeInt(execution.isLiquidation ? 1 : 0)
        writer.writeDecimal(execution.cumQty)
        try writer.writeDouble(execution.avgPrice)
        try writer.writeString(execution.orderRef ?? "")
        try writer.writeString(execution.evRule ?? "")
        writer.writeOptionalDouble(execution.evMultiplier)
        try writer.writeString(execution.modelCode ?? "")
        writer.writeInt32(execution.lastLiquidity ?? 0)
        if serverVersion >= .pendingPriceRevision {
            writer.writeBool(execution.isPriceRevisionPending)
        }
        if serverVersion >= .submitter {
            try writer.writeString(execution.submitter ?? "")
        }
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader, serverVersion: IBServerVersion) throws -> IBExecutionDetailsEvent {
        let reqId = try reader.readInt32()
        let orderId = try reader.readInt32()
        let contract = try IBWireContract.readClassicStandardFields(from: &reader, includePrimaryExch: false)
        let execId = try reader.readString()
        let time = try reader.readString()
        let acct = try reader.readString()
        let exch = try reader.readString()
        let side = try reader.readString()
        let shares = try reader.readOptionalDecimal()
        let price = try reader.readDouble()
        let permId = try reader.readInt64()
        let clientId = try reader.readInt32()
        let liq = (try reader.readInt()) != 0
        let cumQty = try reader.readOptionalDecimal()
        let avgPx = try reader.readDouble()
        let orderRef = try reader.readOptionalString()
        let evRule = try reader.readOptionalString()
        let evMult = try reader.readOptionalDouble()
        let modelCode = try reader.readOptionalString()
        let lastLiq = try reader.readOptionalInt32()
        let pendingRev = (serverVersion >= .pendingPriceRevision && reader.hasMore) ? try reader.readBool() : false
        let submitter = (serverVersion >= .submitter && reader.hasMore) ? try reader.readOptionalString() : nil
        let execution = IBWireExecution(
            orderId: orderId,
            execId: execId,
            time: time,
            acctNumber: acct,
            exchange: exch,
            side: side,
            shares: shares,
            price: price,
            permId: permId,
            clientId: clientId,
            isLiquidation: liq,
            cumQty: cumQty,
            avgPrice: avgPx,
            orderRef: orderRef,
            evRule: evRule,
            evMultiplier: evMult,
            modelCode: modelCode,
            lastLiquidity: (lastLiq == 0) ? nil : lastLiq,
            isPriceRevisionPending: pendingRev,
            submitter: submitter
        )
        return IBExecutionDetailsEvent(reqId: reqId, contract: contract, execution: execution)
    }
}

/// `EXECUTION_DATA_END` (`IN 55`).
public struct IBExecutionDetailsEndEvent: Sendable, Equatable, Hashable {
    public var reqId: Int32

    public init(reqId: Int32) {
        self.reqId = reqId
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        writer.writeInt32(fieldNumber: 1, reqId)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBExecutionDetailsEndEvent {
        var reqId: Int32 = IBWireSentinels.noValidId
        while let tag = try reader.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .varint): reqId = try reader.readInt32()
            default: try reader.skipField(wireType: tag.wireType)
            }
        }
        return IBExecutionDetailsEndEvent(reqId: reqId)
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) {
        writer.writeInt(1) // VERSION = 1
        writer.writeInt32(reqId)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBExecutionDetailsEndEvent {
        _ = try reader.readInt()
        return IBExecutionDetailsEndEvent(reqId: try reader.readInt32())
    }
}

/// `COMMISSION_AND_FEES_REPORT` (`IN 59`).
public struct IBCommissionAndFeesReportEvent: Sendable, Equatable, Hashable {
    public var report: IBWireCommissionReport

    public init(report: IBWireCommissionReport) {
        self.report = report
    }

    public func encodeProto(into writer: inout ProtoWriter) {
        report.encodeProto(into: &writer)
    }

    public static func decodeProto(from reader: inout ProtoReader) throws -> IBCommissionAndFeesReportEvent {
        IBCommissionAndFeesReportEvent(report: try IBWireCommissionReport.decodeProto(from: &reader))
    }

    public func encodeClassic(into writer: inout ClassicFieldWriter) throws {
        writer.writeInt(1) // VERSION = 1
        try writer.writeString(report.execId)
        try writer.writeDouble(report.commissionAndFees)
        try writer.writeString(report.currency)
        writer.writeOptionalDouble(report.realizedPNL)
        writer.writeOptionalDouble(report.bondYield)
        writer.writeInt(Int(report.yieldRedemptionDate ?? "") ?? 0)
    }

    public static func decodeClassic(from reader: inout ClassicFieldReader) throws -> IBCommissionAndFeesReportEvent {
        _ = try reader.readInt() // VERSION = 1
        let execId = try reader.readString()
        let comm = try reader.readDouble()
        let curr = try reader.readString()
        let realized = try reader.readOptionalDouble()
        let bondYield = try reader.readOptionalDouble()
        let redempInt = try reader.readOptionalInt()
        let redempStr = (redempInt == nil || redempInt == 0) ? nil : String(redempInt ?? 0)
        return IBCommissionAndFeesReportEvent(
            report: IBWireCommissionReport(
                execId: execId,
                commissionAndFees: comm,
                currency: curr,
                realizedPNL: realized,
                bondYield: bondYield,
                yieldRedemptionDate: redempStr
            )
        )
    }
}
