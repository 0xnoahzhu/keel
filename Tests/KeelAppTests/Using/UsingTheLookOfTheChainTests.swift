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

    /// A76: the button Columns has the columns already, and one command has one place.
    @Test("A right click or a Control-click on a column head opens nothing: the columns are behind the button Columns")
    func noMenuOfTheHeads() async throws {
        try await AppUser.opensKeel { user in
            let page = try await opensChain(user)
            let before = page.viewModel.chosenColumns
            for head in ["Delta", "Strike"] {
                try await user.rightClick(.named(head))
                #expect(user.store.overlays.contextMenu == nil && !user.sees(.kind(KeelMenuView.self)), "\(head)")
                try await user.click(.named(head), .control)
                #expect(user.store.overlays.contextMenu == nil && !user.sees(.kind(KeelMenuView.self)), "\(head)")
            }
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
            #expect(try await says(user, root, "Strike price", over: .named("Strike")))
            let greeks = page.viewModel.header.greeksHelp
            #expect(try await says(user, root, greeks, over: .named("Greeks: IB model")))
            #expect(try await says(user, root, "Replace the legs with a straddle", over: .named("Straddle")))
            #expect(Set(page.viewModel.builder.figures.map(\.help)).count == 9)
            for name in ["Chance of profit", "Buying power used", "Theta"] {
                let help = try #require(page.viewModel.builder.figures.first { $0.label.hasPrefix(name) }?.help)
                #expect(try await says(user, root, help, over: .named(name, in: StrategyBuilderView.self)), "\(name)")
            }
            let chip = try #require(page.viewModel.expiryStrip(width: 804).chips.first)
            let firstChip = Spot.view(page.expiryStripView).part(0.08, 0.5)
            #expect(try await says(user, root, "\(chip.kindText) \u{B7} \(chip.help)", over: firstChip))
            // On a wider window where Open int. fits beside Delta/IV/Last/Bid/Ask, its column head has its tooltip too.
            user.window.setContentSize(NSSize(width: 1_660, height: 900))
            await user.settle()
            #expect(try await says(user, root, "Open interest (yesterday, from IB)", over: .named("Open int.")))
        }
    }
}
