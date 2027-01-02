import Foundation
import KeelDomain

/// Quotes, depth, trades and live bars: what follows the market.
extension MockGateway {
    enum QuotePart: CaseIterable {
        case book, trade, day, extras, model
        static let all = Set(allCases)
    }

    // MARK: - Finding the instrument of a request

    /// The one instrument a request means. Refuses the request and returns `nil` when there is none or more than one.
    func one(_ contract: WireMessage, _ reqId: Int, on id: Int) -> WireInstrument? {
        switch market.find(contract, serverVersion: sessions[id]?.version ?? 0, at: clock.now) {
        case .refused(let code, let text):
            refuse(id, reqId, code, text)
            return nil
        case .found(let found):
            guard found.count == 1 else {
                refuse(id, reqId, 200, "The contract description specified for \(contract.text("symbol")) is ambiguous.")
                return nil
            }
            return found.first
        }
    }

    // MARK: - Quotes

    /// Generic ticks a real Gateway refused with 321, whatever the kind of the instrument.
    private static let refusedExtras: Set<Int> = [104, 576, 578]

    func openQuote(_ request: WireMessage, on id: Int) {
        let reqId = request.integer("reqId") ?? 0
        let contract = request.group("contract") ?? WireMessage("Contract")
        let isSnapshot = request.flag("snapshot")
        var extras: Set<Int> = []
        var providers: [String] = []
        for word in request.text("genericTickList").split(separator: ",") {
            let parts = word.split(separator: ":")
            if let number = parts.first.flatMap({ Int($0) }) { extras.insert(number) }
            if parts.count == 2 { providers += parts[1].split(separator: "+").map(String.init) }
        }
        let wrong = extras.intersection(Self.refusedExtras.union(market.refusesFundValueTicks ? [577, 623] : []))
        guard wrong.isEmpty else {
            refuse(id, reqId, 321, "Error validating request.-'bW' : cause - Incorrect generic tick list of "
                + "\(wrong.sorted().map(String.init).joined(separator: ",")). Legal ones for (\(contract.text("secType"))) are: "
                + "100,101,105,106,165,221,225,232,233,236,292,293,294,295,318,375,411,456,595,619")
            return
        }
        // The list of TWS itself counts against the same lines of the login (`A201`).
        let open = sessions.values.reduce(0) { $0 + $1.quotes.count } + linesOfItsOwn
        guard isSnapshot || sessions[id]?.quotes[reqId] != nil || open < limits.quoteLines else {
            refuse(id, reqId, 101, "Max number of tickers has been reached")
            return
        }

        var legs: [(conId: Int, ratio: Int, isBuy: Bool)] = []
        let access: WireInstrument.Access
        let conId: Int
        if contract.text("secType") == "BAG" {
            for leg in contract.groups("comboLegs") {
                let number = leg.integer("conId") ?? 0
                guard market.instrument(number) != nil else {
                    refuse(id, reqId, 200, WireScenario.unknownContract)
                    return
                }
                legs.append((number, leg.integer("ratio") ?? 1, leg.text("action") == "BUY"))
            }
            (conId, access) = (0, .live)
        } else {
            guard let instrument = one(contract, reqId, on: id) else { return }
            (conId, access) = (instrument.id, instrument.access)
        }

        let asksForDelayed = (sessions[id]?.marketDataType ?? 1) >= 3
        if access == .none {
            refuse(id, reqId, 354, "Requested market data is not subscribed.")
            return
        }
        if access == .delayed {
            guard asksForDelayed else {
                refuse(id, reqId, 10168, "Requested market data is not subscribed. Delayed market data is not enabled.")
                return
            }
            refuse(id, reqId, 10167, "Requested market data is not subscribed. Displaying delayed market data.")
        }
        let line = QuoteLine(
            conId: conId, legs: legs, venue: contract.text("exchange"), extras: extras, providers: providers,
            isNewsOnly: request.text("genericTickList").hasPrefix("mdoff"), isDelayed: access == .delayed
        )
        if !isSnapshot { sessions[id]?.quotes[reqId] = line }
        if hasCompetitor {
            refuse(id, reqId, 10197, "No market data during competing live session")
            return
        }
        if isPriceFarmLost {
            // Nothing comes before the farm is back.
            if isSnapshot { later(timing.snapshotEnd, .endSnapshot(session: id, reqId: reqId)) } else { quotesWithoutFarm.insert([id, reqId]) }
            return
        }
        if !line.isDelayed {
            let code = instrument(of: line)?.kind == .option ? Self.exchangesOfOptions : "9c0001"
            send(WireMessage("TickReqParams", ["reqId": reqId, "minTick": "0.01", "bboExchange": code, "snapshotPermissions": 3]), to: id)
        }
        send(WireMessage("MarketDataType", ["reqId": reqId, "marketDataType": line.isDelayed ? 3 : 1]), to: id)
        sendQuote(reqId, line, to: id, parts: QuotePart.all)
        if isSnapshot { later(timing.snapshotEnd, .endSnapshot(session: id, reqId: reqId)) }
    }

    /// The instrument behind a line. A combination is a made-up one whose prices are the sum of its legs.
    func instrument(of line: QuoteLine) -> WireInstrument? {
        guard !line.legs.isEmpty else { return market.instrument(line.conId, at: clock.now) }
        let legs = line.legs.compactMap { leg in market.instrument(leg.conId, at: clock.now).map { ($0, Double(leg.ratio), leg.isBuy) } }
        guard var result = legs.first?.0, legs.count == line.legs.count else { return nil }
        func sum(_ bought: (WireQuote) -> Double, _ sold: (WireQuote) -> Double) -> Double {
            WireNumber.rounded(legs.reduce(0) { $0 + $1.1 * ($1.2 ? bought($1.0.quote) : -sold($1.0.quote)) })
        }
        result.quote.last = sum(\.last, \.last)
        result.quote.close = sum(\.close, \.close)
        result.quote.bid = sum({ $0.bid ?? 0 }, { $0.ask ?? $0.last })
        result.quote.ask = sum({ $0.ask ?? $0.last }, { $0.bid ?? 0 })
        result.kind = .stock
        result.option = nil
        return result
    }

    func sendQuote(_ reqId: Int, _ line: QuoteLine, to id: Int, parts: Set<QuotePart>) {
        guard let instrument = instrument(of: line) else { return }
        for message in quote(reqId, line, instrument, parts) { send(message, to: id) }
    }

    /// Standing figures alone (no bid, ask, last, size or volume): generic extras plus mark price (`37`) when requested (`A250`).
    func sendStandingFigures(_ reqId: Int, _ line: QuoteLine, to id: Int) {
        guard let instrument = instrument(of: line) else { return }
        sendQuote(reqId, line, to: id, parts: [.extras])
        guard !line.isDelayed else { return }
        if line.extras.contains(221) || line.extras.contains(232) {
            send(WireMessage("TickPrice", ["reqId": reqId, "tickType": 37, "price": instrument.quote.mark, "size": Decimal(0), "attrMask": 0]), to: id)
        }
    }

    /// Only mark price (`37`) and shortable shares (`89`), as old lines carried after the `A250` outage.
    func sendMarkAndShortable(_ reqId: Int, _ line: QuoteLine, to id: Int) {
        guard !line.isDelayed, let instrument = instrument(of: line) else { return }
        if line.extras.contains(221) || line.extras.contains(232) {
            send(WireMessage("TickPrice", ["reqId": reqId, "tickType": 37, "price": instrument.quote.mark, "size": Decimal(0), "attrMask": 0]), to: id)
        }
        if line.extras.contains(236) {
            send(WireMessage("TickSize", ["reqId": reqId, "tickType": 89, "size": Decimal(instrument.shortableShares)]), to: id)
        }
    }

    private func sendUncounted(_ trade: WirePrint, _ reqId: Int, _ line: QuoteLine, to id: Int) {
        guard let instrument = instrument(of: line), !line.isDelayed else { return }
        send(WireMessage("TickSize", ["reqId": reqId, "tickType": 8, "size": instrument.quote.volume]), to: id)
        guard line.extras.contains(233) else { return }
        let words = [
            WireNumber.text(trade.price), Self.long(trade.size), String(Int(trade.at.timeIntervalSince1970 * 1_000)),
            Self.long(instrument.quote.volume), WireNumber.text(instrument.quote.last), "true"
        ]
        send(WireMessage("TickString", ["reqId": reqId, "tickType": 48, "value": words.joined(separator: ";")]), to: id)
    }

    private func quote(_ reqId: Int, _ line: QuoteLine, _ instrument: WireInstrument, _ parts: Set<QuotePart>) -> [WireMessage] {
        let quote = instrument.quote
        var result: [WireMessage] = []
        // A delayed tick has a number of its own; the ones that have none are not sent.
        let delayed = [1: 66, 2: 67, 4: 68, 0: 69, 3: 70, 5: 71, 6: 72, 7: 73, 8: 74, 9: 75, 14: 76, 45: 88, 49: 90, 10: 80, 11: 81, 12: 82, 13: 83]
        func number(_ tick: Int) -> Int? { line.isDelayed ? delayed[tick] : tick }
        func price(_ tick: Int, _ value: Double?, _ size: Decimal = 0) {
            guard let tick = number(tick) else { return }
            result.append(WireMessage("TickPrice", [
                "reqId": reqId, "tickType": tick, "price": value ?? -1, "size": value == nil ? Decimal(0) : size, "attrMask": 1
            ]))
        }
        func size(_ tick: Int, _ value: Decimal) {
            guard let tick = number(tick) else { return }
            result.append(WireMessage("TickSize", ["reqId": reqId, "tickType": tick, "size": value]))
        }
        func generic(_ tick: Int, _ value: Double) {
            guard let tick = number(tick) else { return }
            result.append(WireMessage("TickGeneric", ["reqId": reqId, "tickType": tick, "value": value]))
        }
        func text(_ tick: Int, _ value: String) {
            guard let tick = number(tick) else { return }
            result.append(WireMessage("TickString", ["reqId": reqId, "tickType": tick, "value": value]))
        }

        if !line.isNewsOnly {
            let isOpen = market.calendar.isOpen(instrument.hours, at: clock.now, venue: line.venue.isEmpty ? "SMART" : line.venue)
            let isEarly = line.venue == "EARLY" || line.venue == "OVERNIGHT"
            // The hour of its own is closed: the last price, and no bid and no ask.
            let isUntraded = untraded.contains(instrument.id)
            let isQuiet = isEarly && !isOpen || isUntraded
            if parts.contains(.book) {
                price(1, isQuiet ? nil : quote.bid, quote.bidSize)
                price(2, isQuiet ? nil : quote.ask, quote.askSize)
                if !isQuiet, instrument.kind != .index {
                    size(0, quote.bidSize)
                    size(3, quote.askSize)
                    text(32, Self.letters(of: quote.bidVenue))
                    text(33, Self.letters(of: quote.askVenue))
                }
            }
            if parts.contains(.trade), !isUntraded {
                price(4, quote.last, quote.lastSize)
                if instrument.kind != .index {
                    size(5, quote.lastSize)
                    text(84, Self.letters(of: quote.lastVenue))
                }
                text(45, String(Int(quote.lastAt.timeIntervalSince1970)))
                if !isQuiet { generic(49, quote.isHalted ? 1 : 0) }
            }
            if parts.contains(.day), !isQuiet {
                // The open, the high and the low are those of the regular session: before its bell there are none.
                let bell = market.calendar.sessions(of: instrument.hours, on: market.calendar.tradeDate(at: clock.now), regularOnly: true).first?.start
                let hasBegun = instrument.kind == .index ? isOpen : bell.map { $0 <= clock.now } ?? false
                if hasBegun {
                    price(6, quote.high)
                    price(7, quote.low)
                }
                if hasBegun || instrument.kind == .index { price(14, quote.open) }
                if instrument.kind != .index { size(8, quote.volume) }
                price(9, quote.close)
            }
            if parts.contains(.day), isUntraded {
                size(8, 0)
                price(9, quote.close)
            }
            if parts.contains(.model), instrument.kind == .option { result += model(reqId, instrument, number) }
        }
        if !line.isDelayed { result += extras(reqId, line, instrument, parts) }
        return result
    }

    /// The model ticks of an option: at its bid, its ask, its last price and at IB's own price.
    private func model(_ reqId: Int, _ instrument: WireInstrument, _ number: (Int) -> Int?) -> [WireMessage] {
        guard let option = instrument.option, let underlying = market.instruments[option.underlying],
              underlying.hasImpliedVolatility else { return [] }
        let (years, spot) = market.standing(option, hours: instrument.hours, at: clock.now)
        return [(10, instrument.quote.bid), (11, instrument.quote.ask), (12, instrument.quote.last), (13, instrument.quote.last)].compactMap { tick, price in
            guard let price, let tick = number(tick) else { return nil }
            let own = tick == 13 || tick == 83
            let volatility = own ? option.volatility
                : WireOptionMath.volatility(price: price, spot: spot, strike: option.strike, isCall: option.isCall, years: years) ?? option.volatility
            return computation(reqId, tick, price, option, spot, years, volatility)
        }
    }

    func computation(
        _ reqId: Int, _ tick: Int, _ price: Double, _ option: WireInstrument.Option, _ spot: Double, _ years: Double, _ volatility: Double
    ) -> WireMessage {
        let figures = WireOptionMath.figures(spot: spot, strike: option.strike, isCall: option.isCall, years: years, volatility: volatility)
        return WireMessage("TickOptionComputation", [
            "reqId": reqId, "tickType": tick, "tickAttrib": 1, "impliedVol": volatility, "delta": figures.delta, "optPrice": price,
            "pvDividend": 0.0, "gamma": figures.gamma, "vega": figures.vega, "theta": figures.theta, "undPrice": spot
        ])
    }

    /// The ticks a client asks for by number (`genericTickList`).
    private func extras(_ reqId: Int, _ line: QuoteLine, _ instrument: WireInstrument, _ parts: Set<QuotePart>) -> [WireMessage] {
        let quote = instrument.quote
        var result: [WireMessage] = []
        func price(_ tick: Int, _ value: Double) {
            result.append(WireMessage("TickPrice", ["reqId": reqId, "tickType": tick, "price": value, "size": Decimal(0), "attrMask": 0]))
        }
        func size(_ tick: Int, _ value: Decimal) {
            result.append(WireMessage("TickSize", ["reqId": reqId, "tickType": tick, "size": value]))
        }
        func generic(_ tick: Int, _ value: Double) {
            result.append(WireMessage("TickGeneric", ["reqId": reqId, "tickType": tick, "value": value]))
        }
        func text(_ tick: Int, _ value: String) {
            result.append(WireMessage("TickString", ["reqId": reqId, "tickType": tick, "value": value]))
        }
        let wants = line.extras
        if parts.contains(.trade) || parts.contains(.book), wants.contains(221) || wants.contains(232) { price(37, quote.mark) }
        if parts.contains(.trade) {
            let millis = Int(quote.lastAt.timeIntervalSince1970 * 1_000)
            let average = WireNumber.text(WireNumber.rounded((quote.high + quote.low + quote.last) / 3, 4))
            let words = "\(WireNumber.text(quote.last));\(Self.long(quote.lastSize));\(millis);\(Self.long(quote.volume));\(average);true"
            if wants.contains(233) { text(48, words) }
            if wants.contains(375) { text(77, words) }
            if wants.contains(293) { generic(54, Double(quote.trades)) }
            if wants.contains(318) { price(57, quote.last) }
        }
        guard parts.contains(.extras) else { return result }
        if instrument.kind == .option {
            if wants.contains(101) {
                // Only the tick of the option's own side has a value.
                let open = Decimal(instrument.openInterest)
                size(27, instrument.option?.isCall == true ? open : 0)
                size(28, instrument.option?.isCall == true ? 0 : open)
            }
            return result
        }
        let volume = NSDecimalNumber(decimal: quote.volume).doubleValue
        if wants.contains(100) {
            size(29, Decimal(Int(volume / 90)))
            size(30, Decimal(Int(volume / 130)))
        }
        if wants.contains(105) { size(87, Decimal(Int(instrument.averageVolume / 60))) }
        if wants.contains(106), instrument.hasImpliedVolatility { generic(24, instrument.impliedVolatility) }
        if wants.contains(165) {
            price(19, instrument.low52)
            price(20, instrument.high52)
            size(21, Decimal(instrument.averageVolume))
        }
        if wants.contains(225) {
            size(34, instrument.auction?.shares ?? 0)
            size(36, instrument.auction?.imbalance ?? 0)
            if let price = instrument.auction?.price { result.append(WireMessage("TickPrice", ["reqId": reqId, "tickType": 35, "price": price, "size": Decimal(0), "attrMask": 0])) }
            if let regulatory = instrument.auction?.regulatoryImbalance { size(61, regulatory) }
        }
        if let value = instrument.indicativeValue {
            if wants.contains(577) { price(96, value) }
            if wants.contains(623) { price(97, value) }
        }
        if wants.contains(236) {
            generic(46, instrument.shortable)
            size(89, Decimal(instrument.shortableShares))
        }
        if wants.contains(294) { generic(55, (Double(quote.trades) / 400).rounded()) }
        if wants.contains(295) { generic(56, (volume / 400).rounded()) }
        if wants.contains(411), market.calendar.isOpen(instrument.hours, at: clock.now, regularOnly: true) {
            generic(58, instrument.historicalVolatility)
        }
        if wants.contains(456), !instrument.dividends.isEmpty { text(59, instrument.dividends) }
        if wants.contains(595) {
            size(63, Decimal(Int(volume / 130)))
            size(64, Decimal(Int(volume / 78)))
            size(65, Decimal(Int(volume / 39)))
        }
        return result
    }

    /// Sizes in the text ticks have sixteen decimals.
    static func long(_ value: Decimal) -> String {
        let text = WireNumber.text(value)
        let parts = text.split(separator: ".")
        return "\(parts.first ?? "0").\((parts.count > 1 ? String(parts[1]) : "").padding(toLength: 16, withPad: "0", startingAt: 0))"
    }

    // MARK: - Depth

    /// The book a scenario shows until a test sets one: five rows a side around the quote.
    func bookRows(_ instrument: WireInstrument) -> (bids: [BookRow], asks: [BookRow]) {
        if let known = books[instrument.id] { return known }
        guard let bid = instrument.quote.bid, let ask = instrument.quote.ask else { return ([], []) }
        let venues = ["NASDAQ", "ARCA", "BATS", "IEX", "NYSE", "MEMX", "EDGEA"].filter { !market.missingDepth.contains($0) }
        func rows(_ first: Double, _ step: Double, _ salt: Int, _ best: String) -> [BookRow] {
            (0..<10).map { index in
                let size = 100 * (1 + Int(WirePath.noise(UInt64(instrument.id), UInt64(index), UInt64(salt)) * 12))
                return BookRow(WireNumber.rounded(max(0.01, first + step * Double(index))), Decimal(size), index == 0 && venues.contains(best) ? best : venues[(index + salt) % venues.count])
            }
        }
        return (rows(bid, -0.01, 0, instrument.quote.bidVenue), rows(ask, 0.01, 1, instrument.quote.askVenue))
    }

    func openDepth(_ request: WireMessage, on id: Int) {
        let reqId = request.integer("reqId") ?? 0
        guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
        guard instrument.kind != .index else {
            refuse(id, reqId, 10092, "Deep market data is not supported for this combination of security type/exchange")
            return
        }
        guard instrument.access != .none else {
            // Without quotes there is no book either (`A102`).
            refuse(id, reqId, 354, "Requested market data is not subscribed.")
            return
        }
        let open = sessions.values.reduce(0) { $0 + $1.depths.count }
        guard sessions[id]?.depths[reqId] != nil || open < limits.depthLines else {
            refuse(id, reqId, 309, "Max number (\(limits.depthLines)) of market depth requests has been reached")
            return
        }
        sessions[id]?.depths[reqId] = DepthLine(
            conId: instrument.id, rows: max(1, request.integer("numRows") ?? 5), isSmart: request.flag("isSmartDepth")
        )
        later(timing.depthStart, .startDepth(session: id, reqId: reqId))
    }

    func startDepth(_ reqId: Int, on id: Int) {
        guard var line = sessions[id]?.depths[reqId], !line.hasStarted else { return }
        line.hasStarted = true
        sessions[id]?.depths[reqId] = line
        if line.isSmart, !market.missingDepth.isEmpty {
            // A note, not an error: the rows of the other exchanges follow. Word for word as the paper Gateway sent it on 2026-12-24.
            refuse(id, reqId, 2152, "Exchanges - Depth: IEX; Top: BYX; PEARL; AMEX; T24X; MEMX; EARLY; EDGEA; TXSE; CHX; IBEOS; NYSENAT; "
                + "PSX; LTSE; ISE; DRCTEDGE; Need additional market data permissions - Depth: "
                + market.missingDepth.map { "\($0); " }.joined())
        }
        if !hasCompetitor { refreshDepth(reqId, on: id) }
    }

    /// Sends the rows that differ from what the client has: 0 inserts, 1 changes, 2 deletes; side 1 is the bid.
    func refreshDepth(_ reqId: Int, on id: Int) {
        guard var line = sessions[id]?.depths[reqId], line.hasStarted, let instrument = market.instrument(line.conId, at: clock.now) else { return }
        let now = bookRows(instrument)
        func tell(_ side: Int, _ old: [BookRow], _ new: [BookRow]) {
            func row(_ position: Int, _ operation: Int, _ row: BookRow) {
                // SMART rows are level 2 messages with the exchange in the place of the market maker.
                send(WireMessage(line.isSmart ? "MarketDepthL2" : "MarketDepth", ["reqId": reqId, "marketDepthData": WireMessage("MarketDepthData", [
                    "position": position, "operation": operation, "side": side, "price": row.price, "size": row.size,
                    "marketMaker": line.isSmart ? row.venue : nil, "isSmartDepth": line.isSmart ? true : nil
                ])]), to: id)
            }
            for (position, value) in new.enumerated() where position >= old.count || old[position] != value {
                row(position, position < old.count ? 1 : 0, value)
            }
            for position in stride(from: old.count - 1, through: new.count, by: -1) { row(position, 2, BookRow(0, 0, "")) }
        }
        let bids = Array(now.bids.prefix(line.rows))
        let asks = Array(now.asks.prefix(line.rows))
        tell(1, line.bids, bids)
        tell(0, line.asks, asks)
        (line.bids, line.asks) = (bids, asks)
        sessions[id]?.depths[reqId] = line
    }

    func closeDepth(_ reqId: Int, on id: Int) {
        guard let line = sessions[id]?.depths[reqId], sessions[id]?.lostDepths.contains(reqId) == false else {
            refuse(id, reqId, 310, "Can't find the subscribed market depth with tickerId:\(reqId)")
            return
        }
        if line.hasStarted {
            sessions[id]?.depths[reqId] = nil
        } else {
            // A real Gateway ignores a cancel that comes before the first row: the rows come, and the place stays taken.
            sessions[id]?.lostDepths.insert(reqId)
        }
    }

    // MARK: - Trade by trade

    /// In as many messages as `partsOfEarlierPrints` says: usually one.
    private func sendEarlierPrints(_ message: WireMessage, to id: Int) {
        let rows = message.groups("historicalTicksLast")
        guard partsOfEarlierPrints != 1, !rows.isEmpty else { return send(message, to: id) }
        guard partsOfEarlierPrints > 1 else { return }
        let size = (rows.count + partsOfEarlierPrints - 1) / partsOfEarlierPrints
        for start in stride(from: 0, to: rows.count, by: size) {
            let end = min(rows.count, start + size)
            send(message.setting("historicalTicksLast", Array(rows[start..<end])).setting("isDone", end == rows.count), to: id)
        }
    }

    func openTape(_ request: WireMessage, on id: Int) {
        let reqId = request.integer("reqId") ?? 0
        guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
        let open = sessions.values.reduce(0) { $0 + $1.tapes.count }
        guard open < limits.tickByTickLines else {
            refuse(id, reqId, 10190, "Max number of tick-by-tick requests has been reached.")
            return
        }
        guard instrument.access == .live, instrument.kind != .index else {
            refuse(id, reqId, 10189, "Failed to request tick-by-tick data.No market data permissions for \(instrument.listing) \(instrument.kind.rawValue)")
            return
        }
        let line = TapeLine(conId: instrument.id, kind: request.text("tickType"), ignoresSize: request.flag("ignoreSize"))
        sessions[id]?.tapes[reqId] = line
        // The trades of the tape come from the servers of the history: asked for while those are away, not one comes, and no error either.
        guard !isHistoryMute else {
            sessions[id]?.tapes[reqId]?.isMute = true
            return
        }
        if let count = request.integer("numberOfTicks"), count > 0 {
            // The ticks before now come first, as history.
            let show = line.kind == "BidAsk" ? "BID_ASK" : (line.kind == "MidPoint" ? "MIDPOINT" : "TRADES")
            let past = WireMessage("HistoricalTicksRequest", [
                "numberOfTicks": count, "whatToShow": show, "endDateTime": WireTime.utcStamp(clock.now)
            ])
            if case .success(let message) = WireHistory(market: market, now: clock.now).ticks(for: past, of: instrument) {
                sendEarlierPrints(message.setting("reqId", reqId), to: id)
            }
        }
    }

    func sendTape(_ reqId: Int, _ line: TapeLine, to id: Int, _ instrument: WireInstrument, trade: WirePrint?) {
        guard !line.isMute else { return }
        let time = Int((trade?.at ?? clock.now).timeIntervalSince1970)
        var message = WireMessage("TickByTickData", ["reqId": reqId])
        switch (line.kind, trade) {
        case ("Last", .some(let trade)), ("AllLast", .some(let trade)):
            // `Last` leaves out what does not count for the tape, such as odd lots reported late.
            if line.kind == "Last", !trade.conditions.isEmpty { return }
            message.set("tickType", line.kind == "Last" ? 1 : 2)
            message.set("historicalTickLast", WireMessage("HistoricalTickLast", [
                "time": time, "tickAttribLast": WireMessage("TickAttribLast"), "price": trade.price, "size": trade.size,
                "exchange": trade.venue, "specialConditions": trade.conditions
            ]))
        case ("BidAsk", .none):
            message.set("tickType", 3)
            message.set("historicalTickBidAsk", WireMessage("HistoricalTickBidAsk", [
                "time": time, "tickAttribBidAsk": WireMessage("TickAttribBidAsk"), "priceBid": instrument.quote.bid ?? 0,
                "priceAsk": instrument.quote.ask ?? 0, "sizeBid": instrument.quote.bidSize, "sizeAsk": instrument.quote.askSize
            ]))
        case ("MidPoint", .none):
            guard let bid = instrument.quote.bid, let ask = instrument.quote.ask else { return }
            message.set("tickType", 4)
            message.set("historicalTickMidPoint", WireMessage("HistoricalTick", [
                "time": time, "price": WireNumber.rounded((bid + ask) / 2, 4), "size": Decimal(0)
            ]))
        default:
            return
        }
        send(message, to: id)
    }

    // MARK: - Following a change

    /// Tells everybody who follows this instrument, or an option on it, that its quote changed; `trade` when it did by a trade.
    func tell(_ conId: Int, trade: WirePrint?) {
        guard !hasCompetitor, !isServerLost, !isPriceFarmLost else { return }
        for id in sessions.keys.sorted() {
            guard let session = sessions[id] else { continue }
            for (reqId, line) in session.quotes.sorted(by: { $0.key < $1.key }) {
                let touches = line.conId == conId || line.legs.contains { $0.conId == conId }
                if touches {
                    if line.carriesOnlyStanding {
                        sendMarkAndShortable(reqId, line, to: id)
                    } else if let trade, !trade.countsAsLast {
                        sendUncounted(trade, reqId, line, to: id)
                    } else {
                        sendQuote(reqId, line, to: id, parts: trade == nil ? [.book] : [.trade, .day])
                    }
                } else if living == nil, ([line.conId] + line.legs.map(\.conId)).contains(where: { market.instrument($0)?.option?.underlying == conId }) {
                    // An option has no trade when its underlying has one, but its quote and its greeks move.
                    if line.carriesOnlyStanding {
                        sendMarkAndShortable(reqId, line, to: id)
                    } else {
                        sendQuote(reqId, line, to: id, parts: [.book, .model])
                    }
                }
            }
            guard let instrument = market.instrument(conId, at: clock.now) else { continue }
            for (reqId, line) in session.tapes.sorted(by: { $0.key < $1.key }) where line.conId == conId {
                sendTape(reqId, line, to: id, instrument, trade: trade)
            }
            for reqId in session.depths.keys.sorted() where session.depths[reqId]?.conId == conId { refreshDepth(reqId, on: id) }
            guard let trade, trade.countsAsLast else { continue }
            for (reqId, line) in session.bars.sorted(by: { $0.key < $1.key }) where line.conId == conId { extend(reqId, line, with: trade, on: id) }
        }
        // A living market tells them once a second, as a real one does.
        if living == nil { tellProfits() }
    }

    // MARK: - Live bars

    /// The Gateway ends every chart that is kept up to date with this error, as IB does with 162 and 10225: nothing more comes for it.
    public func endLiveBars(code: Int, text: String) {
        for id in sessions.keys.sorted() {
            for reqId in (sessions[id]?.bars ?? [:]).keys.sorted() {
                sessions[id]?.bars[reqId] = nil
                refuse(id, reqId, code, text)
            }
        }
        flush()
    }

    /// Adds a trade to the running bar of a chart that is kept up to date, and sends that bar whole.
    func extend(_ reqId: Int, _ line: BarLine, with trade: WirePrint, on id: Int) {
        let hours = market.instrument(line.conId)?.hours
        // A series only takes trades inside its venue and hours (regular vs extended).
        if let hours {
            guard market.calendar.isOpen(hours, at: trade.at, venue: line.venue, regularOnly: line.isRegularOnly) else { return }
        }
        var start = WireHistory.start(
            of: line.size, at: trade.at, in: market.calendar, hours: hours, venue: line.venue, isRegular: line.isRegularOnly
        )
        // A candle of a week or a month goes on over its days.
        if let known = line.running, line.size == .week || line.size == .month, known.start < start {
            let days = [known.start, start].map { TradeDate(easternCalendarDateOf: $0) }
            let isSame = line.size == .month ? (days[0].year, days[0].month) == (days[1].year, days[1].month)
                : days[1].calendarDays(from: days[0]) < 7 && days[1].weekday.rawValue > days[0].weekday.rawValue
            if isSame { start = known.start }
        }
        let piece = WireBar(start: start, price: trade.price, volume: NSDecimalNumber(decimal: trade.size).doubleValue, trades: 1)
        var running = line.running
        if let known = running, known.start >= start { running?.add(piece) } else { running = piece }
        sessions[id]?.bars[reqId]?.running = running
        guard let running else { return }
        let zone = market.instrument(line.conId)?.hours.zone ?? "US/Eastern"
        send(WireMessage("HistoricalDataUpdate", [
            "reqId": reqId, "historicalDataBar": WireHistory.message(running, size: line.size, formatDate: line.formatDate, zone: zone)
        ]), to: id)
    }

    func openFiveSeconds(_ request: WireMessage, on id: Int) {
        let reqId = request.integer("reqId") ?? 0
        guard let instrument = one(request.group("contract") ?? WireMessage("Contract"), reqId, on: id) else { return }
        guard request.integer("barSize") == 5 else {
            refuse(id, reqId, 321, "Error validating request.-'bH' : cause - Real-time bars have 5 seconds.")
            return
        }
        let target = "\(instrument.id) 5s"
        guard isHistoryAllowed(key: "\(target) \(request.text("whatToShow"))", target: target, weight: 1) else {
            refuse(id, reqId, 420, "Invalid Real-time Query: Historical data request pacing violation")
            return
        }
        sessions[id]?.fiveSeconds[reqId] = FiveSecondLine(conId: instrument.id, show: request.text("whatToShow"))
    }

    // MARK: - Scripting

    /// A trade. Everybody who follows the instrument hears it, options on it move, waiting orders wake or fill.
    public func trade(
        _ symbol: String, price: Double, size: Decimal = 100, venue: String = "NASDAQ", conditions: String = ""
    ) {
        guard let instrument = market.instrument(symbol) else { return }
        trade(conId: instrument.id, price: price, size: size, venue: venue, conditions: conditions)
    }

    /// A trade that is no last price: an average price, or one that is reported late. It counts for the volume, stands in RT Volume (48)
    /// and goes over the tape; the ticks of the last price (4, 5, 45) do not come.
    public func reportUncounted(_ symbol: String, price: Double, size: Decimal, venue: String = "FINRA", conditions: String = "W") {
        performDue()
        guard let known = market.instrument(symbol), var instrument = market.instruments[known.id] else { return }
        var print = WirePrint(at: clock.now, price: price, size: size, venue: venue, conditions: conditions)
        print.countsAsLast = false
        instrument.prints.append(print)
        instrument.quote.volume += size
        instrument.quote.trades += 1
        market.instruments[known.id] = instrument
        tell(known.id, trade: print)
        flush()
    }

    /// The same for any instrument the scenario holds by its number: a stock, an index, an option with a name of its own.
    public func trade(conId: Int, price: Double, size: Decimal = 100, venue: String = "NASDAQ", conditions: String = "") {
        performDue()
        guard var instrument = market.instruments[conId] else { return }
        let print = WirePrint(at: clock.now, price: price, size: size, venue: venue, conditions: conditions)
        instrument.prints.append(print)
        instrument.quote.last = price
        instrument.quote.lastSize = size
        instrument.quote.lastVenue = venue
        instrument.quote.lastAt = print.at
        instrument.quote.high = max(instrument.quote.high, price)
        instrument.quote.low = min(instrument.quote.low, price)
        instrument.quote.volume += size
        instrument.quote.trades += 1
        let half = instrument.halfSpread
        var movesQuote = false
        // A trade outside the quote takes the quote with it.
        if let bid = instrument.quote.bid, let ask = instrument.quote.ask, price < bid || price > ask {
            instrument.quote.bid = WireNumber.rounded(price - half)
            instrument.quote.ask = WireNumber.rounded(price + half)
            movesQuote = true
        }
        market.instruments[conId] = instrument
        if movesQuote { tell(conId, trade: nil) }
        tell(conId, trade: print)
        match(conId, price: price)
        moveOptions(of: conId)
        flush()
    }

    /// The orders on an instrument look at its price. Without IB's servers nothing is filled: they look when those are back.
    func match(_ conId: Int, price: Double?) {
        guard !isServerLost else { return }
        carryOut(book.marketMoved(conId, price: price, in: market, at: clock.now))
    }

    /// Orders on the options of an instrument look at the market again after it moved.
    private func moveOptions(of conId: Int) {
        let options = Set(book.working.map(\.conId)).filter { market.instrument($0)?.option?.underlying == conId }
        for option in options.sorted() {
            match(option, price: market.instrument(option, at: clock.now)?.quote.last)
        }
    }

    /// A new bid and ask. `nil` for a side means that there is none: it goes out as price -1 with size 0.
    public func quote(
        _ symbol: String, bid: Double?, ask: Double?, bidSize: Decimal = 300, askSize: Decimal = 400, bidVenue: String = "NASDAQ",
        askVenue: String = "ARCA"
    ) {
        performDue()
        guard var instrument = market.instrument(symbol) else { return }
        instrument.quote.bid = bid
        instrument.quote.ask = ask
        instrument.quote.bidSize = bidSize
        instrument.quote.askSize = askSize
        instrument.quote.bidVenue = bidVenue
        instrument.quote.askVenue = askVenue
        market.instruments[instrument.id] = instrument
        tell(instrument.id, trade: nil)
        match(instrument.id, price: nil)
        flush()
    }

    /// What a Gateway sends when it likes: the figures of an auction, the value of a fund, its word on the dividends (`A92`).
    public func change(_ symbol: String, _ change: @Sendable (inout WireInstrument) -> Void) {
        performDue()
        guard var instrument = market.instrument(symbol) else { return }
        change(&instrument)
        market.instruments[instrument.id] = instrument
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) where line.conId == instrument.id {
                sendQuote(reqId, line, to: id, parts: [.extras])
            }
        }
        flush()
    }

    /// Stops or resumes trading in an instrument (tick 49).
    public func halt(_ symbol: String, _ isHalted: Bool = true) {
        guard var instrument = market.instrument(symbol) else { return }
        instrument.quote.isHalted = isHalted
        market.instruments[instrument.id] = instrument
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) where line.conId == instrument.id {
                send(WireMessage("TickGeneric", ["reqId": reqId, "tickType": line.isDelayed ? 90 : 49, "value": isHalted ? 1.0 : 0.0]), to: id)
            }
        }
        flush()
    }

    /// The order book of an instrument, best row first. The clients get only the rows that changed.
    public func setBook(_ symbol: String, bids: [BookRow], asks: [BookRow]) {
        guard let instrument = market.instrument(symbol) else { return }
        books[instrument.id] = (bids, asks)
        for id in sessions.keys.sorted() {
            for reqId in (sessions[id]?.depths ?? [:]).keys.sorted() where sessions[id]?.depths[reqId]?.conId == instrument.id {
                refreshDepth(reqId, on: id)
            }
        }
        flush()
    }

    /// Closes the running five seconds for every `RealTimeBarsRequest`: one bar each, of the trades in those seconds.
    public func endFiveSeconds() {
        let end = Date(timeIntervalSince1970: floor(clock.now.timeIntervalSince1970 / 5) * 5)
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.fiveSeconds ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard let instrument = market.instrument(line.conId, at: clock.now) else { continue }
                let start = end.addingTimeInterval(-5)
                let trades = instrument.prints.filter { $0.at >= start && $0.at < end }
                let last = trades.last?.price ?? instrument.quote.last
                let volume = trades.reduce(Decimal(0)) { $0 + $1.size }
                send(WireMessage("RealTimeBarTick", [
                    "reqId": reqId, "time": Int(start.timeIntervalSince1970), "open": trades.first?.price ?? last,
                    "high": trades.map(\.price).max() ?? last, "low": trades.map(\.price).min() ?? last, "close": last,
                    "volume": volume, "WAP": WireNumber.text(last), "count": trades.count
                ]), to: id)
            }
        }
        flush()
    }
}

extension WireInstrument {
    /// Open contracts of an option: more near the price, fewer far away. Always the same for the same option.
    var openInterest: Int {
        guard option != nil else { return 0 }
        return Int(WirePath.noise(UInt64(id), 21) * 9_000) + 40
    }
}
