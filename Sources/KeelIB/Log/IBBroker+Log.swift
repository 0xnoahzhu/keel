import Foundation
import KeelDomain
import KeelWire

/// What the broker says of its own decisions. The messages themselves, the questions and the lines are written by its client.
extension IBBroker {
    nonisolated var log: KeelLog { client.log }

    // MARK: - The connection

    /// Before the first attempt: the address must be known to the log before anything can name it.
    func noteOpening(isRecovery: Bool) {
        guard !log.isSilent else { return }
        log.learn(.gateway(configuration.host))
        log.write(.gateway, "opening", [
            "port": configuration.port, "isThisMac": ["127.0.0.1", "::1", "localhost"].contains(configuration.host.lowercased()),
            "isRecovery": isRecovery, "autoReconnect": configuration.autoReconnect
        ])
    }

    func noteRecovered(_ summary: BrokerOutageRecoverySummary) {
        log.write(.gateway, "recovered", [
            "lostAt": summary.lostAt, "away": summary.restoredAt.timeIntervalSince(summary.lostAt), "attempts": summary.retryAttempts,
            "candlesFilledIn": summary.backfilledBarsCount, "missedFills": summary.missedFillsCount,
            "keptTheLines": summary.subscriptionsPreservedByGateway
        ])
    }

    // MARK: - The account (`A49`)

    /// The person wants to see another account.
    func noteWanted(_ number: AccountNumber, isHere: Bool) {
        log.write(.gateway, "account-wanted", ["account": number, "isAtThisGateway": isHere, "port": configuration.port])
    }

    func noteNotReached(_ number: AccountNumber, _ error: any Error) {
        log.write(.gateway, "account-not-reached", ["account": number, "why": String(describing: error)])
    }

    /// From here on everything is about `number`.
    func noteShown(_ number: AccountNumber, after former: AccountNumber?) {
        log.setBroker(number.mode == .live ? .live : .paper)
        log.write(.gateway, "account-shown", ["account": number, "formerAccount": former])
    }

    // MARK: - The Early hour and weekends (`A57`)

    func noteHours(_ hours: AroundTheClockHours, of contract: Contract) {
        log.write(.data, "early-hours", LogFields(contract: contract).with([
            "isTraded": hours.isTraded, "intervals": hours.intervals.count, "tradeDate": SessionSchedule.usEquities.tradeDate(at: clock.now)
        ]))
    }

    // MARK: - Orders

    /// What became of an error of IBKR: each way out of `handle(_:)` says its own.
    func made(_ what: String, of error: IBClassifiedError, order id: String? = nil) {
        log.write(.error, "taken", [
            "code": error.code, "about": error.id == IBWireSentinels.noValidId ? nil : error.id, "madeOfIt": what, "id": id
        ], atMostPerMinute: 60, per: "\(error.code) \(what)")
    }

    func noteRefused(_ id: String, code: Int?, reason: String) {
        guard !log.isSilent else { return }
        let entry = registry[id]
        log.write(.order, "refused", ([
            "id": id, "orderId": entry?.orderId, "permId": entry?.permId, "tradeDate": SessionSchedule.usEquities.tradeDate(at: clock.now),
            "code": code, "why": reason
        ] as LogFields).with(entry.map { IBLogbook.fields(of: $0.contract) } ?? [:]))
        client.lastMinutes?.putAside(why: "order-refused", ["orderId": entry?.orderId, "code": code])
    }

    /// The order works on, or it has ended meanwhile.
    func noteCancelRefused(_ id: String, code: Int?, reason: String) {
        guard !log.isSilent else { return }
        let entry = registry[id]
        log.write(.order, "cancel-refused", ([
            "id": id, "orderId": entry?.orderId, "permId": entry?.permId, "tradeDate": SessionSchedule.usEquities.tradeDate(at: clock.now),
            "code": code, "why": reason
        ] as LogFields).with(entry.map { IBLogbook.fields(of: $0.contract) } ?? [:]))
        client.lastMinutes?.putAside(why: "cancel-refused", ["orderId": entry?.orderId, "code": code])
    }

    /// The order may work at IBKR all the same.
    func noteNoAnswer(orderId: Int32, isChange: Bool, why: String) {
        guard !log.isSilent else { return }
        log.write(.order, "no-answer", [
            "orderId": orderId, "isChange": isChange, "why": why, "tradeDate": SessionSchedule.usEquities.tradeDate(at: clock.now)
        ])
        client.lastMinutes?.putAside(why: "order-without-answer", ["orderId": orderId])
    }

    // MARK: - Candles

    /// What a chart gets of an answer: how many candles came, how many can be used, and where some are missing inside a session.
    func noteCandles(_ wire: IBWireContract, interval: BarInterval, came: Int, bars: [Bar], until end: Date?) {
        guard !log.isSilent else { return }
        var holes: [(from: Date, to: Date)] = []
        if let length = interval.durationSeconds, interval.isIntraday {
            for (bar, next) in zip(bars, bars.dropFirst()) where bar.session == next.session && bar.tradeDayOffset == next.tradeDayOffset
                && next.timestamp.timeIntervalSince(bar.timestamp) > Double(length) { holes.append((bar.timestamp, next.timestamp)) }
        }
        let schedule = SessionSchedule.usEquities
        log.write(.data, "candles", IBLogbook.fields(of: wire).with([
            "exchange": wire.exchange, "interval": interval, "until": end, "came": came, "used": bars.count, "first": bars.first?.timestamp,
            "last": bars.last?.timestamp, "tradeDate": bars.last.map { schedule.tradeDate(at: $0.timestamp) }, "holes": holes.count,
            "firstHole": holes.first?.from, "firstHoleEnds": holes.first?.to
        ]))
    }
}
