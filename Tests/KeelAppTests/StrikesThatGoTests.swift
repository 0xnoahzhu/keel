import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelUI

/// Strikes that the expiry does not have go while the table is looked at (`PLAN.md` `A113`).
@Suite("A113: strikes go, and what is looked at stays")
@MainActor
struct StrikesThatGoTests {
    private static let spot = 221.26

    /// The rows of a chain with these strikes and the line of the price between them.
    private static func rows(_ strikes: [Double]) -> OptionChainRows {
        let place = strikes.firstIndex { $0 > spot } ?? strikes.count
        let line = OptionSpotRow(priceText: "221.26", buyTitle: "Buy", sellTitle: "Sell", legText: nil)
        return OptionChainRows(strikes: strikes, spotPlace: place, spot: line) { index in
            OptionStrikeRow(
                id: strikes[index], strikeText: "\(strikes[index])", tags: [], isAtTheMoney: false, isInsideExpectedMove: false, isFirstInside: false,
                isLastInside: false, help: nil, calls: [], puts: []
            )
        }
    }

    private static func table() -> OptionChainTableView {
        let table = OptionChainTableView(columnHeads: (calls: [], strike: "Strike", puts: []), rows: rows((150...300).map(Double.init)), theme: KeelTheme())
        table.frame = CGRect(x: 0, y: 0, width: 800, height: 520)
        table.layoutSubtreeIfNeeded()
        return table
    }

    private static func scroll(_ table: OptionChainTableView) throws -> NSScrollView {
        try #require(table.subviews.compactMap { $0 as? NSScrollView }.first)
    }

    /// Where a row stands in what is seen.
    private static func top(_ index: Int?, _ table: OptionChainTableView) throws -> CGFloat {
        let scroll = try scroll(table)
        let document = try #require(scroll.documentView as? OptionChainRowsDocumentView)
        return document.rowFrame(at: try #require(index)).minY - scroll.contentView.bounds.minY
    }

    @Test("The line of the price keeps its place when the strikes between the real ones go")
    func priceStays() throws {
        let table = Self.table()
        let scroll = try Self.scroll(table)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 62 * OptionChainTableView.rowHeight))
        let before = try Self.top(table.rows.spotIndex, table)
        #expect(before > 0 && before < scroll.contentView.bounds.height)
        table.rows = Self.rows(stride(from: 150.0, through: 300, by: 2.5).map(\.self))
        #expect(abs(try Self.top(table.rows.spotIndex, table) - before) < 1)
    }

    @Test("Away from the price the first row in sight that stays keeps its place")
    func firstRowStays() throws {
        let table = Self.table()
        let scroll = try Self.scroll(table)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 20 * OptionChainTableView.rowHeight))
        let before = try Self.top(table.rows.index(ofStrike: 170), table)
        table.rows = Self.rows(stride(from: 150.0, through: 300, by: 2).map(\.self))
        #expect(abs(try Self.top(table.rows.index(ofStrike: 170), table) - before) < 1)
    }

    @Test("The row under the pointer keeps its place, before the line of the price")
    func pointerStays() throws {
        let table = Self.table()
        let scroll = try Self.scroll(table)
        let document = try #require(scroll.documentView as? OptionChainRowsDocumentView)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 62 * OptionChainTableView.rowHeight))
        let row = try #require(table.rows.index(ofStrike: 216))
        document.pointer = CGPoint(x: 100, y: try Self.top(row, table) + 13)
        #expect(document.pointerRow == row)
        let before = try Self.top(row, table)
        table.rows = Self.rows(stride(from: 150.0, through: 300, by: 2).map(\.self))
        #expect(abs(try Self.top(table.rows.index(ofStrike: 216), table) - before) < 1)
        #expect(document.pointerRow == table.rows.index(ofStrike: 216))
        // The row under it goes itself: the next one that stays comes under the pointer.
        table.rows = Self.rows(stride(from: 150.0, through: 300, by: 5).map(\.self))
        #expect(document.pointerRow == table.rows.index(ofStrike: 220))
    }
}

/// `PRF-chain-6`: with the mark of a delayed price beside it a Chinese name lost its last word, call or put.
@Suite("A113: the name of a leg keeps its last word")
@MainActor
struct NameOfALegTests {
    private static func leg(_ name: String, _ short: String) -> StrategyLegRow {
        var row = StrategyLegRow(
            id: "leg", side: .buy, sideTitle: "Buy", flipDisabledReason: nil, quantityText: "1", increaseDisabledReason: nil, nameText: name, priceText: "5.26"
        )
        row.shortNameText = short
        return row
    }

    @Test("Where the whole name has no room the short one stands there, and it fits")
    func short() {
        let words = Localizer(language: .simplifiedChinese)
        // "Dec 31" in Chinese: 12, month, 31, day.
        let row = Self.leg(words.format("options.leg.call", "12\u{6708}31\u{65E5}", "185"), words.format("options.leg.call", "12/31", "185"))
        // So much is left in the panel beside `D` and the price.
        #expect(StrategyBuilderView.name(of: row, room: 100) == row.shortNameText)
        #expect(StrategyBuilderView.name(of: row, room: 160) == row.nameText)
        let width = KeelTypography.measureSingleLine(row.shortNameText, font: KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)).width
        #expect(width <= 100, "\(width)")
        let english = Self.leg("Dec 31 185 Call", "12/31 185 Call")
        #expect(StrategyBuilderView.name(of: english, room: 100) == "Dec 31 185 Call")
    }
}
