import Foundation
import KeelDomain
import KeelStorage

/// How a review ended.
public enum OrderReviewOutcome: Sendable, Hashable {
    /// Sent to IBKR, with the sentence for the status line.
    case sent(text: String)
    case cancelled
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
    let id = UUID()
    public private(set) var review: OrderReviewViewModel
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
    private var tasks: [Task<Void, Never>] = []

    public init(review: OrderReviewViewModel, clock: any KeelClock, actions: Actions) {
        self.review = review
        self.clock = clock
        self.actions = actions
    }

    /// Opens the sheet: asks IBKR and starts the arming delay.
    public func start() {
        stopTasks()
        guard outcome == nil else { return }
        round += 1
        let current = round
        let clock = clock
        tasks.append(Task { [weak self] in
            guard (try? await clock.sleep(for: ReviewArmingState.requiredArmingDuration)) != nil else { return }
            self?.update(in: current) { $0.advanceTime(by: ReviewArmingState.requiredArmingDelaySeconds) }
        })
        guard let request = review.previewRequest else {
            onChange?()
            return
        }
        let ask = actions.preview
        tasks.append(Task { [weak self] in
            do {
                let preview = try await ask(request)
                self?.update(in: current) { $0.receive(preview: preview) }
            } catch {
                self?.update(in: current) { $0.receive(previewFailure: error) }
            }
        })
        onChange?()
    }

    private func update(in answeredRound: Int, _ change: (inout OrderReviewViewModel) -> Void) {
        guard answeredRound == round, outcome == nil else { return }
        change(&review)
        onChange?()
    }

    private func stopTasks() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
    }

    /// Takes the trade gate, the position and the working orders as they are now.
    public func receive(
        _ environment: OrderTicketEnvironment, workingOrders: [Order], finishedOrders: [CompletedOrder]? = nil, positions: [Position]? = nil
    ) {
        var startsAnew = false
        update(in: round) {
            $0.receive(environment, workingOrders: workingOrders, finishedOrders: finishedOrders, positions: positions)
            startsAnew = $0.takeMustStartAnew()
        }
        if startsAnew { start() }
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
        more: String? = nil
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
            suppressionLabel: localizer.string("review.cancelAlert.suppress")
        )
    }

    /// `staying`: the orders of other programs that this does not reach. `orders`: the names of those that it does.
    public static func all(count: Int, staying: Int = 0, orders: [String] = [], added: [String] = [], localizer: Localizer) -> ConfirmationAlertOverlay {
        let whatHappens = staying == 0 ? localizer.string("review.cancelAlert.allMessage")
            : staying == 1 ? localizer.string("review.cancelAlert.ownMessageOne")
            : localizer.format("review.cancelAlert.ownMessage", KeelFormat.integer(staying))
        let isNew: String? = added.isEmpty ? nil
            : added.count == 1 ? localizer.format("cancelall.isNewOne", added[0])
            : localizer.format("cancelall.isNew", added.joined(separator: localizer.string("phrase.list.semicolon")))
        let list = orders.isEmpty ? nil : orders.joined(separator: "\n")
        return ConfirmationAlertOverlay(
            kind: .cancelAllOrders,
            title: count == 1
                ? localizer.string(staying > 0 ? "review.cancelAlert.ownTitleOne" : "review.cancelAlert.allTitleOne")
                : localizer.format(staying > 0 ? "review.cancelAlert.ownTitle" : "review.cancelAlert.allTitle", KeelFormat.integer(count)),
            message: [isNew, list, whatHappens].compactMap(\.self).joined(separator: "\n\n"),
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
