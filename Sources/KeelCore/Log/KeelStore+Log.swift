import Foundation
import KeelDomain

// What the log of the app gets from the store: what stands on the screen, what Keel holds, and what became of the alerts
// (`docs/dev/LOG.md`). It reads and changes nothing.

extension KeelStore {
    public var log: KeelLog { diskStore.log }

    // MARK: - What stands on the screen

    /// Called after every change of the store: each part of the screen that is different now has a line, whoever changed it.
    func logView() {
        guard !log.isSilent else { return }
        var now = viewInLog()
        let before = shownInLog
        if isChartUnderGesture, let before, tradeChartState.instance().viewedPart != nil {
            now["chartPart"] = before["chartPart"]
            now["olderCandles"] = before["olderCandles"]
        }
        shownInLog = now
        guard let before else {
            log.write(.view, "first", now)
            return
        }
        guard before != now else { return }
        for key in Set(before.map(\.key)).union(now.map(\.key)).sorted() where before[key] != now[key] {
            // A gesture has one line, from where to where; the older candles it asked for stand with the messages of the Gateway.
            if key == "olderCandles", isRangeSetByPerson, before["chartPart"] != now["chartPart"] { continue }
            if key == "replay", replayEngine.isPlaying {
                log.count(.view, "replay-plays", of: "replay", ["moment": now[key]])
            } else {
                let isRange = key == "zoom" || key == "chartPart" || key == "olderCandles"
                log.write(.view, key, [
                    "from": before[key], "to": now[key], "by": isRange ? (isRangeSetByPerson ? "person" : "Keel") : nil
                ], atMostPerMinute: 120, per: key)
                if key == "locked" { log.write(.app, isLocked ? "lock" : "unlock", ["why": lockState?.lockReason.map { String(describing: $0) }]) }
            }
        }
    }

    private func viewInLog() -> LogFields {
        let page = navigation.page
        var fields: LogFields = [
            "page": page.rawValue, "symbol": navigation.activeSymbol, "part": String(describing: navigation.tradeSubView),
            "shape": navigation.activeDisplayMode.map { String(describing: $0) }, "locked": isLocked ? true : nil,
            "selection": selection.map { String(describing: $0) }, "preview": overlays.isPeekOpen ? true : nil,
            "previewFloats": overlays.isPeekFloating ? true : nil,
            "sheet": overlays.sheet?.id, "sheetOf": overlays.sheet?.argument, "review": isOrderReviewOpen ? true : nil,
            "popover": overlays.popover?.id, "popoverOf": overlays.popover?.argument,
            "question": overlays.confirmationAlert.map { String(describing: $0.kind) },
            "menu": overlays.openMenuId.map { String(describing: $0) }, "contextMenu": overlays.contextMenu.map { _ in true }, "window": overlays.auxiliaryWindow?.id,
            "pane": overlays.auxiliaryWindow?.settingsPane.map { String(describing: $0) },
            "tool": overlays.activeTransientToolId, "sidebar": isSidebarVisible, "whatIf": isWhatIfOpen ? true : nil,
            "list": selectedWatchlistId, "detailTab": String(describing: tradeDetailState.activeTab),
            "newsId": tradeDetailState.openArticleId, "portfolioTab": String(describing: portfolioState.activeTab),
            "assets": String(describing: portfolioState.assetFilter), "ordersOf": portfolioState.orderSymbolFilter,
            "portfolioSort": portfolioState.sort.map { String(describing: $0) },
            "chartsSet": chartsGridState.activeSetId, "chartsInterval": String(describing: chartsGridState.toolbarInterval),
            "category": String(describing: notificationsCategory)
        ]
        fields["replay"] = replayEngine.isReplaying ? replayEngine.moment.timestamp.logValue : nil
        if let chart = tradeChartState.instancesById[ChartInstanceState.mainInstanceId] {
            fields = fields.with([
                "interval": chart.intervalId, "zoom": chart.zoomLevel, "chartPart": chart.viewedPart.map(\.inLog),
                "olderCandles": chart.olderBarCount == 0 ? nil : chart.olderBarCount, "pinned": chart.pinnedBar == nil ? nil : true
            ])
        }
        fields["extendedHours"] = .flag(tradeChartState.showExtendedHours)
        return fields
    }

    // MARK: - What Keel holds and shows

    /// The whole of it: after a load, after an outage, when a review opens and at Confirm, and every five minutes.
    public func logState(why: String) {
        guard !log.isSilent else { return }
        let now = clock.now
        log.write(.state, "connection", LogFields(connection: connectionState).with([
            "why": why, "keelNow": now, "tradeDate": currentTradeDate, "replaying": replayEngine.isReplaying ? true : nil,
            "lines": dataBudget.marketDataLinesUsed, "budget": dataBudget.marketDataLinesLimit,
            "withoutLine": (market.contractIdsWithoutLine[.quote] ?? []).sorted()
        ]))
        if let account = liveAccount {
            log.write(.state, "account", LogFields(account: account).with([
                "livePnL": liveAccountPnL?.dayPnL, "age": account.asOfTimestamp.map { (now.timeIntervalSince($0) * 1_000).rounded() / 1_000 }
            ]))
        }
        for position in livePositions {
            let shown = shownQuote(of: position.contract, at: now)
            log.write(.state, "position", LogFields(position: position).with([
                "dayPnLFrom": position.dayPnL == nil ? "the quote" : "the broker", "quote": shown?.fields, "age": shown?.age
            ]))
        }
        for order in liveOpenOrders { log.write(.state, "order", LogFields(order: order).with(["tradeDate": currentTradeDate])) }
        for contract in contractsOnScreen {
            let shown = shownQuote(of: contract, at: now)
            log.write(.state, "price", LogFields(contract: contract).with(shown?.fields ?? [:]).with([
                "age": shown?.age, "missing": shown == nil ? true : nil,
                "hasLine": !(market.contractIdsWithoutLine[.quote]?.contains(contract.id) ?? false)
            ]))
        }
        for rule in alertEngineState.rules where rule.isEnabled {
            let measured = alertsInLog[rule.id]
            log.write(.state, "alert", LogFields(alert: rule).with([
                "value": measured?.value ?? rule.lastEvaluatedValue, "level": measured?.level ?? rule.chartLevelPrice,
                "side": measured?.side ?? rule.lastCrossSide, "armed": rule.isArmed, "tradeDate": currentTradeDate,
                "notMeasured": measured == nil ? "not looked at yet" : measured?.why?.rawValue
            ]))
        }
        logWhatCannotBe()
    }

    private var contractsOnScreen: [Contract] {
        var found: [String: Contract] = [:]
        for surface in market.activeSurfaces {
            for case .quote(let contract) in market.needs(for: surface) { found[contract.id] = contract }
        }
        return found.values.sorted { $0.id < $1.id }
    }

    /// The price as the surfaces show it, and how old it is: the time since its last message, not that of its last trade.
    func shownQuote(of contract: Contract, at now: Date) -> (quote: Quote, fields: LogFields, age: Double?)? {
        guard case .ready(let quote, let asOf) = market.quote(contract) else {
            return liveQuote(for: contract).map { ($0, LogFields(quote: $0), nil) }
        }
        return (quote, LogFields(quote: quote), (now.timeIntervalSince(asOf) * 1_000).rounded() / 1_000)
    }

    /// What stands in a field of the order window, before Keel reads it.
    public func logTyped(in field: OrderTicketField, of ticket: OrderTicketViewModel) {
        guard let text = ticket.typedText[field] else { return }
        orderThreads.typed(text, in: field.rawValue, of: ticket.draft.contract, changing: ticket.isModifying ? idOfOrderInChange : nil)
    }

    // MARK: - What cannot be

    /// More filled than the fills of an order that Keel sent in this run add up to, or less.
    private func logWhatCannotBe() {
        let orders = liveOpenOrders + liveCompletedOrders.map(\.order)
        for order in orders where orderThreads.sentIds.contains(order.id) && order.comboLegs.isEmpty {
            let fills = liveExecutions.filter(order.isOrder(of:))
            let sum = fills.reduce(Decimal(0)) { $0 + $1.quantity }
            guard sum != order.filledQuantity else { continue }
            log.writeWhenChanged(.fault, "fills-differ", of: order.id, LogFields(contract: order.contract).with([
                "order": orderThreads.number(of: .order(id: order.id)), "orderId": order.orderId, "tradeDate": currentTradeDate,
                "filled": order.filledQuantity, "sumOfFills": sum, "fills": fills.count
            ]))
        }
    }

    /// The connection was lost: what is held now is compared with what is held after it.
    func rememberPositionsInLog(since lostAt: Date) {
        guard !log.isSilent else { return }
        positionsInLog = (lostAt, Dictionary(livePositions.map { ($0.contract.id, $0.quantity) }, uniquingKeysWith: +))
    }

    func comparePositionsInLog() {
        guard let (lostAt, before) = positionsInLog else { return }
        positionsInLog = nil
        var expected = before
        for fill in liveExecutions where fill.timestamp >= lostAt {
            expected[fill.contract.id, default: 0] += fill.side == .buy ? fill.quantity : -fill.quantity
        }
        let after = Dictionary(livePositions.map { ($0.contract.id, $0.quantity) }, uniquingKeysWith: +)
        for id in Set(expected.keys).union(after.keys).sorted() where expected[id, default: 0] != after[id, default: 0] {
            log.write(.fault, "positions-differ", [
                "contract": id, "before": before[id] ?? 0, "expected": expected[id] ?? 0, "after": after[id] ?? 0, "lostAt": lostAt
            ])
        }
    }

    // MARK: - Alerts

    func logAlerts(_ step: AlertEvaluationStepResult, before rules: [AlertRule], snapshot: AlertMarketSnapshot) {
        guard !log.isSilent else { return }
        let byId = Dictionary(rules.map { ($0.id, $0) }) { first, _ in first }
        for one in step.measurements {
            let before = alertsInLog.updateValue(one, forKey: one.alertId)
            guard let rule = byId[one.alertId], rule.isEnabled else { continue }
            let why = one.whyItCannotSound
            guard before == nil || before?.whyItCannotSound != why else { continue }
            log.write(.alert, why == nil ? "measured" : "not-measured", LogFields(alert: rule).with([
                "why": why, "value": one.value, "level": one.level, "side": one.side, "tradeDate": currentTradeDate
            ]))
        }
        for outcome in step.outcomes {
            guard let rule = byId[outcome.alertId] else { continue }
            let measured = alertsInLog[outcome.alertId]
            let quote = quoteInLog(of: rule, snapshot)
            log.write(.alert, outcome.kind.nameInLog, LogFields(alert: rule).with([
                "before": rule.lastEvaluatedValue, "value": outcome.triggerValue, "level": measured?.level ?? rule.chartLevelPrice,
                "side": measured?.side ?? rule.lastCrossSide,
                "why": outcome.silentReason, "quiet": outcome.silencedByDoNotDisturb ? true : nil, "tradeDate": currentTradeDate,
                "at": outcome.timestamp, "quote": quote.map { LogFields(quote: $0) }
            ]))
        }
    }

    private func quoteInLog(of rule: AlertRule, _ snapshot: AlertMarketSnapshot) -> Quote? {
        rule.subject.contract.flatMap { snapshot.quotesByContractId[$0.id] }
            ?? rule.subject.underlyingSymbol.flatMap { snapshot.quotesBySymbol[$0] }
    }

    /// Which ways an alert or a message took to the person, and why it did not take the others.
    func logDelivery(
        _ kind: LogKind, id: String?, item: NotificationItem, inKeel: Bool, sound: Bool, wantsSound: Bool, macOS: Bool, wantsMacOS: Bool
    ) {
        let why = LogFields([
            ("sound", sound, wantsSound ? "off in Settings" : "quiet"),
            ("macOS", macOS, isSomebodyLooking ? "Keel is in front"
                : !settings.enableMacOSNotifications ? "notifications are off" : wantsMacOS ? "off in Settings" : "quiet"),
            ("inKeel", inKeel, "off in Settings")
        ].compactMap { name, isUsed, reason in isUsed ? nil : .init(key: name, value: .text(reason)) })
        log.write(kind, "told", [
            "of": id, "notification": item.id, "symbol": item.symbol, "tradeDate": currentTradeDate,
            "inKeel": inKeel, "sound": sound, "macOS": macOS, "permission": macOS ? String(describing: notificationPermissionState) : nil,
            "leftOut": why.isEmpty ? nil : why
        ])
    }

    // MARK: - Another account

    /// The account that Keel works with is another one. `by`: `person` or `gateway`; `step`: `asked`, `waits`, `done`, `refused`.
    public func logAccountChange(from old: AccountNumber?, to new: AccountNumber, by: String, step: String, why: String? = nil) {
        log.learn(.account(new.text))
        log.write(.do, "change-account", ["from": ["account": old] as LogFields, "to": ["account": new] as LogFields, "by": by, "result": step, "why": why])
    }

    /// A message or an answer that belongs to an account or a connection that is gone, and is not taken.
    public func logLateAnswer(_ what: String, account: AccountNumber?, _ fields: LogFields = [:]) {
        log.write(.broker, "late-answer-dropped", (["what": what, "account": account] as LogFields).with(fields))
    }

    /// An order was sent, and neither an answer nor a refusal came.
    public func logOrderWithoutAnswer(id: String, isChange: Bool) {
        orderThreads.told("no-answer", orderId: id, ["isChange": isChange])
    }
}

private extension AlertMeasurement {
    var whyItCannotSound: String? { why?.rawValue ?? (isArmed ? nil : "it waits until the price has gone back") }
}

private extension ChartViewedPart {
    /// The part of a chart that somebody scrolled to: the interval and the symbol have lines of their own.
    var inLog: LogFields { ["firstCandle": firstBar, "candles": barCount, "followsNewest": followsNewest, "pricesSet": pricesAreSet ? true : nil] }
}

extension AlertCondition {
    /// `value=190`: the numbers and choices of an alert.
    var valuesInLog: [String] {
        parameters.storage.map { key, value in
            switch value {
            case .number(let number): "\(key.rawValue)=\(number)"
            case .choice(let choice): "\(key.rawValue)=\(choice)"
            }
        }.sorted()
    }
}

private extension AlertStepTransitionKind {
    var nameInLog: String {
        switch self {
        case .sounded: "sounded"
        case .silentCrossing: "crossed-in-silence"
        case .rearmed: "armed-again"
        case .ended: "ended"
        }
    }
}

extension LogFields {
    /// Which alert it is. Its note is typed text and stays out.
    init(alert: AlertRule) {
        self = [
            "alert": alert.id, "symbol": alert.subject.underlyingSymbol,
            "contract": alert.subject.contract?.option == nil ? nil : alert.subject.contract?.id, "condition": alert.condition.kind.rawValue
        ]
    }
}
