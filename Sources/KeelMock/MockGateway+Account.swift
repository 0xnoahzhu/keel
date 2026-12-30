import Foundation
import KeelDomain

/// The account, its positions, orders and fills.
extension MockGateway {
    // MARK: - Figures

    /// The account as it is worth now. The scenario's figures hold at its moment; what changed since then is added to them.
    public struct Figures: Sendable {
        public var money: [String: Double] = [:]
        public var daily = 0.0
        public var unrealized = 0.0
        public var realized = 0.0
        public var stock = 0.0
        public var option = 0.0
        public var cash = 0.0
    }

    private func worth(_ position: WirePosition, _ price: Double) -> Double {
        let multiplier = market.instrument(position.conId)?.option?.multiplier ?? 1.0
        return NSDecimalNumber(decimal: position.quantity).doubleValue * price * multiplier
    }

    public var figures: Figures {
        var result = Figures()
        var (stockBefore, optionBefore, stockGrossBefore, optionGrossBefore) = (0.0, 0.0, 0.0, 0.0)
        for position in market.positions {
            guard let instrument = market.instrument(position.conId) else { continue }
            let value = worth(position, instrument.openingLast)
            if instrument.kind == .option {
                optionBefore += value
                optionGrossBefore += abs(value)
            } else {
                stockBefore += value
                stockGrossBefore += abs(value)
            }
        }
        var (stockGross, optionGross) = (0.0, 0.0)
        for position in book.positions {
            guard let instrument = market.instrument(position.conId, at: clock.now) else { continue }
            let value = worth(position, instrument.quote.mark)
            if instrument.kind == .option {
                result.option += value
                optionGross += abs(value)
            } else {
                result.stock += value
                stockGross += abs(value)
            }
            result.unrealized += value - NSDecimalNumber(decimal: position.quantity).doubleValue * position.averageCost
        }
        result.realized = book.realizedToday
        let conIds = Set(book.positions.map(\.conId)).union(todaysFills.map(\.conId))
        result.daily = conIds.sorted().reduce(0) { $0 + daily($1) }

        var money = market.account.money
        result.cash = (money["TotalCashValue"] ?? 0) + book.cash
        let stockChange = result.stock - stockBefore
        let optionChange = result.option - optionBefore
        let stockGrossChange = stockGross - stockGrossBefore
        let optionGrossChange = optionGross - optionGrossBefore
        let change = book.cash + stockChange + optionChange
        // A made-up but steady margin model: 30 % of the shares at first, 25 % to keep them.
        let (initial, maintenance) = (stockGrossChange * 0.30, stockGrossChange * 0.25)
        for (tag, by) in [
            ("NetLiquidation", change), ("EquityWithLoanValue", change), ("TotalCashValue", book.cash), ("SettledCash", book.cash),
            ("GrossPositionValue", stockGrossChange + optionGrossChange), ("InitMarginReq", initial), ("MaintMarginReq", maintenance),
            ("AvailableFunds", change - initial), ("ExcessLiquidity", change - maintenance), ("BuyingPower", 4 * (change - initial)),
            ("LookAheadInitMarginReq", initial), ("LookAheadMaintMarginReq", maintenance),
            ("LookAheadAvailableFunds", change - initial), ("LookAheadExcessLiquidity", change - maintenance)
        ] { money[tag] = WireNumber.rounded((money[tag] ?? 0) + by) }
        result.money = money
        result.unrealized = WireNumber.rounded(result.unrealized)
        result.realized = WireNumber.rounded(result.realized)
        result.daily = WireNumber.rounded(result.daily)
        return result
    }

    private var todaysFills: [WireFill] {
        let today = market.calendar.tradeDate(at: clock.now)
        return book.fills.filter { market.calendar.tradeDate(at: $0.at) == today }
    }

    /// The day's profit in one instrument: what is held now and was traded today, against the close before.
    private func daily(_ conId: Int) -> Double {
        guard let instrument = market.instrument(conId, at: clock.now) else { return 0 }
        let units = instrument.option?.multiplier ?? 1.0
        let held = NSDecimalNumber(decimal: book.position(conId)?.quantity ?? 0).doubleValue
        var (traded, paid) = (0.0, 0.0)
        for fill in todaysFills where fill.conId == conId {
            let shares = NSDecimalNumber(decimal: fill.isBuy ? fill.shares : -fill.shares).doubleValue
            traded += shares
            paid += shares * fill.price
        }
        return WireNumber.rounded(units * (held * instrument.quote.mark - (held - traded) * instrument.quote.close - paid))
    }

    // MARK: - Messages

    func position(_ position: WirePosition) -> WireMessage {
        let instrument = market.instrument(position.conId, at: clock.now)
        return WireMessage("Position", [
            "account": market.accountId, "contract": instrument?.contract(exchange: instrument?.listing ?? "", withListing: false),
            "position": position.quantity, "avgCost": position.averageCost
        ])
    }

    func groupPosition(_ position: WirePosition, _ reqId: Int) -> WireMessage {
        let instrument = market.instrument(position.conId, at: clock.now)
        return WireMessage("PositionMulti", [
            "reqId": reqId, "account": market.accountId, "contract": instrument?.contract(exchange: instrument?.listing ?? "", withListing: false),
            "position": position.quantity, "avgCost": position.averageCost, "modelCode": ""
        ])
    }

    private func portfolio(_ position: WirePosition) -> WireMessage? {
        guard let instrument = market.instrument(position.conId, at: clock.now) else { return nil }
        let value = worth(position, instrument.quote.mark)
        let paid = NSDecimalNumber(decimal: position.quantity).doubleValue * position.averageCost
        let realized = todaysFills.filter { $0.conId == position.conId }.reduce(0) { $0 + ($1.realized ?? 0) }
        return WireMessage("PortfolioValue", [
            "contract": instrument.contract(exchange: "", withListing: true), "position": position.quantity, "marketPrice": instrument.quote.mark,
            "marketValue": WireNumber.rounded(value), "averageCost": position.averageCost, "unrealizedPNL": WireNumber.rounded(value - paid),
            "realizedPNL": WireNumber.rounded(realized), "accountName": market.accountId
        ])
    }

    private func plainValue(for tag: String, _ now: Figures) -> String? {
        if tag == "Leverage-S" {
            let liquidation = now.money["NetLiquidation"] ?? 0
            let gross = max(0, now.money["GrossPositionValue"] ?? 0)
            return liquidation > 0 ? WireNumber.money(gross / liquidation) : "0.00"
        }
        return market.account.plain[tag]
    }

    /// Key, value and currency of every account value, in the forms of `reqAccountUpdates`.
    private var accountRows: [(key: String, value: String, currency: String)] {
        let now = figures
        var rows: [(key: String, value: String, currency: String)] = [("AccountCode", market.accountId, "")]
        for tag in market.account.plain.keys.sorted() { rows.append((tag, plainValue(for: tag, now) ?? "", "")) }
        for tag in now.money.keys.sorted() { rows.append((tag, WireNumber.money(now.money[tag] ?? 0), market.account.currency)) }
        for (key, value) in ledger(now) {
            rows.append((key, value, "BASE"))
            rows.append((key, value, market.account.currency))
        }
        for currency in market.account.otherCurrencies {
            for (key, _) in ledger(now) { rows.append((key, key == "ExchangeRate" ? "1.1642" : "0.00", currency)) }
        }
        return rows
    }

    /// The figures a Gateway gives per currency. The account holds one currency only, so the total (`BASE`) is the same.
    private func ledger(_ now: Figures) -> [(String, String)] {
        [
            ("AccruedCash", WireNumber.money(now.money["AccruedCash"] ?? 0)), ("CashBalance", WireNumber.money(now.cash)),
            ("ExchangeRate", "1.00"), ("NetLiquidationByCurrency", WireNumber.money(now.money["NetLiquidation"] ?? 0)),
            ("OptionMarketValue", WireNumber.money(now.option)), ("RealizedPnL", WireNumber.money(now.realized)),
            ("StockMarketValue", WireNumber.money(now.stock)), ("TotalCashBalance", WireNumber.money(now.cash)),
            ("UnrealizedPnL", WireNumber.money(now.unrealized))
        ]
    }

    /// The figures of an account with cash and nothing else.
    private func cashRows(_ cash: Double) -> [(tag: String, value: String)] {
        let full: Set = [
            "NetLiquidation", "EquityWithLoanValue", "TotalCashValue", "SettledCash", "AvailableFunds", "ExcessLiquidity", "LookAheadAvailableFunds",
            "LookAheadExcessLiquidity"
        ]
        return figures.money.keys.sorted().map { tag in
            (tag, WireNumber.money(full.contains(tag) ? cash : tag == "BuyingPower" ? cash * 4 : 0))
        }
    }

    /// One account at a time is followed: whoever asks for another one hears no more of this.
    private func sendCashAccount(_ number: String, _ cash: Double, to id: Int) {
        sessions[id]?.followsAccount = false
        func row(_ key: String, _ value: String, _ currency: String) {
            send(WireMessage("AccountValue", ["key": key, "value": value, "currency": currency, "accountName": number]), to: id)
        }
        row("AccountCode", number, "")
        let plain = market.plainOfCashAccount()
        for tag in plain.keys.sorted() { row(tag, plain[tag] ?? "", "") }
        for (tag, value) in cashRows(cash) { row(tag, value, market.account.currency) }
        send(WireMessage("AccountUpdateTime", ["timeStamp": WireTime.text(clock.now, "HH:mm", "US/Eastern")]), to: id)
        send(WireMessage("AccountDataEnd", ["accountName": number]), to: id)
    }

    func followAccount(_ isOn: Bool, _ number: String, on id: Int) {
        if isOn, let account = market.cashAccounts.first(where: { $0.number == number }) {
            return sendCashAccount(number, account.cash, to: id)
        }
        guard isOn else {
            sessions[id]?.followsAccount = false
            refuse(id, -1, 2100, "API client has been unsubscribed from account data.")
            return
        }
        sessions[id]?.followsAccount = true
        sendAccount(to: id)
    }

    private func sendAccount(to id: Int) {
        for row in accountRows {
            send(WireMessage("AccountValue", [
                "key": row.key, "value": row.value, "currency": row.currency, "accountName": market.accountId
            ]), to: id)
        }
        for position in book.positions { if let message = portfolio(position) { send(message, to: id) } }
        send(WireMessage("AccountUpdateTime", ["timeStamp": WireTime.text(clock.now, "HH:mm", "US/Eastern")]), to: id)
        send(WireMessage("AccountDataEnd", ["accountName": market.accountId]), to: id)
    }

    /// The summary leaves out what a real one left out, and names the rows of the ledger `$LEDGER-CashBalance` and so on.
    func sendSummary(_ reqId: Int, to id: Int) {
        guard let tags = sessions[id]?.summaries[reqId] else { return }
        let now = figures
        func row(_ tag: String, _ value: String, _ currency: String) {
            send(WireMessage("AccountSummary", [
                "reqId": reqId, "account": market.accountId, "tag": tag, "value": value, "currency": currency
            ]), to: id)
        }
        for tag in tags {
            if tag.hasPrefix("$LEDGER") {
                for (key, value) in ledger(now) { row("$LEDGER-\(key)", value, "BASE") }
            } else if market.account.missingInSummary.contains(tag) {
                continue
            } else if let amount = now.money[tag] {
                row(tag, WireNumber.money(amount), market.account.currency)
            } else if let text = plainValue(for: tag, now) {
                row(tag, text, "")
            }
        }
        // The group "All" is every account of the sign-in.
        for account in market.cashAccounts {
            for (tag, value) in market.plainOfCashAccount().sorted(by: { $0.key < $1.key })
            where tags.contains(tag) && !market.account.missingInSummary.contains(tag) {
                send(WireMessage("AccountSummary", ["reqId": reqId, "account": account.number, "tag": tag, "value": value, "currency": ""]), to: id)
            }
            for (tag, value) in cashRows(account.cash) where tags.contains(tag) && !market.account.missingInSummary.contains(tag) {
                send(WireMessage("AccountSummary", [
                    "reqId": reqId, "account": account.number, "tag": tag, "value": value, "currency": market.account.currency
                ]), to: id)
            }
        }
        send(WireMessage("AccountSummaryEnd", ["reqId": reqId]), to: id)
    }

    func sendAccountGroup(_ reqId: Int, to id: Int, isLedgerOnly: Bool) {
        for row in accountRows where !isLedgerOnly || !row.currency.isEmpty {
            send(WireMessage("AccountUpdateMulti", [
                "reqId": reqId, "account": market.accountId, "modelCode": "", "key": row.key, "value": row.value, "currency": row.currency
            ]), to: id)
        }
        send(WireMessage("AccountUpdateMultiEnd", ["reqId": reqId]), to: id)
    }

    func sendProfit(_ reqId: Int, to id: Int, onlyNew: Bool = false) {
        guard !holdsBackProfit else { return }
        let now = figures
        sendProfit(WireMessage("PnL", [
            "reqId": reqId, "dailyPnL": now.daily, "unrealizedPnL": now.unrealized, "realizedPnL": now.realized
        ]), reqId, to: id, onlyNew: onlyNew)
    }

    private func sendProfit(_ message: WireMessage, _ reqId: Int, to id: Int, onlyNew: Bool) {
        guard !onlyNew || sessions[id]?.toldProfits[reqId] != message else { return }
        sessions[id]?.toldProfits[reqId] = message
        send(message, to: id)
    }

    /// The realized figure of one position is not given: it comes as the number that means "no value".
    func sendSingleProfit(_ reqId: Int, _ conId: Int, to id: Int, onlyNew: Bool = false) {
        guard let instrument = market.instrument(conId, at: clock.now) else {
            refuse(id, reqId, 2150, "Invalid position trade derived value")
            return
        }
        let position = book.position(conId) ?? WirePosition(conId: conId, quantity: 0, averageCost: 0)
        let value = worth(position, instrument.quote.mark)
        sendProfit(WireMessage("PnLSingle", [
            "reqId": reqId, "position": position.quantity, "dailyPnL": daily(conId),
            "unrealizedPnL": WireNumber.rounded(value - NSDecimalNumber(decimal: position.quantity).doubleValue * position.averageCost),
            "realizedPnL": WireNumber.unset, "value": WireNumber.rounded(value)
        ]), reqId, to: id, onlyNew: onlyNew)
    }

    /// Profit and loss follow every price and every fill. While nothing moves IB says nothing: on a closed day not one message in a
    /// quarter of an hour.
    func tellProfits() {
        for id in sessions.keys.sorted() {
            for reqId in (sessions[id]?.profits ?? []).sorted() { sendProfit(reqId, to: id, onlyNew: true) }
            for (reqId, conId) in (sessions[id]?.singleProfits ?? [:]).sorted(by: { $0.key < $1.key }) { sendSingleProfit(reqId, conId, to: id, onlyNew: true) }
        }
    }

    // MARK: - Orders on the wire

    func orderMessage(_ booked: WireBookedOrder) -> WireMessage {
        var state = WireMessage("OrderState", ["status": booked.status])
        if booked.status == "Filled", let commission = booked.commission {
            state.set("commissionAndFees", commission)
            state.set("commissionAndFeesCurrency", "USD")
        }
        return WireMessage("OpenOrder", ["orderId": booked.orderId ?? 0, "contract": booked.contract, "order": WireOrderBookEngine.reported(booked.order), "orderState": state])
    }

    func statusMessage(_ booked: WireBookedOrder) -> WireMessage {
        WireMessage("OrderStatus", [
            "orderId": booked.orderId ?? 0, "status": booked.status, "filled": booked.filled, "remaining": booked.remaining,
            "avgFillPrice": booked.averagePrice, "permId": booked.permId, "parentId": booked.order.integer("parentId") ?? 0,
            "lastFillPrice": booked.lastPrice, "clientId": booked.clientId ?? 0, "whyHeld": booked.whyHeld, "mktCapPrice": booked.priceCap
        ])
    }

    private func executionMessage(_ fill: WireFill, _ reqId: Int) -> WireMessage {
        WireMessage("ExecutionDetails", ["reqId": reqId, "contract": fill.contract, "execution": WireMessage("Execution", [
            "orderId": fill.orderId, "execId": fill.execution, "time": WireTime.stamp(fill.at), "acctNumber": market.accountId,
            "exchange": fill.venue, "side": fill.isBuy ? "BOT" : "SLD", "shares": fill.shares, "price": fill.price, "permId": fill.permId,
            "clientId": fill.clientId, "isLiquidation": fill.isLiquidation, "cumQty": fill.cumulative, "avgPrice": fill.averagePrice,
            "orderRef": fill.orderRef.isEmpty ? nil : fill.orderRef, "lastLiquidity": fill.liquidity
        ])])
    }

    private func commissionMessage(_ fill: WireFill) -> WireMessage {
        // An opening fill has no realized figure at all.
        WireMessage("CommissionAndFeesReport", [
            "execId": fill.execution, "commissionAndFees": fill.commission, "currency": "USD", "realizedPNL": fill.realized
        ])
    }

    func tellCommission(_ fill: WireFill) {
        for id in listeners(of: fill.clientId) { send(commissionMessage(fill), to: id) }
    }

    /// What Keel is not told of an order whose answer is lost. The lists have it all the same.
    private func isKeptQuiet(_ effect: WireOrderBookEngine.Effect) -> Bool {
        guard !quietOrders.isEmpty else { return false }
        func isQuiet(_ clientId: Int?, _ orderId: Int?) -> Bool {
            guard let clientId, let orderId else { return false }
            return quietOrders.contains(QuietOrder(clientId: clientId, orderId: orderId))
        }
        return switch effect {
        case .order(let booked), .status(let booked): isQuiet(booked.clientId, booked.orderId)
        case .execution(let fill), .commission(let fill): isQuiet(fill.clientId, fill.orderId)
        case .error(let clientId, let orderId, _, _): isQuiet(clientId, orderId)
        case .preview, .position, .later: false
        }
    }

    /// Sessions that hear about an order: the client that placed it, and the master client when the settings name one.
    private func listeners(of clientId: Int?) -> [Int] {
        let master = market.settings.group("api")?.group("settings")?.integer("masterClientId")
        return sessions.values.filter { $0.clientId != nil && ($0.clientId == clientId || $0.clientId == master) }.map(\.id).sorted()
    }

    /// Says what the order book decided.
    func carryOut(_ effects: [WireOrderBookEngine.Effect]) {
        guard !isServerLost else { return untold += effects }
        for effect in effects where !isKeptQuiet(effect) {
            switch effect {
            case .order(let booked):
                for id in listeners(of: booked.clientId) {
                    send(orderMessage(booked), to: id)
                    send(statusMessage(booked), to: id)
                }
            case .status(let booked):
                for id in listeners(of: booked.clientId) { send(statusMessage(booked), to: id) }
            case .preview(let clientId, let message):
                for id in listeners(of: clientId) { send(message, to: id) }
            case .error(let clientId, let orderId, let code, let text):
                for id in listeners(of: clientId) { refuse(id, orderId, code, text) }
            case .execution(let fill):
                for id in listeners(of: fill.clientId) { send(executionMessage(fill, -1), to: id) }
            case .commission(let fill):
                if timing.commission > 0 { later(timing.commission, .commission(fill)) } else { tellCommission(fill) }
            case .position(let conId):
                tellPosition(conId)
            case .later(let pause, let step):
                let seconds = switch pause {
                case .previewMargins: timing.previewMargins
                case .previewRefusal: timing.previewRefusal
                case .refusal: timing.refusal
                case .change: timing.change
                case .cancellation: timing.cancellation
                case .cost: timing.cost
                }
                later(seconds, .book(step))
            }
        }
    }

    /// Everybody who follows positions hears of a change, whoever traded. A position with nothing left is told once with 0.
    private func tellPosition(_ conId: Int) {
        let position = book.position(conId) ?? WirePosition(conId: conId, quantity: 0, averageCost: 0)
        for id in sessions.keys.sorted() {
            guard let session = sessions[id] else { continue }
            if session.followsPositions { send(self.position(position), to: id) }
            for reqId in session.positionGroups.sorted() { send(groupPosition(position, reqId), to: id) }
            if session.followsAccount, let message = portfolio(position) { send(message, to: id) }
        }
        book.forgetEmptyPositions()
        tellProfits()
    }

    // MARK: - Requests about orders

    func placeOrder(_ request: WireMessage, on id: Int) {
        let orderId = request.integer("orderId") ?? 0
        guard !isReadOnly else {
            refuse(id, orderId, 321, Self.readOnlyText)
            return
        }
        guard let contract = request.group("contract"), let order = request.group("order"), let session = sessions[id] else {
            wireFaults.append("PlaceOrderRequest without contract or order")
            return
        }
        if losesNextAnswer, !order.flag("whatIf") {
            losesNextAnswer = order.has("transmit") && !order.flag("transmit")
            quietOrders.insert(QuietOrder(clientId: session.clientId ?? 0, orderId: orderId))
        }
        if request.has("attachedOrders") { wireFaults.append("The mock gateway does not know attached orders") }
        // The margins of a preview start from the figures of this moment, and from those of the account the order names (`A92`).
        var now = market
        if let account = market.cashAccounts.first(where: { $0.number == order.text("account") }) {
            now.account.money = Dictionary(cashRows(account.cash).map { ($0.tag, Double($0.value) ?? 0) }) { first, _ in first }
        } else {
            now.account.money.merge(figures.money) { _, live in live }
        }
        carryOut(book.place(
            orderId: orderId, clientId: session.clientId ?? 0, contract: contract, order: order, in: now,
            serverVersion: session.version, at: clock.now
        ))
    }

    func cancelOrder(_ orderId: Int, on id: Int) {
        guard !isReadOnly else {
            refuse(id, orderId, 321, Self.readOnlyText)
            return
        }
        carryOut(book.cancel(orderId: orderId, clientId: sessions[id]?.clientId ?? 0, at: clock.now))
    }

    /// Hits every order of the login, whoever placed it.
    func cancelEverything(on id: Int) {
        guard !isReadOnly else {
            refuse(id, -1, 321, Self.readOnlyText)
            return
        }
        for permId in book.working.map(\.permId) { carryOut(book.cancel(permId: permId, at: clock.now)) }
    }

    /// The client's own orders. A Gateway sends them on every connection before anything is asked. Orders have no text form in
    /// this mock, so a client below server version 203 gets the end alone.
    func sendOwnOrders(to id: Int) {
        guard let session = sessions[id], !holdsBackOrders else { return }
        if session.version >= 203 {
            for booked in book.working where booked.clientId == session.clientId {
                send(orderMessage(booked), to: id)
                send(statusMessage(booked), to: id)
            }
        }
        send(WireMessage("OpenOrdersEnd"), to: id)
    }

    func sendAllOrders(to id: Int) {
        guard !holdsBackOrders else { return }
        for booked in book.working {
            send(orderMessage(booked), to: id)
            send(statusMessage(booked), to: id)
        }
        send(WireMessage("OpenOrdersEnd"), to: id)
    }

    /// Orders that ended today. A filled one tells what was filled and not what was asked; a cancelled one the other way round.
    func sendFinishedOrders(to id: Int, isDelayed: Bool = false) {
        guard !isReadOnly else {
            // A real Gateway refuses this with the number -1, not with that of a request.
            refuse(id, -1, 321, Self.readOnlyText)
            return
        }
        guard !holdsBackFinishedOrders else {
            waitingForFinishedOrders.insert(id)
            return
        }
        if !isDelayed, finishedOrdersDelay > 0 {
            later(finishedOrdersDelay, .finishedOrders(session: id))
            return
        }
        waitingForFinishedOrders.remove(id)
        for booked in book.finished {
            var order = booked.order
            order.set("totalQuantity", booked.status == "Filled" ? nil : booked.quantity)
            order.set("filledQuantity", booked.filled > 0 ? booked.filled : nil)
            var state = WireMessage("OrderState", ["status": booked.status, "completedStatus": booked.completedStatus])
            if let at = booked.completedAt { state.set("completedTime", WireTime.stamp(at)) }
            if let commission = booked.commission {
                state.set("commissionAndFees", commission)
                state.set("commissionAndFeesCurrency", "USD")
            }
            send(WireMessage("CompletedOrder", ["contract": booked.contract, "order": order, "orderState": state]), to: id)
        }
        send(WireMessage("CompletedOrdersEnd"), to: id)
    }

    /// Fills of all clients, each with its commission report. Only today's, whatever the filter asks for.
    func sendExecutions(_ filter: WireMessage?, _ reqId: Int, to id: Int, isDelayed: Bool = false) {
        guard !holdsBackFills else {
            waitingForFills.append((session: id, reqId: reqId, filter: filter))
            return
        }
        if !isDelayed, fillsDelay > 0 {
            later(fillsDelay, .executions(session: id, reqId: reqId, filter: filter))
            return
        }
        for fill in todaysFills {
            if let filter {
                if let client = filter.integer("clientId"), client != 0, client != fill.clientId { continue }
                let symbol = filter.text("symbol")
                if !symbol.isEmpty, symbol != fill.contract.text("symbol") { continue }
                let side = filter.text("side")
                if !side.isEmpty, side.hasPrefix("B") != fill.isBuy { continue }
                if let since = WireTime.date(from: filter.text("time")), fill.at < since { continue }
            }
            send(executionMessage(fill, reqId), to: id)
            // The whole of a combination has no costs of its own.
            if fill.conId != 0, clock.now >= fill.at.addingTimeInterval(timing.commission) { send(commissionMessage(fill), to: id) }
        }
        send(WireMessage("ExecutionDetailsEnd", ["reqId": reqId]), to: id)
    }

    func exercise(_ request: WireMessage, on id: Int) {
        let orderId = request.integer("orderId") ?? 0
        guard !isReadOnly else {
            refuse(id, orderId, 321, Self.readOnlyText)
            return
        }
        guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), orderId, on: id) else { return }
        guard book.takesNumber(orderId, of: sessions[id]?.clientId ?? 0) else { return refuse(id, orderId, 103, "Duplicate order id") }
        guard let held = book.position(instrument.id)?.quantity, held > 0 else {
            refuse(id, orderId, 322, "Error processing request.-'bO' : cause - No unlapsed long position exists in this option in account \(market.accountId)")
            return
        }
        exercises.append(request)
    }

    // MARK: - Scripting

    /// Positions in things that are neither stocks nor options, such as bonds. The Gateway lists them like any other and gives the
    /// details of a bond in a message of their own (18).
    public func hold(bond conId: Int, _ symbol: String, _ quantity: Decimal, cost: Double) {
        bonds[conId] = WireMessage("Position", [
            "account": market.accountId, "position": quantity, "avgCost": cost,
            "contract": WireMessage("Contract", ["conId": conId, "symbol": symbol, "secType": "BOND", "exchange": "SMART", "currency": "USD"])
        ])
    }

    /// Takes a position away without a word: it was closed, or it expired, while no client was connected.
    public func forgetPosition(conId: Int) {
        book.forgetPosition(conId)
    }

    /// Repeats a fill as IB corrects it: the same id with a higher last part, and another price. No commission report comes with it.
    public func correctFill(orderId: Int, price: Double) {
        guard let place = book.fills.lastIndex(where: { $0.orderId == orderId }) else { return }
        var parts = book.fills[place].execution.split(separator: ".").map(String.init)
        guard let last = parts.popLast(), let number = Int(last) else { return }
        book.fills[place].price = price
        book.fills[place].execution = (parts + [(number < 9 ? "0" : "") + String(number + 1)]).joined(separator: ".")
        carryOut([.execution(book.fills[place])])
        flush()
    }

    /// Repeats the latest fill of `permId` with a higher correction suffix and revised price (`A240`).
    public func correctFill(permId: Int64, price: Double) {
        guard let place = book.fills.lastIndex(where: { $0.permId == permId && $0.conId != 0 }) else { return }
        var parts = book.fills[place].execution.split(separator: ".").map(String.init)
        guard let last = parts.popLast(), let number = Int(last) else { return }
        book.fills[place].price = price
        book.fills[place].execution = (parts + [(number < 9 ? "0" : "") + String(number + 1)]).joined(separator: ".")
        carryOut([.execution(book.fills[place])])
        flush()
    }

    /// Appends an exact duplicate of the latest fill of `permId` so `reqExecutions` sends the same `execId` twice (`A240`).
    public func duplicateLastFill(permId: Int64) {
        guard let fill = book.fills.last(where: { $0.permId == permId && $0.conId != 0 }) else { return }
        book.fills.append(fill)
        carryOut([.execution(fill)])
        flush()
    }

    /// Changes a working order's quantity from outside (e.g. TWS) without pushing to other clients (`A240`).
    public func resizeFromOutside(permId: Int64, quantity: Decimal) {
        book.resize(permId: permId, quantity: quantity)
    }

    /// Fills a working order, all of it or `shares`, at a price of the test's choice. A combination fills only this way: the
    /// movements of the market leave it alone.
    public func fill(
        orderId: Int, clientId: Int = 0, shares: Decimal? = nil, price: Double, venue: String = "ARCA", liquidity: Int = 2
    ) {
        performDue()
        guard let booked = book.order(orderId, of: clientId) else { return }
        fill(permId: booked.permId, shares: shares, price: price, venue: venue, liquidity: liquidity)
    }

    /// The same for any order of the login, also one of another program.
    public func fill(permId: Int64, shares: Decimal? = nil, price: Double, venue: String = "ARCA", liquidity: Int = 2) {
        performDue()
        carryOut(book.fill(permId, shares: shares, price: price, venue: venue, liquidity: liquidity, in: market, at: clock.now))
        flush()
    }

    /// An order of another program: it is there when one asks, and nobody is told. `orderId` and `clientId` 0 is what an order
    /// from TWS, the phone or the web looks like. Returns its permanent number.
    @discardableResult
    public func addForeignOrder(
        orderId: Int = 0, clientId: Int = 0, _ symbol: String, _ action: String, _ quantity: Decimal, _ type: String, limit: Double? = nil,
        stop: Double? = nil, tif: String = "DAY", outside: Bool = false, includeEarly: Bool = false, exchange: String = "SMART",
        ocaGroup: String? = nil
    ) -> Int64? {
        guard let instrument = market.instrument(symbol) else { return nil }
        let isResting = type != "MKT" && !WireOrderBookEngine.triggered.contains(type)
        let known = Set(book.working.map(\.permId))
        book.add(WireBookedOrder(
            permId: 0, clientId: clientId, orderId: orderId, conId: instrument.id, contract: instrument.contract(exchange: exchange),
            order: WireMessage("Order", [
                "clientId": clientId, "orderId": orderId, "account": market.accountId, "action": action, "totalQuantity": quantity,
                "orderType": type, "lmtPrice": limit, "auxPrice": stop, "tif": tif, "outsideRth": outside ? true : nil,
                "includeEarly": includeEarly ? true : nil, "ocaGroup": ocaGroup, "ocaType": ocaGroup == nil ? nil : 1
            ]),
            status: isResting ? "Submitted" : "PreSubmitted"
        ))
        return book.working.first { !known.contains($0.permId) }?.permId
    }

    /// An order that a person places at TWS itself: client 0 and order 0, as the paper login shows them (`A201`).
    @discardableResult
    public func placeByPerson(_ symbol: String, _ action: String, _ quantity: Decimal, limit: Double) -> Int64? {
        addForeignOrder(orderId: 0, clientId: 0, symbol, action, quantity, "LMT", limit: limit)
    }

    /// An order on a contract or in a form outside Keel's scope (futures, FX, bonds, crypto, non-US stock, or cash quantity) (`A230`).
    /// Returns its permanent number.
    @discardableResult
    public func addUnshownOrder(
        orderId: Int = 0, clientId: Int = 0, account: String? = nil, conId: Int = 0,
        symbol: String, localSymbol: String? = nil, secType: String, currency: String = "USD", exchange: String = "SMART",
        action: String, totalQuantity: Decimal? = nil, cashQty: Double? = nil, orderType: String = "LMT",
        limit: Double? = nil, tif: String = "DAY", status: String = "Submitted"
    ) -> Int64? {
        let known = Set(book.working.map(\.permId))
        let contract = WireMessage("Contract", [
            "conId": conId != 0 ? conId : nil,
            "symbol": symbol,
            "secType": secType,
            "exchange": exchange,
            "currency": currency,
            "localSymbol": localSymbol
        ])
        let order = WireMessage("Order", [
            "clientId": clientId,
            "orderId": orderId,
            "account": account ?? market.accountId,
            "action": action,
            "totalQuantity": totalQuantity ?? Decimal(0),
            "cashQty": cashQty,
            "orderType": orderType,
            "lmtPrice": limit,
            "tif": tif
        ])
        book.add(WireBookedOrder(
            permId: 0, clientId: clientId, orderId: orderId, conId: conId, contract: contract, order: order, status: status
        ))
        return book.working.first { !known.contains($0.permId) }?.permId
    }

    /// Cancels an order from outside: another program, a person at TWS, the exchange.
    public func cancelFromOutside(permId: Int64) {
        performDue()
        carryOut(book.cancel(permId: permId, at: clock.now))
        flush()
    }

    /// The time of an order is over: a day order ended at 4:30 PM and one for extended hours at 8:30 PM (`GATEWAY-FACTS.md`).
    public func expire(permId: Int64) {
        performDue()
        carryOut(book.expire(permId: permId, at: clock.now))
        flush()
    }

    /// The next order or preview is refused with this answer. An order comes back `Inactive` first, as after a real 201.
    public func refuseNextOrder(code: Int, text: String) {
        book.nextRefusal = (code, text)
    }

    /// IBKR caps the price of an order; 0 takes that back.
    public func capPrice(ofOrder orderId: Int, at price: Double) {
        carryOut(book.cap(orderId: orderId, at: price))
        flush()
    }

    /// Looks at the clock again: orders that waited for the bell go to work. Call it after moving the clock past an opening.
    public func timePassed() {
        performDue()
        for conId in Set(book.working.map(\.conId)).sorted() {
            match(conId, price: nil)
        }
        flush()
    }

    /// Changes figures of the account and sends the round of values that a Gateway sends every three minutes.
    public func setAccount(money: [String: Double] = [:], plain: [String: String] = [:]) {
        market.account.money.merge(money) { _, new in new }
        market.account.plain.merge(plain) { _, new in new }
        for id in sessions.keys.sorted() {
            if sessions[id]?.followsAccount == true { sendAccount(to: id) }
            for reqId in (sessions[id]?.summaries ?? [:]).keys.sorted() { sendSummary(reqId, to: id) }
            for reqId in (sessions[id]?.accountGroups ?? []).sorted() { sendAccountGroup(reqId, to: id, isLedgerOnly: false) }
        }
        flush()
    }

    /// Read-Only mode of the Gateway: orders, cancels and finished orders are refused with 321.
    public func setReadOnly(_ isReadOnly: Bool) {
        var api = market.settings.group("api") ?? WireMessage("ApiConfig")
        api.set("settings", (api.group("settings") ?? WireMessage("ApiSettingsConfig")).setting("readOnlyApi", isReadOnly))
        market.settings.set("api", api)
    }

    /// Which of two recorded answers orders get, and whether marketable ones fill at once.
    public func setOrderAnswers(_ answers: WireScenario.OrderAnswers) {
        market.answers = answers
    }

    /// Whether an instrument may be watched live, only delayed (10168, 10167) or not at all (354).
    public func setAccess(_ symbol: String, _ access: WireInstrument.Access) {
        guard let instrument = market.instrument(symbol) else { return }
        market.instruments[instrument.id]?.access = access
    }
}
