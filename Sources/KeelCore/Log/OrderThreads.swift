import Foundation
import KeelDomain

/// The threads of the orders in the log: every line about one order has the same number of Keel's own (`order`), from the
/// opening of its window to its last fill, although the number of the broker is known only when it was sent.
@MainActor
final class OrderThreads {
    /// What a thread is about before the broker has given the order a number.
    enum Subject: Hashable {
        /// The draft of a contract. A window that was closed and is opened again goes on with it.
        case draft(contractId: String)
        /// A working order of the broker, by its id.
        case order(id: String)
        /// A review without a window behind it: closing, a combination, an exercise.
        case review(contractId: String)
    }

    private let log: KeelLog
    private let clock: any KeelClock
    private var numbers: [Subject: Int] = [:]
    /// The draft as the last line had it.
    private var written: [Subject: LogFields] = [:]
    private var statuses: [String: LogFields] = [:]
    /// The id of the lists for the number of IB and the client: a fill has only these two.
    private var idsOfOrders: [String: String] = [:]
    /// What Keel sent in this run: its fills have to add up to what the order says.
    private(set) var sentIds: Set<String> = []
    /// What is on its way and has no number of the broker yet. Its first status often comes before the answer.
    private var onTheirWay: [(number: Int, request: BrokerOrderRequest)] = []
    /// While a price that Keel proposes goes along with the market: nobody changed the draft then.
    var isFollowingMarket = false
    /// The thread of the review that is open.
    private(set) var reviewed: (subject: Subject, number: Int)?

    init(log: KeelLog, clock: any KeelClock) {
        self.log = log
        self.clock = clock
    }

    func number(of subject: Subject) -> Int {
        if let number = numbers[subject] { return number }
        let number = log.nextNumber()
        numbers[subject] = number
        return number
    }

    private func write(_ event: String, _ number: Int, _ contract: Contract?, _ fields: LogFields) {
        var line: LogFields = ["order": number]
        if let contract {
            line = line.with(LogFields(contract: contract)).with(["tradeDate": contract.sessionSchedule().tradeDate(at: clock.now)])
        }
        log.write(.order, event, line.with(fields))
    }

    // MARK: - The window

    /// The window, or what stands in it, has changed: what was typed is written as Keel understood it, only the fields that are
    /// different from before.
    func draftChanged(_ draft: OrderDraft?) {
        guard !log.isSilent, let draft else { return }
        let subject = Subject.draft(contractId: draft.contract.id)
        let fields = LogFields(draft: draft)
        guard let before = written[subject] else {
            written[subject] = fields
            write("opened", number(of: subject), draft.contract, fields)
            return
        }
        guard before != fields else { return }
        written[subject] = fields
        guard !isFollowingMarket else { return }
        var changed = LogFields(fields.filter { before[$0.key] != $0.value })
        let gone = before.map(\.key).filter { fields[$0] == nil }
        if !gone.isEmpty { changed["removed"] = gone.logValue }
        write("understood", number(of: subject), draft.contract, changed)
    }

    /// The letters themselves, as they were typed into a field of the window.
    func typed(_ text: String, in field: String, of contract: Contract, changing orderId: String?) {
        guard !log.isSilent else { return }
        let subject = orderId.map(Subject.order) ?? .draft(contractId: contract.id)
        write("typed", number(of: subject), contract, ["field": field, "typed": text])
    }

    func draftDiscarded(contractId: String) {
        let subject = Subject.draft(contractId: contractId)
        guard let number = numbers.removeValue(forKey: subject) else { return }
        written[subject] = nil
        write("discarded", number, nil, ["contract": contractId])
    }

    // MARK: - The review

    func reviewOpened(_ review: OrderReviewViewModel, changes orderId: String?, quote: Quote?, quoteAge: Double?) {
        guard !log.isSilent else { return }
        let contract = review.environment.contract
        let subject: Subject = if let orderId { .order(id: orderId) }
            else if review.ticket != nil { .draft(contractId: contract.id) }
            else { .review(contractId: contract.id) }
        let number = number(of: subject)
        reviewed = (subject, number)
        write("review-opened", number, contract, shown(review, quote, quoteAge))
    }

    /// Everything that stood on the sheet, at its opening and once more at Confirm.
    private func shown(_ review: OrderReviewViewModel, _ quote: Quote?, _ age: Double?) -> LogFields {
        let preview = review.preview
        let rows = review.details + review.comboFigures + review.exerciseRows + preview.lines
        return [
            "what": review.kind.rawValue, "sentence": review.sentence,
            "changes": review.changes.isEmpty ? nil : review.changes.map { "\($0.label): \($0.before) -> \($0.after)" },
            "legs": review.legs.isEmpty ? nil : review.legs.map { "\($0.sideText) \($0.quantityText) \($0.instrumentText) \($0.priceText)" },
            "shown": rows.isEmpty ? nil : rows.map { "\($0.label): \($0.value)" },
            "alsoShown": review.notes.isEmpty ? nil : review.notes,
            "hours": review.hours?.status,
            "margin": preview.marginRows.isEmpty ? nil : preview.marginRows.map { "\($0.label): \($0.before) \($0.change) \($0.after)" },
            "asking": preview.askingText, "refusal": preview.refusalText, "cannotSend": preview.cannotSendText,
            "ifItFills": review.impactCells.map { "\($0.title): \($0.value) \($0.detail)" },
            "warnings": review.warnings.isEmpty ? nil : review.warnings.map { "\($0.isTicked ? "[x] " : "")\($0.text)" },
            "quote": quote.map { LogFields(quote: $0) }, "age": age,
            "confirm": review.footer.isConfirmEnabled, "state": review.footer.statusText
        ]
    }

    func previewAnswered(_ preview: OrderWhatIfPreview, contract: Contract) {
        write("preview", reviewed?.number ?? number(of: .review(contractId: contract.id)), contract, LogFields(preview: preview))
    }

    func previewFailed(_ error: any Error, contract: Contract) {
        guard !(error is CancellationError) else { return }
        write("preview", reviewed?.number ?? number(of: .review(contractId: contract.id)), contract, ["error": LogFields(error: error)])
    }

    func confirmed(_ review: OrderReviewViewModel, quote: Quote?, quoteAge: Double?) {
        guard !log.isSilent, let reviewed else { return }
        write("confirm", reviewed.number, review.environment.contract, shown(review, quote, quoteAge))
    }

    func reviewClosed(why: String) {
        guard let reviewed else { return }
        write("review-closed", reviewed.number, nil, ["why": why])
        self.reviewed = nil
        if case .review = reviewed.subject { numbers[reviewed.subject] = nil }
    }

    // MARK: - Sending

    /// The number under which an order goes out: that of its review, or a new one.
    func sending(_ what: String, contract: Contract?, id: String? = nil, _ fields: LogFields) -> Int {
        let number = if let id { number(of: .order(id: id)) } else { reviewed?.number ?? log.nextNumber() }
        write(what, number, contract, fields.with(["id": id]))
        return number
    }

    /// A new order goes out, and no answer is there yet.
    func placing(_ request: BrokerOrderRequest) -> Int {
        let number = sending("placing", contract: request.contract, LogFields(request: request))
        onTheirWay.append((number, request))
        return number
    }

    /// The answer came, or an error.
    func answered(_ number: Int) { onTheirWay.removeAll { $0.number == number } }

    /// The number of an order that the broker names. One that nobody has heard of can be the one that was just sent.
    private func number(of order: Order) -> Int {
        let subject = Subject.order(id: order.id)
        if numbers[subject] == nil, order.parentId == nil, let place = onTheirWay.firstIndex(where: { _, request in
            request.contract.id == order.contract.id && request.side == order.side && Decimal(request.quantity) == order.totalQuantity
                && request.orderType == order.orderType && request.limitPrice == order.limitPrice
        }) {
            numbers[subject] = onTheirWay.remove(at: place).number
        }
        return number(of: subject)
    }

    func sent(_ order: Order, number: Int, tookSince start: ContinuousClock.Instant) {
        numbers[.order(id: order.id)] = number
        sentIds.insert(order.id)
        // The next draft of the contract is another order.
        if let reviewed, reviewed.number == number, case .draft = reviewed.subject {
            numbers[reviewed.subject] = nil
            written[reviewed.subject] = nil
        }
        write("sent", number, order.contract, LogFields(order: order).with(["took": start.duration(to: .now)]))
    }

    /// Refused by IBKR, by the trade gate or by a check of Keel.
    func refused(_ what: String, number: Int, by whom: String, _ fields: LogFields) {
        write("refused", number, nil, (["what": what, "by": whom] as LogFields).with(fields))
    }

    // MARK: - What the broker says

    private static let maxTrackedOrders = 256
    /// Order IDs that have reached a terminal status, oldest first: working GTC orders are never pruned (`A138`).
    private var terminalOrderIds: [String] = []
    private var terminalOrderIdSet: Set<String> = []

    private func pruneTrackedOrdersIfNeeded() {
        guard terminalOrderIds.count > Self.maxTrackedOrders else { return }
        let keepCount = Self.maxTrackedOrders * 3 / 4
        var skipped: [String] = []
        while terminalOrderIds.count > keepCount {
            let oldestId = terminalOrderIds.removeFirst()
            if case .order(let reviewedId)? = reviewed?.subject, reviewedId == oldestId {
                skipped.append(oldestId)
                continue
            }
            terminalOrderIdSet.remove(oldestId)
            statuses.removeValue(forKey: oldestId)
            numbers.removeValue(forKey: .order(id: oldestId))
            sentIds.remove(oldestId)
        }
        if !skipped.isEmpty {
            terminalOrderIds.insert(contentsOf: skipped, at: 0)
        }
        if idsOfOrders.count > Self.maxTrackedOrders * 2 {
            let liveOrderIds = Set(statuses.keys)
            for (k, v) in idsOfOrders where !liveOrderIds.contains(v) {
                idsOfOrders.removeValue(forKey: k)
            }
        }
    }

    /// Each status once, also of an order that Keel did not send: it gets its number here.
    func statusCame(_ order: Order) {
        guard !log.isSilent else { return }
        idsOfOrders["\(order.clientId) \(order.orderId)"] = order.id
        let fields = LogFields(order: order)
        guard statuses[order.id] != fields else { return }
        statuses[order.id] = fields
        if order.status.isTerminal {
            if terminalOrderIdSet.insert(order.id).inserted {
                terminalOrderIds.append(order.id)
            }
        } else if terminalOrderIdSet.remove(order.id) != nil {
            terminalOrderIds.removeAll { $0 == order.id }
        }
        write("status", number(of: order), order.contract, fields)
        if order.status.isTerminal { pruneTrackedOrdersIfNeeded() }
    }

    func fillCame(_ fill: OrderExecution, isAgain: Bool) {
        guard !log.isSilent else { return }
        let orderId = idsOfOrders["\(fill.clientId) \(fill.orderId)"]
        let number = orderId.map { number(of: .order(id: $0)) }
        write(isAgain ? "fill-corrected" : "fill", number ?? 0, fill.contract, LogFields(fill: fill).with(["id": orderId]))
    }

    /// The broker has named the order that is being sent, and the name is on the disk before its first byte leaves.
    func writtenDown(_ orderId: String, _ order: OrderDraft?, isChange: Bool) {
        if !isChange, numbers[.order(id: orderId)] == nil, let order, let on = onTheirWay.last(where: { $0.request.contract.id == order.contract.id }) {
            numbers[.order(id: orderId)] = on.number
        }
        told("written-down", orderId: orderId, ["isChange": isChange, "symbol": order?.contract.symbol])
    }

    func told(_ event: String, orderId: String, _ fields: LogFields) {
        write(event, number(of: .order(id: orderId)), nil, fields.with(["id": orderId]))
    }

    /// The connection was given up, and what the log had to say about orders begins again.
    func forgetDrafts() {
        for case .draft(let id) in Array(numbers.keys) { draftDiscarded(contractId: id) }
    }
}

extension LogFields {
    /// An order as it is being written. Its note is typed text and stays out.
    init(draft: OrderDraft) {
        self = [
            "side": draft.side, "type": draft.orderType, "sizeBy": String(describing: draft.sizeMode), "quantity": draft.quantity,
            "dollars": draft.dollarAmount, "risk": draft.riskDollars,
            // A price that Keel proposes follows the market with every quote; the review has it.
            "limit": draft.proposedPrices.contains(.limit) ? nil : draft.limitPrice,
            "stop": draft.proposedPrices.contains(.stop) ? nil : draft.stopPrice,
            "trigger": draft.proposedPrices.contains(.trigger) ? nil : draft.triggerPrice, "trailing": draft.trailing.map { String(describing: $0) }, "initialStop": draft.initialStop,
            "limitOffset": draft.limitOffset, "offset": draft.offsetValue, "priceCap": draft.priceCap,
            "bracketStop": draft.hasBracket && !draft.proposedPrices.contains(.bracketStop) ? draft.bracketStopPrice : nil,
            "bracketTarget": draft.hasBracket && !draft.proposedPrices.contains(.bracketTarget) ? draft.bracketTargetPrice : nil,
            "tif": draft.tif, "goodTill": draft.goodTillDate, "goodAfter": draft.goodAfterTime,
            "hours": String(describing: draft.tradingHours), "algo": draft.algoStrategy, "displaySize": draft.displaySize,
            "conditions": draft.conditions.isEmpty ? nil : draft.conditions.count, "closes": draft.isClosingPosition ? true : nil,
            "proposed": draft.proposedPrices.isEmpty ? nil : draft.proposedPrices.map { String(describing: $0) }.sorted()
        ]
    }
}
