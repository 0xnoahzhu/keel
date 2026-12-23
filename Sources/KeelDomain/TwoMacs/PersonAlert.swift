import Foundation

/// An alert as the person made it: what it watches, for what, and whether it is on.
///
/// What the engine of one Mac knows beside that stays there: sounds, marks on the chart, the last value, headlines it has
/// seen, that it is quiet for today. So does the position an alert is on: only its contract and its account are here.
public struct PersonAlert: PersonThing, Identifiable {
    public enum Watched: String, Sendable, Hashable, Codable {
        case symbol, position, option
        /// An option that the person holds.
        case optionPosition
        case account
    }

    /// What is needed to find the contract again at IB.
    public struct Instrument: Sendable, Hashable, Codable {
        public let symbol: String
        public let kind: AssetKind
        public let option: OptionSpec?
        public let conId: Int?
        public let name: String?
        public let primaryExchange: String?
        public let minTick: Double

        public init(_ contract: Contract) {
            symbol = contract.symbol
            kind = contract.kind
            option = contract.option
            conId = contract.conId
            name = contract.name
            primaryExchange = contract.primaryExchange
            minTick = contract.minTick
        }

        public func contract() throws(DomainScopeError) -> Contract {
            try Contract(
                conId: conId, symbol: symbol, name: name, kind: kind, primaryExchange: primaryExchange, option: option, minTick: minTick
            )
        }

        public func isSame(as other: Instrument) -> Bool {
            symbol == other.symbol && kind == other.kind && option?.expiry == other.option?.expiry
                && option?.strike == other.option?.strike && option?.right == other.option?.right
                && option?.multiplier == other.option?.multiplier && option?.tradingClass == other.option?.tradingClass
        }
    }

    public let id: String
    public let watched: Watched
    /// `nil` for an alert on the account.
    public let instrument: Instrument?
    /// The account of an alert on a position, an order or a figure of the account. `nil`: it is watched in every account.
    public let account: AccountNumber?
    public let kind: AlertKindId
    /// The values of the condition by the names of their fields.
    public let numbers: [String: Double]
    public let choices: [String: String]
    public let priceBasis: AlertPriceBasis?
    public let indicatorTiming: AlertIndicatorTriggerTiming
    public let referencePrice: Double?
    public let level: Double?
    public let repeatRule: AlertRepeatRule
    public let hours: AlertHoursChoice
    public let note: String
    public let isOn: Bool
    public let offReason: AlertOffReason?
    public let isFromChart: Bool

    /// `account`: the one the alert belongs to, `nil` when it belongs to none.
    public init(_ rule: AlertRule, account: AccountNumber?) {
        id = rule.id
        watched = switch rule.subject {
        case .symbol: .symbol
        case .stockPosition: .position
        case .option(_, let position): position == nil ? .option : .optionPosition
        case .account: .account
        }
        instrument = rule.subject.contract.map(Instrument.init)
        self.account = account
        kind = rule.condition.kind
        var numbers: [String: Double] = [:]
        var choices: [String: String] = [:]
        for (field, value) in rule.condition.parameters.storage {
            switch value {
            case .number(let number): if number.isFinite { numbers[field.rawValue] = number }
            case .choice(let choice): choices[field.rawValue] = choice
            }
        }
        self.numbers = numbers
        self.choices = choices
        priceBasis = rule.condition.priceBasis
        indicatorTiming = rule.condition.indicatorTiming
        referencePrice = rule.condition.capturedReferencePrice.flatMap { $0.isFinite ? $0 : nil }
        level = rule.chartLevelPrice.flatMap { $0.isFinite ? $0 : nil }
        repeatRule = rule.repeatRule
        hours = rule.hours
        note = rule.note
        isOn = rule.isEnabled
        offReason = rule.offReason
        isFromChart = rule.createdViaGesture
    }

    public var key: String { id }

    public func saysTheSame(as other: PersonAlert) -> Bool {
        watchesTheSame(as: other) && repeatRule == other.repeatRule && note == other.note && isOn == other.isOn
            && offReason == other.offReason
    }

    /// Whether what was seen for one of them still holds for the other.
    private func watchesTheSame(as other: PersonAlert) -> Bool {
        let isSameInstrument = switch (instrument, other.instrument) {
        case (let own?, let others?): own.isSame(as: others)
        case (nil, nil): true
        default: false
        }
        return isSameInstrument && watched == other.watched && account == other.account && kind == other.kind
            && numbers == other.numbers && choices == other.choices && priceBasis == other.priceBasis
            && indicatorTiming == other.indicatorTiming && referencePrice == other.referencePrice && level == other.level
            && hours == other.hours
    }

    /// Whether it can be watched only with the position, which comes from IB and not from the file.
    public var needsPosition: Bool { watched == .position || watched == .optionPosition }

    private var condition: AlertCondition {
        var parameters = AlertParameterValues()
        for (field, number) in numbers { AlertFieldKey(rawValue: field).map { parameters[$0] = .number(number) } }
        for (field, choice) in choices { AlertFieldKey(rawValue: field).map { parameters[$0] = .choice(choice) } }
        return AlertCondition(
            kind: kind, parameters: parameters, priceBasis: priceBasis, indicatorTiming: indicatorTiming,
            capturedReferencePrice: referencePrice
        )
    }

    /// The alert for the engine of this Mac.
    ///
    /// `old` is the one with the same id that is there. When it watches the same thing it keeps what it has seen; else the
    /// alert begins at `now`: what happened before makes no sound, and its first value only sets the side it stands on.
    /// `nil` when it needs a position and none is given.
    public func rule(replacing old: AlertRule? = nil, position: Position? = nil, now: Date) throws(DomainScopeError) -> AlertRule? {
        if let old, old.id == id, watchesTheSame(as: PersonAlert(old, account: account)) {
            var watch = old.watch
            if isOn && !old.isEnabled { watch = AlertWatchState(knowsSide: false) }
            return old.copying(
                repeatRule: repeatRule, note: note, isEnabled: isOn, offReason: .some(offReason),
                isArmed: isOn && !old.isEnabled ? true : old.isArmed, watch: watch
            )
        }
        let subject: AlertSubject
        switch (watched, instrument) {
        case (.account, _):
            subject = .account
        case (.symbol, let instrument?):
            subject = .symbol(try instrument.contract())
        case (.option, let instrument?):
            subject = .option(contract: try instrument.contract(), position: nil)
        case (.position, let instrument?), (.optionPosition, let instrument?):
            guard let position, Instrument(position.contract).isSame(as: instrument) else { return nil }
            subject = .forPosition(position)
        case (_, nil):
            throw .emptySymbol
        }
        return try AlertRule(
            id: id, subject: subject, condition: condition, repeatRule: repeatRule, hours: hours, note: note, isEnabled: isOn,
            offReason: offReason, createdAt: now, createdViaGesture: isFromChart,
            chartLevelPrice: level, allowIndexAlerts: true, watch: AlertWatchState(knowsSide: false)
        )
    }

    /// How the alert reads in a sentence, for the window that says what a file brings. Nobody watches it, so no position is needed.
    public func ruleToRead(now: Date) -> AlertRule? {
        if let rule = try? rule(now: now) { return rule }
        guard let contract = try? instrument?.contract() else { return nil }
        let subject: AlertSubject = contract.kind == .option ? .option(contract: contract, position: nil) : .symbol(contract)
        return try? AlertRule(
            id: id, subject: subject, condition: condition, repeatRule: repeatRule, hours: hours, note: note, isEnabled: isOn,
            offReason: offReason, createdAt: now, createdViaGesture: isFromChart, chartLevelPrice: level, allowIndexAlerts: true
        )
    }

    /// Whether every part of it belongs together, as in an alert that Keel has made.
    var isWhole: Bool {
        guard !id.isEmpty, numbers.keys.allSatisfy({ AlertFieldKey(rawValue: $0) != nil }),
              choices.keys.allSatisfy({ AlertFieldKey(rawValue: $0) != nil }) else { return false }
        guard watched != .account else { return instrument == nil }
        guard let contract = try? instrument?.contract() else { return false }
        return (contract.kind == .option) == (watched == .option || watched == .optionPosition)
    }
}
