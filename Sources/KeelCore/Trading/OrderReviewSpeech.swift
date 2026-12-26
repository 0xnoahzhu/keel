import Foundation
import KeelDomain

/// The review as VoiceOver reads it (`PLAN.md` G06): the lines that the sheet draws, in their order. The sheet takes the text of
/// each of its parts from here, so that nothing is drawn that is not said.
public struct OrderReviewSpeech: Sendable, Hashable {
    public let sentence: String
    public let details: [String]
    public let changes: [String]
    public let notes: [String]
    public let legs: [String]
    public let figures: [String]
    public let exercise: [String]
    public let hours: String
    /// `IB preview` and what stands under it.
    public let caption: String
    public let asking: String
    public let margins: [String]
    public let previewLines: [String]
    public let outside: String
    public let refusal: String
    public let suggestion: String
    public let warnings: [String]
    /// The lines of a closing order that change with every price, by what they are: told once, and not again at each tick (A87).
    private let moving: [String: String]

    public init(_ review: OrderReviewViewModel) {
        let preview = review.preview
        sentence = review.sentence
        details = review.details.map(Self.line)
        let heads = ["before", "after"].map { review.environment.localizer.string("review.preview.\($0)") }
        changes = review.kind == .modify ? review.changes.map {
            Self.joined([$0.label, "\(heads[0]) \($0.before)", "\(heads[1]) \($0.after)"])
        } : []
        notes = review.notes
        legs = review.legs.map { Self.joined(["\($0.sideText) \($0.quantityText) \($0.instrumentText)", $0.priceText]) }
        figures = review.comboFigures.map(Self.line)
        exercise = review.exerciseRows.map(Self.line)
        hours = review.hours?.status ?? ""
        caption = preview.caption
        asking = preview.askingText ?? ""
        margins = preview.marginRows.map { row in
            Self.joined([row.label] + zip(preview.marginHeads, [row.before, row.change, row.after]).map { "\($0) \($1)" })
        }
        previewLines = preview.lines.map(Self.line)
        outside = preview.outsideHoursText ?? ""
        refusal = [preview.refusalText, preview.cannotSendText].compactMap(\.self).joined(separator: " ")
        suggestion = preview.suggestionText ?? ""
        warnings = review.warnings.map(\.text)
        var moving: [String: String] = [:]
        if review.kind == .close {
            moving["sentence"] = review.sentence
            for (index, note) in review.notes.enumerated() { moving["note \(index)"] = note }
            for warning in review.warnings where OrderReviewViewModel.staysTickedWhilePricesMove(warning.id) { moving[warning.id] = warning.text }
        }
        if review.kind == .exercise {
            for warning in review.warnings where OrderReviewViewModel.exerciseLinesWithPrices.contains(warning.id) {
                let key = warning.id == "exerciseLoss" ? "\(warning.id):\(review.exerciseStockPriceRegime)" : warning.id
                moving[key] = warning.text
            }
        }
        self.moving = moving
    }

    /// Everything from top to bottom.
    public var lines: [String] {
        let order = [sentence] + details + changes + notes + legs + figures + exercise + [hours]
        let answer = [caption, asking] + margins + previewLines + [outside, refusal, suggestion]
        return (order + answer + warnings).filter { !$0.isEmpty }
    }

    /// What was not said yet: the figures of IBKR's preview when they arrive, a refusal, a warning that came in between.
    public func news(since earlier: OrderReviewSpeech) -> [String] {
        let said = Set(earlier.lines).union(moving.filter { earlier.moving[$0.key] != nil }.values)
        return lines.filter { !said.contains($0) }
    }

    private static func line(_ row: OrderReviewRow) -> String { joined([row.label, row.value]) }

    private static func joined(_ pieces: [String]) -> String {
        pieces.filter { !$0.isEmpty }.spokenList()
    }
}

extension OrderReviewViewModel {
    public var speech: OrderReviewSpeech { OrderReviewSpeech(self) }
}
