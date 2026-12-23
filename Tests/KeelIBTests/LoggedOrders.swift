import Foundation
import KeelDomain
import KeelStorage
@testable import KeelIB
import KeelWire

/// Gives the order messages of a log to `IBOrderRegistry` once more and says what each order was after each message, so that a fault
/// from a real Gateway becomes a test: put the lines of the log into a file, read them with `LogReader`, and look where the registry
/// goes another way than IBKR. Account numbers and notes are invented or hidden in a log, so nothing private gets into the test.
struct LoggedOrders {
    struct Step: CustomStringConvertible {
        let line: LogLine
        let id: String
        let status: IBOrderStatus
        let filled: Decimal?
        let limit: Double?
        let isFinished: Bool

        var description: String {
            "\(line.time) #\(line.number) \(line.event) \(id): \(status.rawValue), filled \(filled ?? 0)\(isFinished ? ", ended" : "")"
        }
    }

    private(set) var registry: IBOrderRegistry
    private(set) var steps: [Step] = []
    private var book = IBContractBook()

    init(_ lines: [LogLine], clientId: Int32, accountId: AccountNumber = "DU0000000") {
        registry = IBOrderRegistry(accountId: accountId)
        for line in lines {
            let now = line.moment
            let before = registry.entries
            switch (line.kind, line.event) {
            // What Keel sent is known before the first answer, as in the app. A preview is no order.
            case (.out, "placeOrder"):
                guard let orderId = line["orderId"]?.integer.flatMap(Int32.init(exactly:)), let wire = line["order"]?.fields,
                      wire["whatIf"]?.flag != true, registry.entry(clientId: clientId, orderId: orderId) == nil else { continue }
                _ = try? registry.register(
                    orderId: orderId, clientId: clientId, contract: Self.contract(line["contract"]?.fields), wire: Self.order(wire), book: book
                )
            case (.in, "openOrder"):
                _ = registry.apply(
                    IBOpenOrderEvent(
                        orderId: line.number32("orderId"), contract: Self.contract(line["contract"]?.fields), order: Self.order(line["order"]?.fields ?? [:]),
                        orderState: Self.state(line["orderState"]?.fields)
                    ), ownClientId: clientId, at: now, book: book
                )
            case (.in, "orderStatus"):
                _ = registry.apply(
                    IBOrderStatusEvent(
                        orderId: line.number32("orderId"), status: line["status"]?.text ?? "", filled: line.decimal("filled"),
                        remaining: line.decimal("remaining"), avgFillPrice: line["avgFillPrice"]?.number, permId: line["permId"]?.integer.map(Int64.init),
                        clientId: line["clientId"]?.integer.map { Int32($0) } ?? 0, whyHeld: line["whyHeld"]?.text
                    ), ownClientId: clientId, at: now, book: book
                )
            case (.in, "completedOrder"):
                _ = registry.apply(
                    IBCompletedOrderEvent(
                        contract: Self.contract(line["contract"]?.fields), order: Self.order(line["order"]?.fields ?? [:]),
                        orderState: Self.state(line["orderState"]?.fields)
                    ), at: now, book: book
                )
            case (.order, "refused"):
                guard let id = line["id"]?.text else { continue }
                _ = registry.reject(id, reason: line["why"]?.text ?? "", at: now, book: book)
            default: continue
            }
            for (id, entry) in registry.entries.sorted(by: { $0.key < $1.key }) {
                let old = before[id]
                guard old?.status != entry.status || old?.filled != entry.filled || old?.wire.lmtPrice != entry.wire.lmtPrice
                    || (old?.finished == nil) != (entry.finished == nil) else { continue }
                steps.append(Step(
                    line: line, id: id, status: entry.status, filled: entry.filled, limit: entry.wire.lmtPrice, isFinished: entry.finished != nil
                ))
            }
        }
    }

    /// The last state of an order, by its permanent number where it has one.
    var last: [String: String] {
        Dictionary(registry.entries.values.map { entry in
            (entry.permId.map(String.init) ?? entry.id, Self.say(entry))
        }) { $1 }
    }

    static func say(_ entry: IBOrderRegistry.Entry) -> String {
        "\(entry.contract.symbol) \(entry.wire.action) \(entry.wire.orderType) \(entry.wire.lmtPrice ?? 0) \(entry.status.rawValue) "
            + "\(entry.order?.filledQuantity ?? 0)/\(entry.order?.totalQuantity ?? 0) \(entry.finished?.outcome.rawValue ?? "open")"
    }

    // MARK: - From a line to a message

    private static func contract(_ fields: LogFields?) -> IBWireContract {
        IBWireContract(
            conId: fields?["conId"]?.integer.map { Int32($0) }, symbol: fields?["symbol"]?.text ?? "", secType: fields?["secType"]?.text ?? "STK",
            lastTradeDateOrContractMonth: fields?["lastTradeDateOrContractMonth"]?.text, strike: fields?["strike"]?.number, right: fields?["right"]?.text,
            multiplier: fields?["multiplier"]?.number, exchange: fields?["exchange"]?.text ?? "SMART", currency: fields?["currency"]?.text ?? "USD",
            localSymbol: fields?["localSymbol"]?.text, tradingClass: fields?["tradingClass"]?.text, lastTradeDate: fields?["lastTradeDate"]?.text
        )
    }

    private static func order(_ fields: LogFields) -> IBWireOrder {
        var order = IBWireOrder()
        order.clientId = fields["clientId"]?.integer.map { Int32($0) }
        order.orderId = fields["orderId"]?.integer.map { Int32($0) }
        order.permId = fields["permId"]?.integer.map(Int64.init)
        order.parentId = fields["parentId"]?.integer.map { Int32($0) }
        order.action = fields["action"]?.text ?? "BUY"
        order.totalQuantity = fields["totalQuantity"]?.number.map { Decimal($0) }
        order.filledQuantity = fields["filledQuantity"]?.number.map { Decimal($0) }
        order.orderType = fields["orderType"]?.text ?? "LMT"
        order.lmtPrice = fields["lmtPrice"]?.number
        order.auxPrice = fields["auxPrice"]?.number
        order.tif = fields["tif"]?.text
        order.ocaGroup = fields["ocaGroup"]?.text
        order.ocaType = fields["ocaType"]?.integer.map { Int32($0) }
        order.goodTillDate = fields["goodTillDate"]?.text
        order.goodAfterTime = fields["goodAfterTime"]?.text
        order.outsideRth = fields["outsideRth"]?.flag
        order.includeEarly = fields["includeEarly"]?.flag
        order.trailingPercent = fields["trailingPercent"]?.number
        order.trailStopPrice = fields["trailStopPrice"]?.number
        order.lmtPriceOffset = fields["lmtPriceOffset"]?.number
        order.percentOffset = fields["percentOffset"]?.number
        order.whatIf = fields["whatIf"]?.flag
        order.transmit = fields["transmit"]?.flag
        return order
    }

    private static func state(_ fields: LogFields?) -> IBWireOrderState {
        var state = IBWireOrderState()
        state.status = fields?["status"]?.text
        state.rejectReason = fields?["rejectReason"]?.text
        state.completedTime = fields?["completedTime"]?.text
        state.completedStatus = fields?["completedStatus"]?.text
        return state
    }
}

extension LogLine {
    var moment: Date { (try? Date(time, strategy: .iso8601.time(includingFractionalSeconds: true).timeZone(separator: .colon))) ?? .distantPast }

    fileprivate func number32(_ key: String) -> Int32 { Int32(truncatingIfNeeded: self[key]?.integer ?? 0) }
    fileprivate func decimal(_ key: String) -> Decimal? { self[key]?.number.map { Decimal($0) } }
}
