import Foundation

// What a line says about an order, a fill, a position, a price and the account. The same words everywhere, so that a line of
// the broker and a line of the order window can be laid beside each other.
extension LogFields {
    public init(order: Order) {
        self = LogFields(contract: order.contract).with([
            "id": order.id, "orderId": order.orderId, "permId": order.permId, "parentId": order.parentId, "group": order.ocaGroup,
            "client": order.clientId, "side": order.side, "type": order.orderType, "quantity": order.totalQuantity,
            "filled": order.filledQuantity, "limit": order.limitPrice, "aux": order.auxPrice, "averageFill": order.averageFillPrice,
            "tif": order.tif, "status": order.status, "whyHeld": order.whyHeld, "refusal": order.rejectReason
        ])
    }

    public init(request: BrokerOrderRequest) {
        self = [
            "side": request.side, "type": request.orderType, "quantity": request.quantity, "limit": request.limitPrice,
            "aux": request.auxPrice, "trailingPercent": request.trailingPercent, "trailStop": request.trailStopPrice,
            "limitOffset": request.limitPriceOffset, "percentOffset": request.percentOffset, "tif": request.tif,
            "goodTill": request.goodTillDate, "goodAfter": request.goodAfterTime, "hours": String(describing: request.tradingHours),
            "displaySize": request.displaySize, "allOrNone": request.allOrNone ? true : nil, "algo": request.algoStrategy,
            "conditions": request.conditions.isEmpty ? nil : request.conditions.count,
            "legs": request.comboLegs.isEmpty ? nil : request.comboLegs.count, "bracket": request.bracket.map { String(describing: $0) },
            "group": request.ocaGroup, "closes": request.closesPosition ? true : nil,
            "cancels": request.cancelsWorkingOrderIds.isEmpty ? nil : request.cancelsWorkingOrderIds
        ]
    }

    public init(patch: BrokerOrderPatch) {
        self = [
            "quantity": patch.quantity, "limit": patch.limitPrice, "stop": patch.stopPrice, "trigger": patch.triggerPrice,
            "trailing": patch.trailing.map { String(describing: $0) }, "initialStop": patch.initialStop,
            "limitOffset": patch.limitPriceOffset, "offset": patch.offsetValue, "priceCap": patch.priceCap,
            "noPriceCap": patch.removesPriceCap ? true : nil, "tif": patch.tif,
            "goodTill": patch.goodTillDate, "hours": patch.tradingHours.map { String(describing: $0) }, "displaySize": patch.displaySize
        ]
    }

    public init(preview: OrderWhatIfPreview) {
        self = [
            "marginChange": preview.initMarginChange, "marginAfter": preview.initMarginAfter, "commission": preview.commission,
            "commissionMax": preview.commissionMax, "warning": preview.warningText, "refusal": preview.rejectReason
        ]
    }

    public init(fill: OrderExecution) {
        self = LogFields(contract: fill.contract).with([
            "execId": fill.execId, "orderId": fill.orderId, "client": fill.clientId, "side": fill.side, "quantity": fill.quantity,
            "price": fill.price, "venue": fill.venue, "at": fill.timestamp, "commission": fill.commission, "realized": fill.realizedPnL,
            "tradeDate": fill.contract.sessionSchedule().tradeDate(at: fill.timestamp)
        ])
    }

    public init(quote: Quote) {
        self = [
            "last": quote.last, "bid": quote.bid, "ask": quote.ask, "feed": quote.feedKind.rawValue, "traded": quote.lastTradeTimestamp,
            "halted": quote.isHalted ? true : nil
        ]
    }

    public init(position: Position) {
        self = LogFields(contract: position.contract).with([
            "quantity": position.quantity, "average": position.averagePrice, "price": position.marketPrice, "dayPnL": position.dayPnL
        ])
    }

    public init(account: AccountFigures) {
        self = [
            "account": account.accountId, "netLiquidation": account.netLiquidation, "cash": account.cash, "dayPnL": account.dayPnL,
            "unrealized": account.unrealizedPnL, "realized": account.realizedPnL, "buyingPower": account.buyingPower,
            "initialMargin": account.initialMargin, "maintenanceMargin": account.maintenanceMargin, "asOf": account.asOfTimestamp
        ]
    }

    public init(connection: BrokerConnectionState) {
        switch connection {
        case .connected(let account, let mode, let serverVersion, let readOnly, let farms):
            let down = farms.filter { $0.connectivity != .connected }.map { "\($0.name) \($0.connectivity.rawValue)" }
            self = [
                "state": "connected", "account": account, "mode": mode, "serverVersion": serverVersion, "readOnly": readOnly,
                "farmsDown": down.isEmpty ? nil : down
            ]
        case .reconnecting(let lostAt, let attempt): self = ["state": "reconnecting", "lostAt": lostAt, "attempt": attempt]
        case .disconnected: self = ["state": "disconnected"]
        }
    }
}

extension KeelLog {
    /// What a broker tells by itself. What comes without end is counted for each contract and minute.
    public func event(_ event: BrokerEvent, now: @autoclosure () -> Date) {
        guard !isSilent else { return }
        func day(_ contract: Contract) -> LogFields { ["tradeDate": contract.sessionSchedule().tradeDate(at: now())] }
        switch event {
        case .connectionChanged(let state):
            if let account = state.accountId { learn(.account(account.text)) }
            write(.broker, "connection", LogFields(connection: state))
        case .outageRecovered(let summary):
            write(.broker, "outage-ended", [
                "lostAt": summary.lostAt, "restoredAt": summary.restoredAt, "attempts": summary.retryAttempts,
                "missedFills": summary.missedFillsCount, "linesKept": summary.subscriptionsPreservedByGateway
            ])
        case .nightlyRestart(let restartedAt, let reconnectedAt):
            write(.broker, "nightly-restart", ["restartedAt": restartedAt, "reconnectedAt": reconnectedAt])
        case .gatewayInfoUpdated(let info):
            if let account = info.accountId { learn(.account(account.text)) }
            writeWhenChanged(.broker, "gateway", of: "gateway", [
                "account": info.accountId, "mode": info.accountMode, "serverVersion": info.serverVersion, "client": info.clientId,
                "readOnly": info.isReadOnlyAPI, "farms": info.farms.map { "\($0.name) \($0.connectivity.rawValue)" },
                "sendsNothing": info.readOnlyReasons.isEmpty ? nil : info.readOnlyReasons.map { String(describing: $0) }.sorted(),
                "problem": info.problem.map { String(describing: $0) }, "hidesOrders": info.showsOrders ? nil : true
            ])
        case .accountUpdated(let account): count(.broker, "account", of: "account", LogFields(account: account))
        case .accountPnLUpdated(_, let pnl):
            count(.broker, "account-pnl", of: "account", ["dayPnL": pnl.dayPnL, "unrealized": pnl.unrealizedPnL, "realized": pnl.realizedPnL])
        case .positionsUpdated(let account, let positions):
            writeWhenChanged(.broker, "positions", of: "positions", [
                "account": account,
                "positions": positions.map {
                    LogFields(contract: $0.contract).with(["quantity": $0.quantity, "average": $0.averagePrice])
                }
            ])
        case .positionPnLUpdated(_, let id, let price, let dayPnL, let unrealized, let realized):
            count(.broker, "position-pnl", of: id, ["price": price, "dayPnL": dayPnL, "unrealized": unrealized, "realized": realized])
        case .orderUpdated(let order): write(.broker, "order", LogFields(order: order).with(day(order.contract)))
        case .ordersSnapshot(let account, let open, let completed):
            write(.broker, "orders", [
                "account": account,
                "open": open.map { ["orderId": $0.orderId, "status": $0.status, "filled": $0.filledQuantity] as LogFields },
                "completed": completed.map { ["orderId": $0.order.orderId, "outcome": $0.outcome.rawValue] as LogFields }
            ])
        case .unshownOrdersUpdated(let account, let orders):
            write(.broker, "unshown-orders", [
                "account": account,
                "orders": orders.map {
                    ["permId": $0.permId, "symbol": $0.symbol, "kind": String(describing: $0.contractKind), "status": $0.status] as LogFields
                }
            ])
        case .orderRejected(let account, let id, let code, let reason):
            write(.broker, "order-rejected", ["account": account, "id": id, "code": code, "reason": reason])
        case .orderChangeRefused(let account, let id, let code, let reason):
            write(.broker, "change-refused", ["account": account, "id": id, "code": code, "reason": reason])
        case .orderCancelRefused(let account, let id, let code, let reason):
            write(.broker, "cancel-refused", ["account": account, "id": id, "code": code, "reason": reason])
        case .orderNotice(let account, let id, let code, let message, let at):
            write(.broker, "order-notice", ["account": account, "id": id, "code": code, "message": message, "at": at])
        case .exerciseAnswered(let account, let exercise, let code, let message, let isRefused):
            write(.broker, "exercise-answered", LogFields(contract: exercise.contract).with([
                "account": account, "action": exercise.action.rawValue, "quantity": exercise.quantity, "code": code, "message": message,
                "isRefused": isRefused
            ]))
        case .marginWarning(let account, let message, let at):
            write(.broker, "margin-warning", ["account": account, "message": message, "at": at])
        case .sentOrderResolved(let account, let id, let isChange, let hasArrived, let order):
            write(.broker, "answer-came", ["account": account, "id": id, "isChange": isChange, "hasArrived": hasArrived, "status": order?.status])
        case .executionRecorded(let fill): write(.broker, "fill", LogFields(fill: fill))
        case .executionUpdated(let fill): write(.broker, "fill-again", LogFields(fill: fill))
        case .orderCancelled(let account, let id, let reason, let at):
            write(.broker, "order-cancelled", ["account": account, "id": id, "reason": reason, "at": at])
        case .quoteUpdated(let id, let quote): count(.broker, "quote", of: id, LogFields(quote: quote))
        case .depthUpdated(let id, let book):
            count(.broker, "book", of: id, ["bid": book.bids.first?.price, "ask": book.asks.first?.price, "rows": book.bids.count + book.asks.count])
        case .tradePrint(let id, let print): count(.broker, "print", of: id, ["price": print.price, "size": print.size])
        case .liveBarUpdated(let contract, let interval, let extendedHours, let bar):
            count(.broker, "candle", of: "\(contract.id) \(interval.rawValue)\(extendedHours ? "" : " regular")", [
                "begins": bar.timestamp, "close": bar.close, "volume": bar.volume
            ])
        case .optionGreeksUpdated(let contract, let greeks): count(.broker, "greeks", of: contract.id, ["delta": greeks.delta])
        case .headlineReceived(let headline):
            // The headline itself stays out: only which one it is.
            write(.broker, "headline", ["newsId": headline.id, "provider": headline.providerCode, "symbols": headline.relatedSymbols])
        case .bulletinReceived(let bulletin): write(.broker, "bulletin", ["bulletinId": bulletin.id, "at": bulletin.timestamp])
        case .dataBudgetUpdated(let budget):
            count(.broker, "budget", of: "budget", [
                "lines": budget.marketDataLinesUsed, "of": budget.marketDataLinesLimit, "books": budget.depthLinesUsed,
                "tapes": budget.tickByTickStreamsUsed, "history": budget.historyRequestsLast10Min
            ])
            if budget.marketDataLinesUsed > budget.marketDataLinesLimit {
                write(.fault, "more-lines-than-the-budget", [
                    "lines": budget.marketDataLinesUsed, "budget": budget.marketDataLinesLimit
                ], atMostPerMinute: 1)
            }
        case .marketLineChanged(let id, let line, let hasLine):
            write(.broker, hasLine ? "line-back" : "line-lost", ["contract": id, "line": String(describing: line)])
        case .marketLineRefused(let id, let line, let code, let message):
            write(.broker, message == nil ? "line-given" : "line-refused", [
                "contract": id, "line": String(describing: line), "code": code, "message": message
            ])
        case .brokerNotice(let code, let message, let at): write(.broker, "notice", ["code": code, "message": message, "at": at])
        }
    }
}
