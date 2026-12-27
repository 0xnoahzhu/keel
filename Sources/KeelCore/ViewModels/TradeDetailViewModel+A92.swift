import Foundation
import KeelDomain

// What IBKR sends beside the prices, in words (`PLAN.md` `A92`).

extension Localizer {
    /// What the broker says of a book: the exchanges without depth are joined with the mark of the language, the rest is `explained`.
    func bookNote(_ note: String, explained: (String) -> String) -> String {
        guard let match = note.firstMatch(of: #/Without the depth of ([^.]+)\./#) else { return explained(note) }
        let missing = format("tradeDetail.fact.withoutDepth", list(match.1.components(separatedBy: ", ")))
        let rest = note[match.range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? missing : "\(missing) \(explained(rest))"
    }

    /// From when to when the prints are missing. A break over a night names the day too (`A116`).
    func tapeGap(from: Date, to: Date) -> String {
        let start = clock.wallTime(of: from), end = clock.wallTime(of: to)
        let day = start.date == end.date ? ""
            : "\(WorkspaceDayNames(language: language).date(start.date)), "
        return format(
            "tradeDetail.tapeGap",
            day + clock.time(minute: start.minuteOfDay, second: start.second),
            clock.time(minute: end.minuteOfDay, second: end.second)
        )
    }
}

extension KeelStore {
    /// Why there is no row in a book yet: it was asked for and has not come, or nothing can come (`A116`).
    public func bookWaitingText(of contract: Contract) -> String {
        let why = whyNoRows(of: contract)
        return why == KeelFormat.emDash ? localizer.string("detail.book.loading") : why
    }

    /// `9:41:07 AM`.
    nonisolated static func timeWithSeconds(_ wall: EasternWallTime) -> String {
        let label = wall.timeLabel, seconds = String(format: ":%02d", wall.second)
        guard let space = label.firstIndex(of: " ") else { return label + seconds }
        return label[..<space] + seconds + label[space...]
    }

    /// The line between two prints when those between them never came.
    func tapeGapRow(from: Date, to: Date) -> TradeTapePrintRowViewModel {
        TradeTapePrintRowViewModel(
            id: "gap:\(from.timeIntervalSince1970)", timeText: "", price: 0, priceWithGlyphText: "", sideGlyph: "", sideWord: "",
            tone: .neutral, colorRole: .neutral, size: 0, sizeText: "", venueName: "",
            tooltip: localizer.string("tradeDetail.tapeGap.help"), gapText: localizer.tapeGap(from: from, to: to)
        )
    }

    /// What the broker says of a book, with the exchanges joined as in the line above it (`A116`).
    public func bookNote(_ note: String) -> String { localizer.bookNote(note, explained: explained) }

    /// "At bid: NASDAQ, ARCA · At ask: NYSE · Last: IEX", as far as IBKR has named them, and nothing when it has not.
    public func venuesLine(of contract: Contract) -> String? {
        guard !replayEngine.isReplaying, let venues = quote(for: contract)?.extras.venues, !venues.isEmpty else { return nil }
        func names(_ venues: [String]) -> String {
            venues.isEmpty ? localizer.string("tradeDetail.venueNone")
                : localizer.list(venues.map(TradeDetailViewModel.venueDisplayName))
        }
        let last = venues.last.isEmpty ? "" : localizer.format("tradeDetail.venuesLastSuffix", names(venues.last))
        return localizer.format("tradeDetail.venuesAtBidAsk", names(venues.bid), names(venues.ask)) + last
    }

    /// "2.1M at 243.05 · imbalance 310K": the parts that have come.
    func auctionWords(_ auction: AuctionFigures, decimals: Int) -> String {
        let price = auction.price.map { KeelFormat.price($0, upTo: decimals) }
        var parts: [String] = switch (auction.matchedShares.map { KeelFormat.volume($0) }, price) {
        case (let shares?, let price?): [localizer.format("tradeDetail.auction.sharesAt", shares, price)]
        case (let shares?, nil): [localizer.format("tradeDetail.auction.shares", shares)]
        case (nil, let price?): [price]
        case (nil, nil): []
        }
        if let imbalance = auction.imbalance { parts.append(localizer.format("tradeDetail.auction.imbalance", KeelFormat.volume(imbalance))) }
        if let regulatory = auction.regulatoryImbalance {
            parts.append(localizer.format("tradeDetail.auction.regulatory", KeelFormat.volume(regulatory)))
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}
