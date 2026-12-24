import KeelDomain

extension TradingPhrases {
    /// `"Est. $0.35 – $1.00"`, `"Est. $1.79"` when both ends are the same or only one is known, and a dash when neither is.
    func commission(_ low: Double?, _ high: Double?) -> String {
        let figures = [low, high].compactMap(\.self).map { KeelFormat.usd($0) }
        guard let first = figures.first, let last = figures.last else { return KeelFormat.emDash }
        return first == last
            ? localizer.format("review.preview.about", first)
            : localizer.format("review.preview.range", first, last)
    }
}
