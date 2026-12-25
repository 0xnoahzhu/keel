import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// A48: a person who holds 10.0371 NVDA and 0.5 MSFT, as reinvested dividends leave them, sees and closes them.
@Suite("Using the app: parts of a share")
@MainActor
struct UsingFractionsTests {
    private static let held: [String: Decimal] = [
        "NVDA": Decimal(string: "10.0371")!, "MSFT": Decimal(string: "0.5")!, "AAPL": Decimal(string: "12345.0371")!
    ]

    @Test("The table reads 10.0371 and 12,345.0371 whole, also in the smallest window", arguments: [1_440.0, 960])
    func table(width: CGFloat) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900, held: Self.held) { user in
            let table = try #require(user.sight.views(of: PortfolioCanvasNSTableView.self).first)
            let drawn = user.drawnTexts(in: table)
            for text in ["10.0371", "12,345.0371", "0.5"] {
                let place = try #require(drawn.first { $0.text == text }, "\(text) is not drawn")
                #expect(place.neededSize.width <= place.availableSize.width + 0.5, "\(text) is cut")
            }
        }
    }

    @Test("Close… sells the ten whole shares, the review says what stays, and 0.0371 is left in the table")
    func closes() async throws {
        try await AppUser.opensKeel(held: Self.held) { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.drawnTexts().contains { $0.text.hasPrefix("Sell 10 NVDA, limit ") })
            #expect(user.sees(.named("0.0371 shares stay. IBKR sells them only in its own apps.", in: OrderReviewView.self)))
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(await user.waits { user.store.livePositions.first { $0.id == "NVDA" }?.quantity == Decimal(string: "0.0371") })
        }
    }

    @Test("Nothing of half a share can be closed: the menu command says why")
    func lessThanOneShare() async throws {
        try await AppUser.opensKeel(held: Self.held) { user in
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.waits { user.notes("You hold 0.5 MSFT").contains { $0.text.contains("less than one share only in its own apps") } }, "\(user.store.toldNotices.map(\.spoken))")
            #expect(user.sees(.kind(OrderReviewView.self)) == false)
        }
    }

    @Test("A label at a line of the preview's chart is read whole: where the size of the order has no room, it goes")
    func lineLabel() {
        let width: CGFloat = 100
        let long = PeekFittingText.lineLabel("Sell stop limit \u{00D7} 1,000", smallest: 11, width: width)
        #expect(long == "Sell stop limit")
        #expect(KeelTypography.measureSingleLine(long, font: PeekFittingText.font(for: long, size: 12, smallest: 11, width: width)).width <= width)
        #expect(PeekFittingText.lineLabel("Sell stop \u{00D7} 600", smallest: 11, width: width) == "Sell stop \u{00D7} 600")
        #expect(PeekFittingText.lineLabel("Average cost", smallest: 11, width: width) == "Average cost")
    }
}
