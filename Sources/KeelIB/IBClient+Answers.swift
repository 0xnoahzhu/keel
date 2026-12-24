import Foundation
import KeelDomain
import KeelWire

/// What one event means to somebody who waits for the answer to a request.
public enum IBAnswerStep: Sendable, Equatable {
    /// Not part of the answer.
    case pass
    /// Part of the answer; more follows.
    case take
    /// The last part of the answer.
    case takeLast
    /// Nothing of the answer itself, but it ends here.
    case end
}

/// A subscription an event of the wire belongs to.
public enum IBLineOwner: Sendable, Equatable, Hashable {
    case quote(IBSubscriptionTarget)
    case depth(IBSubscriptionTarget)
    case tape(IBSubscriptionTarget)
    case bars(IBLiveBarStreamKey)
    /// The profit and loss line of one position.
    case position(conId: Int32)
}

struct IBAnswerWaiter {
    let reqId: Int32?
    /// Requests without a number are refused with the number -1. In Read-Only mode that is how the finished orders are refused.
    let failsWhenReadOnly: Bool
    let step: @Sendable (IBEvent) -> IBAnswerStep
    /// Its number in the log.
    var question: IBQuestion.ID?
    var events: [IBEvent] = []
    let continuation: CheckedContinuation<[IBEvent], any Error>
    /// Waits for the turn of the request. Whoever leaves takes it back.
    var sending: Task<Void, Never>?
    var timeout: Task<Void, Never>?
}

extension IBClient {
    /// Sends a request and returns the events that are its answer, in the order they came. Throws when the Gateway refuses it, when
    /// the connection ends or IB's servers are lost before the answer is whole, and after `timeoutSeconds` without an end.
    public func answer(
        to request: IBRequest, reqId: Int32? = nil, failsWhenReadOnly: Bool = false, timeoutSeconds: TimeInterval = 60,
        askedBy place: String = #function, step: @escaping @Sendable (IBEvent) -> IBAnswerStep
    ) async throws -> [IBEvent] {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                answerWaiters[id] = IBAnswerWaiter(
                    reqId: reqId, failsWhenReadOnly: failsWhenReadOnly, step: step, continuation: continuation
                )
                let question = self.ask(request, by: place)
                answerWaiters[id]?.question = question
                answerWaiters[id]?.sending = Task {
                    do {
                        try await self.send(request, question: question)
                        self.startAnswerTimeout(id, seconds: timeoutSeconds)
                    } catch {
                        self.failAnswer(id, with: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.failAnswer(id, with: CancellationError()) }
        }
    }

    private func startAnswerTimeout(_ id: UUID, seconds: TimeInterval) {
        guard answerWaiters[id] != nil, seconds.isFinite else { return }
        let clock = self.clock
        answerWaiters[id]?.timeout = Task { [weak self] in
            guard (try? await clock.sleep(seconds: seconds)) != nil else { return }
            await self?.failAnswer(id, with: IBClientError.answerTimedOut)
            await self?.askWhetherItIsThere("a question got no answer in time")
        }
    }

    func failAnswer(_ id: UUID, with error: any Error) {
        guard let waiter = answerWaiters.removeValue(forKey: id) else { return }
        waiter.timeout?.cancel()
        waiter.sending?.cancel()
        let isLate: Bool = if case IBClientError.answerTimedOut = error { true } else { false }
        logbook.giveUp(
            waiter.question, why: isLate ? "no answer in time" : error is CancellationError ? "nobody waits for it any more" : String(describing: error),
            now: clock.now
        )
        waiter.continuation.resume(throwing: error)
    }

    func failAllAnswers(with error: any Error) {
        for id in Array(answerWaiters.keys) { failAnswer(id, with: error) }
    }

    func failAnswers(classified: IBClassifiedError) {
        guard !classified.isNonFailingNotice else { return }
        let isReadOnly = classified.category == .readOnlyAPI
        for (id, waiter) in answerWaiters {
            let isMeant = waiter.reqId.map { $0 == classified.id }
                ?? (isReadOnly && waiter.failsWhenReadOnly && classified.id == IBWireSentinels.noValidId)
            if isMeant { failAnswer(id, with: IBClientError.classifiedGatewayError(classified)) }
        }
    }

    func feedAnswers(_ event: IBEvent) {
        for (id, waiter) in answerWaiters {
            switch waiter.step(event) {
            case .pass:
                continue
            case .take:
                answerWaiters[id]?.events.append(event)
            case .takeLast, .end:
                guard var done = answerWaiters.removeValue(forKey: id) else { continue }
                if waiter.step(event) == .takeLast { done.events.append(event) }
                done.timeout?.cancel()
                done.continuation.resume(returning: done.events)
            }
        }
    }

    // MARK: - Lines

    /// The subscription an event belongs to, by its request number. `nil` for everything else.
    func lineOwner(of event: IBEvent) -> IBLineOwner? {
        func quote(_ reqId: Int32) -> IBLineOwner? { marketDataBudget.quoteEntry(forReqId: reqId).map { .quote($0.target) } }
        func bars(_ reqId: Int32) -> IBLineOwner? { marketDataBudget.liveBarEntry(forReqId: reqId).map { .bars($0.streamKey) } }
        func tape(_ reqId: Int32) -> IBLineOwner? { marketDataBudget.tickByTickEntry(forReqId: reqId).map { .tape($0.target) } }
        func depth(_ reqId: Int32) -> IBLineOwner? { marketDataBudget.depthEntry(forReqId: reqId).map { .depth($0.target) } }
        switch event {
        case .tickPrice(let tick): return quote(tick.reqId)
        case .tickSize(let tick): return quote(tick.reqId)
        case .tickGeneric(let tick): return quote(tick.reqId)
        case .tickString(let tick): return quote(tick.reqId)
        case .tickOptionComputation(let tick): return quote(tick.reqId)
        case .tickNews(let news): return quote(news.reqId)
        case .tickReqParams(let first): return quote(first.reqId)
        case .marketDataType(let type): return quote(type.reqId)
        case .marketDepth(let row): return depth(row.reqId)
        case .tickByTick(let tick): return tape(tick.reqId)
        case .historicalTicksLast(let ticks): return tape(ticks.reqId)
        case .pnlSingle(let pnl):
            return standingPnLSingleSubscriptions.values.first { $0.reqId == pnl.reqId }.map { .position(conId: $0.conId) }
        case .historicalData(let data): return bars(data.reqId)
        case .historicalDataUpdate(let update): return bars(update.reqId)
        case .historicalDataEnd(let end): return bars(end.reqId)
        case .errorMessage(let error):
            guard error.id != IBWireSentinels.noValidId else { return nil }
            return quote(error.id) ?? depth(error.id) ?? tape(error.id) ?? bars(error.id)
        default: return nil
        }
    }

    /// Asks for a quote line again under a new number, after the Gateway refused it. Its readers stay. `endingOld`: the Gateway may
    /// never have heard of the old number, or may be about to answer it; then it is ended first.
    public func renewMarketData(target: IBSubscriptionTarget, endingOld: Bool = false) async throws {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        let old = endingOld ? marketDataBudget.quoteEntry(for: target)?.reqId : nil
        guard let request = marketDataBudget.renewQuote(target: target, allocateReqId: { self.allocateRequestId() }) else { return }
        try await sendRenewed((old.map { [.cancelMktData(IBCancelMarketDataRequest(reqId: $0))] } ?? []) + [request])
    }

    /// Ends an open book and asks for it anew: its rows come from the first one on.
    public func renewMarketDepth(target: IBSubscriptionTarget) async throws {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        guard let old = marketDataBudget.activeDepthLines.first(where: { $0.target.key == target.key }),
              let request = marketDataBudget.renewDepth(target: target, allocateReqId: { self.allocateRequestId() }) else { return }
        try await sendRenewed([.cancelMktDepth(IBCancelMarketDepthRequest(reqId: old.reqId, isSmartDepth: old.isSmartDepth)), request])
    }

    /// Ends the tape of a contract and asks for it anew (`A110`).
    func renewTickByTick(target: IBSubscriptionTarget) async throws {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        guard let old = marketDataBudget.activeTickByTickLines.first(where: { $0.target.key == target.key }),
              let request = marketDataBudget.renewTickByTick(target: target, allocateReqId: { self.allocateRequestId() }) else { return }
        try await sendRenewed([.cancelTickByTickData(IBCancelTickByTickRequest(reqId: old.reqId)), request])
    }

    /// Asks for a running candle series again under a new number, after an error has ended it. `false` when it has no line of its own.
    /// Of a question that was never answered the Gateway may still know: its end leaves first, and only as long as it is open.
    func renewLiveBars(streamKey: IBLiveBarStreamKey) async throws -> Bool {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        let old = marketDataBudget.lineNumbers[.bars(streamKey)] ?? nil
        guard let request = marketDataBudget.renewLiveBars(streamKey: streamKey, allocateReqId: { self.allocateRequestId() }) else { return false }
        let end = old.flatMap { limits.isOpenHistory($0) ? $0 : nil }.map { IBRequest.cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: $0)) }
        try await sendRenewed((end.map { [$0] } ?? []) + [request])
        return true
    }

    /// Emits `.mark(id)`: whoever reads the events has then seen everything up to now.
    public func mark(_ id: UUID) { emit(.mark(id)) }
}
