import Foundation
import KeelDomain
import KeelStorage

/// How a review ended.
public enum OrderReviewOutcome: Sendable, Hashable {
    /// Sent to IBKR, with the sentence for the status line.
    case sent(text: String)
    case cancelled
}

/// Identifies one review session and the version of its content that the window has drawn (`A188`).
public struct ShownReview: Sendable, Hashable {
    public let sessionId: UUID
    public let contentVersion: UInt64

    public init(sessionId: UUID, contentVersion: UInt64) {
        self.sessionId = sessionId
        self.contentVersion = contentVersion
    }
}

/// Runs one review sheet: asks for the preview, counts the 0.6 seconds on the clock, sends the confirmed order.
///
/// The store hands in how to ask and how to send, both behind its trade gate. An answer that comes after a fix or after
/// the sheet closed is dropped.
@MainActor
public final class OrderReviewSession {
    public struct Actions {
        public var preview: @MainActor (BrokerOrderRequest) async throws -> OrderWhatIfPreview
        public var send: @MainActor (OrderReviewSubmission) async throws -> Void

        public init(
            preview: @escaping @MainActor (BrokerOrderRequest) async throws -> OrderWhatIfPreview,
            send: @escaping @MainActor (OrderReviewSubmission) async throws -> Void
        ) {
            self.preview = preview
            self.send = send
        }
    }

    /// An answer that was lost belongs to the review that sent it (A106).
    public let id = UUID()
    public private(set) var review: OrderReviewViewModel
    /// Grows with every change that alters what is sent or what the person reads (`A188`).
    public private(set) var contentVersion: UInt64 = 1
    public var shownIdentity: ShownReview { ShownReview(sessionId: id, contentVersion: contentVersion) }
    public private(set) var outcome: OrderReviewOutcome?
    /// Called after every change of `review`, and when the review ended.
    public var onChange: (@MainActor () -> Void)?

    /// Keel asks again once by itself; after that only the person does.
    var hasAskedByItself = false
    /// The sheet was left while the closing order waited for its cancels, and what it failed with then (A114).
    var wasLeft = false
    var failedClose: FailedClose?

    private let clock: any KeelClock
    private let actions: Actions
    private var round = 0
    private var previewTask: Task<Void, Never>?
    private var armingTask: Task<Void, Never>?
    private var armingStartedAt: Date?
    private var hasDrawnCurrentArming = false
    private var isShownVisible = false
    private var lastFingerprint: OrderReviewViewModel.ContentFingerprint

    public init(review: OrderReviewViewModel, clock: any KeelClock, actions: Actions) {
        self.review = review
        self.clock = clock
        self.actions = actions
        self.lastFingerprint = review.contentFingerprint
    }

    /// Opens the sheet: asks IBKR immediately; the 0.6 s arming delay waits until the window has drawn this review while visible (`A188`).
    public func start() {
        stopTasks()
        guard outcome == nil else { return }
        round += 1
        let current = round
        hasDrawnCurrentArming = false
        noteIfContentChanged()
        guard let request = review.previewRequest else {
            onChange?()
            return
        }
        let ask = actions.preview
        previewTask = Task { [weak self] in
            do {
                let preview = try await ask(request)
                self?.update(in: current) { $0.receive(preview: preview) }
            } catch {
                self?.update(in: current) { $0.receive(previewFailure: error) }
            }
        }
        onChange?()
    }

    /// Notes that the window has really drawn `version` of this review; starts or pauses the 0.6 s arming delay on the store's clock.
    public func noteDrawn(version: UInt64, isVisible: Bool) {
        guard outcome == nil else { return }
        if isVisible && version == contentVersion { hasDrawnCurrentArming = true }
        setVisibility(isVisible)
    }

    /// Updates whether the drawn review is currently visible (not hidden, miniaturized, or covered by the lock).
    /// While not visible, no arming time passes on the store's clock (`A188`).
    public func setVisibility(_ visible: Bool) {
        guard outcome == nil else { return }
        if !visible {
            isShownVisible = false
            if let started = armingStartedAt {
                let elapsed = max(0, clock.now.timeIntervalSince(started))
                armingStartedAt = nil
                armingTask?.cancel()
                armingTask = nil
                if elapsed > 0, !review.arming.hasWaitedArmingDelay {
                    let capped = min(elapsed, max(0, ReviewArmingState.requiredArmingDelaySeconds - review.arming.elapsedSeconds))
                    if capped > 0 { review.advanceTime(by: capped) }
                }
            } else {
                armingTask?.cancel()
                armingTask = nil
            }
            return
        }
        isShownVisible = true
        guard hasDrawnCurrentArming, !review.arming.hasWaitedArmingDelay, armingTask == nil else { return }
        let current = round
        let clock = clock
        let remaining = max(0, ReviewArmingState.requiredArmingDelaySeconds - review.arming.elapsedSeconds)
        let duration: Duration = review.arming.elapsedSeconds == 0
            ? ReviewArmingState.requiredArmingDuration
            : .milliseconds(max(1, Int64((remaining * 1_000).rounded())))
        armingStartedAt = clock.now
        armingTask = Task { [weak self] in
            guard (try? await clock.sleep(for: duration)) != nil else { return }
            self?.finishArmingWait(in: current)
        }
    }

    /// Restarts the 0.6 s arming delay from zero (used when Confirm was attempted against an older review).
    func restartArming() {
        guard outcome == nil, !review.arming.isSending else { return }
        armingTask?.cancel()
        armingTask = nil
        armingStartedAt = nil
        hasDrawnCurrentArming = false
        review.resetArmingDelay()
        noteIfContentChanged()
        onChange?()
    }

    private func finishArmingWait(in answeredRound: Int) {
        guard answeredRound == round, outcome == nil, isShownVisible, let started = armingStartedAt else { return }
        let elapsed = max(0, clock.now.timeIntervalSince(started))
        armingStartedAt = nil
        armingTask = nil
        let needed = max(0, ReviewArmingState.requiredArmingDelaySeconds - review.arming.elapsedSeconds)
        let delta = elapsed + 1e-6 >= needed ? max(elapsed, needed) : elapsed
        update(in: answeredRound) { $0.advanceTime(by: delta) }
        if !review.arming.hasWaitedArmingDelay { setVisibility(true) }
    }

    private func noteIfContentChanged() {
        let now = review.contentFingerprint
        guard now != lastFingerprint else { return }
        lastFingerprint = now
        contentVersion &+= 1
    }

    private func update(in answeredRound: Int, _ change: (inout OrderReviewViewModel) -> Void) {
        guard answeredRound == round, outcome == nil else { return }
        change(&review)
        noteIfContentChanged()
        onChange?()
    }

    private func stopTasks() {
        previewTask?.cancel()
        previewTask = nil
        armingTask?.cancel()
        armingTask = nil
        armingStartedAt = nil
    }

    /// Takes the trade gate, the position and the working orders as they are now.
    public func receive(
        _ environment: OrderTicketEnvironment, workingOrders: [Order], finishedOrders: [CompletedOrder]? = nil, positions: [Position]? = nil
    ) {
        var startsAnew = false
        let hadWaited = review.arming.hasWaitedArmingDelay
        let hadElapsed = review.arming.elapsedSeconds
        update(in: round) {
            $0.receive(environment, workingOrders: workingOrders, finishedOrders: finishedOrders, positions: positions)
            startsAnew = $0.takeMustStartAnew()
        }
        if startsAnew {
            start()
        } else if (hadWaited && !review.arming.hasWaitedArmingDelay) || (hadElapsed > 0 && review.arming.elapsedSeconds == 0) {
            armingTask?.cancel()
            armingTask = nil
            armingStartedAt = nil
            hasDrawnCurrentArming = false
        }
    }

    /// See `OrderReviewViewModel.holdBackClosing`.
    func holdBackClosing(_ environment: OrderTicketEnvironment, workingOrders: [Order], finishedOrders: [CompletedOrder]? = nil) -> Bool {
        var isHeldBack = false
        update(in: round) { isHeldBack = $0.holdBackClosing(environment, workingOrders: workingOrders, finishedOrders: finishedOrders) }
        return isHeldBack
    }

    public func toggleWarning(_ id: String) {
        update(in: round) { $0.toggleWarning(id) }
    }

    /// Repairs a refused order with other trading hours and asks again.
    public func useHours(_ choice: TradingHoursChoice) {
        guard outcome == nil, review.useHours(choice) else { return }
        start()
    }

    func changeContracts(_ change: (inout OrderReviewViewModel) -> Bool) {
        guard outcome == nil, change(&review) else { return }
        start()
    }

    /// See `OrderReviewViewModel.replacedOrderEnded`.
    func replacedOrderEnded(_ id: String, text: String, isLast: Bool) {
        guard outcome == nil else { return }
        update(in: round) { _ = $0.replacedOrderEnded(id, text: text, isLast: isLast) }
    }

    /// Puts the question again that got no answer.
    func askPreviewAgain() {
        guard outcome == nil, review.askAgain() else { return }
        start()
    }

    public func useSuggestedSize() {
        guard outcome == nil, !review.arming.isSending, review.useSuggestedSize() else { return }
        start()
    }

    /// Sends the order when the review is armed. A refusal keeps the sheet open with its reason.
    public func confirm() async {
        guard outcome == nil, let submission = review.confirm() else { return }
        let current = round
        noteIfContentChanged()
        onChange?()
        do {
            try await actions.send(submission)
            guard current == round, outcome == nil else { return }
            finish(.sent(text: review.sentText))
        } catch {
            update(in: current) { $0.sendingFailed(error) }
        }
    }

    /// The lists of the next connection told what became of an order whose answer was lost.
    func resolve(hasArrived: Bool) {
        guard outcome == nil, review.isAnswerUnknown else { return }
        if hasArrived { finish(.sent(text: review.sentText)) } else { update(in: round) { $0.didNotArrive() } }
    }

    /// Closes the sheet. The draft stays as it is. While an order is being sent the sheet stays.
    public func cancel() {
        guard outcome == nil, !review.arming.isSending else { return }
        finish(.cancelled)
    }

    /// Keel ends, or goes to another account: nothing is shown and counted any more. An order that is on its way stays on its way.
    func abandon() {
        stopTasks()
        onChange = nil
    }

    private func finish(_ result: OrderReviewOutcome) {
        outcome = result
        stopTasks()
        onChange?()
    }
}

// MARK: - Cancelling Orders

/// The alerts before an order is cancelled (`FEATURE-SPEC.md` §8). The one for a single order can rest for the day.
public enum CancelOrderAlerts {
    public static func single(
        _ order: Order,
        quote: Quote?,
        schedule: SessionSchedule,
        now: Date,
        localizer: Localizer,
        wording: OrderWordingChoice = .long,
        // What filled already, and the stop and the target of an entry.
        more: String? = nil,
        // Whether `Do not ask again today` has a meaning for this order.
        mayRest: Bool = true
    ) -> ConfirmationAlertOverlay {
        let sentence = TradingPhrases(localizer: localizer, now: now)
            .sentence(for: order, quote: quote, schedule: schedule, now: now, wording: wording)
        return ConfirmationAlertOverlay(
            kind: .cancelSingleOrder(orderId: order.id),
            title: localizer.string("review.cancelAlert.title"),
            message: [localizer.format("review.cancelAlert.message", sentence), more].compactMap(\.self).joined(separator: "\n\n"),
            buttons: [
                AlertButtonSpec(id: "keep", title: localizer.string("review.cancelAlert.keep"), role: .cancel),
                AlertButtonSpec(id: "cancel", title: localizer.string("review.cancelAlert.cancel"), role: .destructive)
            ],
            suppressionLabel: mayRest ? localizer.string("review.cancelAlert.suppress") : nil
        )
    }

    /// Plain short label for an unshown open order (`A230`), for example `ES futures buy 1`, `EUR.USD sell 20,000`, `AAPL buy $5,000`.
    public static func unshownLabel(for order: UnshownOrder, localizer: Localizer) -> String {
        let rawSymbol = !order.symbol.isEmpty ? order.symbol : (order.localSymbol ?? "")
        let currency = order.currency?.isEmpty == false ? order.currency : nil
        let subject: String
        switch order.contractKind {
        case .forex:
            if !rawSymbol.isEmpty, let currency, !rawSymbol.contains(".") {
                subject = "\(rawSymbol).\(currency)"
            } else if !rawSymbol.isEmpty {
                subject = rawSymbol.contains(".") ? rawSymbol : "\(rawSymbol) \(localizer.string("cancelall.unshown.kind.forex"))"
            } else {
                subject = localizer.string("cancelall.unshown.kind.forex")
            }
        case .stock:
            let base = rawSymbol.isEmpty ? localizer.string("cancelall.unshown.unknownOrder") : rawSymbol
            if let currency, currency != "USD" {
                subject = "\(base) \(currency)"
            } else {
                subject = base
            }
        case .option:
            let kind = localizer.string("cancelall.unshown.kind.option")
            let base = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
            if let currency, currency != "USD" {
                subject = "\(base) \(currency)"
            } else {
                subject = base
            }
        case .combo:
            let kind = localizer.string("cancelall.unshown.kind.combo")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .future:
            let kind = localizer.string("cancelall.unshown.kind.future")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .futureOption:
            let kind = localizer.string("cancelall.unshown.kind.futureOption")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .bond:
            let kind = localizer.string("cancelall.unshown.kind.bond")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .crypto:
            let kind = localizer.string("cancelall.unshown.kind.crypto")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .fund:
            let kind = localizer.string("cancelall.unshown.kind.fund")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .warrant:
            let kind = localizer.string("cancelall.unshown.kind.warrant")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .commodity:
            let kind = localizer.string("cancelall.unshown.kind.commodity")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .cfd:
            let kind = localizer.string("cancelall.unshown.kind.cfd")
            subject = rawSymbol.isEmpty ? kind : "\(rawSymbol) \(kind)"
        case .other(let raw):
            if !rawSymbol.isEmpty, !raw.isEmpty {
                subject = "\(rawSymbol) \(raw)"
            } else if !rawSymbol.isEmpty {
                subject = rawSymbol
            } else if !raw.isEmpty {
                subject = raw
            } else {
                subject = localizer.string("cancelall.unshown.unknownOrder")
            }
        }

        var parts: [String] = [subject]
        if let side = order.side {
            parts.append(localizer.string(side == .buy ? "cancelall.unshown.buy" : "cancelall.unshown.sell"))
        }
        if let qty = order.totalQuantity, qty > 0 {
            parts.append(KeelFormat.quantity(qty))
        } else if let cash = order.cashQuantity, cash.isFinite, cash > 0 {
            let isWhole = abs(cash - cash.rounded()) < 0.005
            let decimals = isWhole ? 0 : 2
            if currency == nil || currency == "USD" {
                parts.append(KeelFormat.usd(cash, decimals: decimals))
            } else if let currency {
                parts.append("\(KeelFormat.decimal(cash, decimals: decimals)) \(currency)")
            }
        }
        return parts.joined(separator: " ")
    }

    /// `staying`: the orders of other programs that this does not reach. `orders`: the names of those that it does.
    public static func all(
        count: Int,
        staying: Int = 0,
        orders: [String] = [],
        added: [String] = [],
        unshown: [String] = [],
        unshownCount: Int? = nil,
        unshownChanged: Bool = false,
        localizer: Localizer
    ) -> ConfirmationAlertOverlay {
        let whatHappens = staying == 0 ? localizer.string("review.cancelAlert.allMessage")
            : staying == 1 ? localizer.string("review.cancelAlert.ownMessageOne")
            : localizer.format("review.cancelAlert.ownMessage", KeelFormat.integer(staying))
        let isNew: String? = !added.isEmpty
            ? (added.count == 1
                ? localizer.format("cancelall.isNewOne", added[0])
                : localizer.format("cancelall.isNew", added.joined(separator: localizer.string("phrase.list.semicolon"))))
            : (unshownChanged ? localizer.string("cancelall.unshownChanged") : nil)
        let list = orders.isEmpty ? nil : orders.joined(separator: "\n")
        let totalUnshown = unshownCount ?? unshown.count
        let unshownLine: String? = (totalUnshown > 0 && !unshown.isEmpty)
            ? (totalUnshown == 1
                ? localizer.format("cancelall.unshownOne", unshown[0])
                : localizer.format("cancelall.unshown", KeelFormat.integer(totalUnshown), localizer.list(unshown)))
            : nil
        return ConfirmationAlertOverlay(
            kind: .cancelAllOrders,
            title: count == 1
                ? localizer.string(staying > 0 ? "review.cancelAlert.ownTitleOne" : "review.cancelAlert.allTitleOne")
                : localizer.format(staying > 0 ? "review.cancelAlert.ownTitle" : "review.cancelAlert.allTitle", KeelFormat.integer(count)),
            message: [isNew, list, unshownLine, whatHappens].compactMap(\.self).joined(separator: "\n\n"),
            buttons: [
                AlertButtonSpec(
                    id: "keep",
                    title: localizer.string(count == 1 ? "review.cancelAlert.keep" : "review.cancelAlert.keepAll"),
                    role: .cancel
                ),
                AlertButtonSpec(id: "cancelAll", title: localizer.string("review.cancelAlert.cancelAll"), role: .destructive)
            ]
        )
    }
}
