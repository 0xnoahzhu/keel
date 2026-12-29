import Foundation

/// What kind of contract an order Keel does not show is for (`IBWireContract.secType`, `A230`).
public enum UnshownContractKind: Sendable, Hashable, Codable {
    case stock
    case option
    case combo
    case future
    case futureOption
    case forex
    case bond
    case crypto
    case fund
    case warrant
    case commodity
    case cfd
    case other(String)

    public init(ibSecType raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "STK": self = .stock
        case "OPT": self = .option
        case "BAG": self = .combo
        case "FUT", "CONTFUT": self = .future
        case "FOP": self = .futureOption
        case "CASH": self = .forex
        case "BOND", "BILL": self = .bond
        case "CRYPTO": self = .crypto
        case "FUND": self = .fund
        case "WAR", "IOPT": self = .warrant
        case "CMDTY": self = .commodity
        case "CFD": self = .cfd
        case let other: self = .other(other)
        }
    }
}

/// Who placed an order Keel does not show, inferred from IBKR's client and order ids (`OrderOwnership`).
public enum UnshownOrderPlacer: Sendable, Hashable, Codable {
    /// Placed in TWS, IBKR Mobile, or Client Portal (`orderId == 0`).
    case ibkrApp
    /// Placed by an API client with its own `clientId` and non-zero `orderId`.
    case apiClient(Int)
}

/// An open order reported by IB Gateway that Keel does not show in Orders (for example, a contract outside Keel's
/// scope such as futures, FX, bonds, crypto, or non-US stocks, or an order Keel cannot represent such as a
/// cash-quantity order). Kept by `permId` per account so `Cancel All` names everything `reqGlobalCancel` cancels (`A230`).
public struct UnshownOrder: Identifiable, Sendable, Hashable, Codable {
    public var id: String { "perm-\(permId)" }
    public let permId: Int
    public let accountId: AccountNumber
    public let symbol: String
    public let localSymbol: String?
    public let currency: String?
    public let contractKind: UnshownContractKind
    public let side: OrderSide?
    public let totalQuantity: Decimal?
    public let cashQuantity: Double?
    public let clientId: Int
    public let orderId: Int
    public let status: IBOrderStatus

    public init(
        permId: Int,
        accountId: AccountNumber,
        symbol: String,
        localSymbol: String? = nil,
        currency: String? = nil,
        contractKind: UnshownContractKind,
        side: OrderSide? = nil,
        totalQuantity: Decimal? = nil,
        cashQuantity: Double? = nil,
        clientId: Int = 0,
        orderId: Int = 0,
        status: IBOrderStatus = .submitted
    ) {
        self.permId = permId
        self.accountId = accountId
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLocal = localSymbol?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.localSymbol = (trimmedLocal?.isEmpty == false) ? trimmedLocal : nil
        let trimmedCurrency = currency?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.currency = (trimmedCurrency?.isEmpty == false) ? trimmedCurrency : nil
        self.contractKind = contractKind
        self.side = side
        if let totalQuantity, !totalQuantity.isNaN, totalQuantity > 0 {
            self.totalQuantity = totalQuantity
        } else {
            self.totalQuantity = nil
        }
        if let cashQuantity, cashQuantity.isFinite, cashQuantity > 0 {
            self.cashQuantity = cashQuantity
        } else {
            self.cashQuantity = nil
        }
        self.clientId = clientId
        self.orderId = orderId
        self.status = status
    }

    public var isWorking: Bool { status.isWorking }

    public var placedBy: UnshownOrderPlacer {
        orderId == 0 ? .ibkrApp : .apiClient(clientId)
    }

    public func isPlacedByKeel(clientId ownClientId: Int) -> Bool {
        clientId == ownClientId && orderId != 0
    }

    public func withStatus(_ status: IBOrderStatus) -> UnshownOrder {
        UnshownOrder(
            permId: permId,
            accountId: accountId,
            symbol: symbol,
            localSymbol: localSymbol,
            currency: currency,
            contractKind: contractKind,
            side: side,
            totalQuantity: totalQuantity,
            cashQuantity: cashQuantity,
            clientId: clientId,
            orderId: orderId,
            status: status
        )
    }

    /// True when two records name the same unshown order with the same user-visible details (ignoring transient status transitions).
    public func hasSameDescription(as other: UnshownOrder) -> Bool {
        permId == other.permId
            && accountId == other.accountId
            && symbol == other.symbol
            && localSymbol == other.localSymbol
            && currency == other.currency
            && contractKind == other.contractKind
            && side == other.side
            && totalQuantity == other.totalQuantity
            && cashQuantity == other.cashQuantity
            && clientId == other.clientId
            && orderId == other.orderId
    }
}
