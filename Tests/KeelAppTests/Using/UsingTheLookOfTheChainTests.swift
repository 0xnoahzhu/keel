import AppKit
import KeelTestSupport
import KeelUI
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain

/// What the option chain and the strategies say and do like the prototype, used with mouse and keyboard.
@Suite("A67: the chain and the strategies are those of the prototype", .timeLimit(.minutes(2)))
@MainActor
struct UsingTheLookOfTheChainTests {
    private func opensChain(_ user: AppUser) async throws -> OptionChainViewController {
        try await user.chooses("Trade", "Option Chain")
        let page = user.controller.tradePageViewController.optionChainViewController
        #expect(await user.waits { page.viewModel.phase == .chain })
        return page
    }

    @Test("A right click on a column head opens the columns with their check marks at the pointer")
    func menuOfTheHeads() async throws {
        try await AppUser.opensKeel { user in
            let page = try await opensChain(user)
            let before = page.viewModel.chosenColumns
            #expect(!before.contains(.gamma))
            try await user.rightClick(.named("Delta"))
            try await user.expectsMenuAtPointer("the menu of the column heads")
            try await user.click(.row("Gamma"))
            #expect(page.viewModel.chosenColumns.contains(.gamma))
            #expect(user.store.overlays.contextMenu == nil)

            // Bid is always there: its row is dimmed and changes nothing.
            try await user.rightClick(.named("Strike"))
            try await user.click(.row("Bid"))
            #expect(page.viewModel.chosenColumns.contains(.bid))
            await user.press(.escape)
            try await user.rightClick(.named("Strike"))
            try await user.click(.row("Gamma"))
            #expect(page.viewModel.chosenColumns == before)
        }
    }

    @Test("The net price takes a word at once, Up and Down by a cent, with Shift by ten, and Return opens the review")
    func netPriceKeys() async throws {
        try await AppUser.opensKeel { user in
            let page = try await opensChain(user)
            try await user.click(.named("Bull call spread"))
            #expect(await user.waits { page.viewModel.builder.reviewDisabledReason == nil })
            let field = Spot.named("Net limit price")
            func shown(_ value: Double) -> String { KeelFormat.decimal(value) }

            try await user.click(field)
            await user.press("a", .command)
            await user.type("mi")
            #expect(try await user.text(of: field) == "mi")
            await user.type("d")
            // The market moves, so the price of that moment is what stands in the field.
            let text = try await user.text(of: field)
            let price = try #require(Double(text), "\(text)")
            #expect(price > 0 && page.viewModel.builder.netPrice == price)
            await user.press(.up)
            #expect(try await user.text(of: field) == shown(price + 0.01))
            await user.press(.up, .shift)
            #expect(try await user.text(of: field) == shown(price + 0.11))
            await user.press(.down)
            #expect(try await user.text(of: field) == shown(price + 0.10))
            #expect(abs((page.viewModel.builder.netPrice ?? 0) - price - 0.10) < 0.001)
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
        }
    }

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views($0) } }

    /// Whether `text` comes up under the pointer over `spot`.
    private func says(_ user: AppUser, _ root: NSView, _ text: String, over spot: Spot) async throws -> Bool {
        try await user.hover(over: spot)
        return views(root).contains { $0.toolTip == text }
    }

    @Test("Heads, figures, expiries and the choices of the net price say what they are")
    func helpTexts() async throws {
        try await AppUser.opensKeel { user in
            let page = try await opensChain(user)
            try await user.click(.named("Iron condor"))
            #expect(await user.waits { page.viewModel.builder.legRows.count == 4 })

            let root = page.view
            #expect(try await says(user, root, "Open interest (yesterday, from IB)", over: .named("Open int.")))
            #expect(try await says(user, root, "Strike price", over: .named("Strike")))
            let greeks = page.viewModel.header.greeksHelp
            #expect(try await says(user, root, greeks, over: .named("Greeks: IB model")))
            #expect(try await says(user, root, "Replace the legs with a straddle", over: .named("Straddle")))
            #expect(Set(page.viewModel.builder.figures.map(\.help)).count == 9)
            for name in ["Chance of profit", "Buying power used", "Theta"] {
                let help = try #require(page.viewModel.builder.figures.first { $0.label.hasPrefix(name) }?.help)
                #expect(try await says(user, root, help, over: .named(name, in: StrategyBuilderView.self)), "\(name)")
            }
            let chip = try #require(page.viewModel.expiryStrip(width: 836).chips.first)
            let firstChip = Spot.view(page.expiryStripView).part(0.08, 0.5)
            #expect(try await says(user, root, "\(chip.kindText) \u{B7} \(chip.help)", over: firstChip))
        }
    }
}
