extension IBErrorCategory {
    /// Whether the message answers a question for quotes, bars, depth or a scan, and no order. The log names it as that (`A103`).
    var isAboutMarketData: Bool {
        switch self {
        case .maxMarketDataLinesReached, .historicalPacingViolation, .historicalNoData, .historicalServiceError, .marketDepthLimitOrCancelError,
             .emptyScannerResult, .scannerOrHmdsInfoNotice, .depthUnsubscribedExchangesNote, .marketDataNotSubscribed,
             .displayingDelayedMarketData, .marketDataSubscriptionNotice, .delayedMarketDataUnavailable, .competingLiveSession,
             .subscriptionCancelledNotice: true
        default: false
        }
    }
}
