import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// The round button at the top left of the preview, the order window, the review and Make Card (`PLAN.md` `A125`, 2).
@Suite("Using A125: the round button that closes a panel")
@MainActor
struct UsingTheCloseOfPanelsTests {
    private static let name = "Close this panel"

    /// The only one in `surface`: at its top left, with room to hit, without a word, a border or a help tag.
    private func button(_ user: AppUser, in surface: CGRect) throws -> KeelPanelCloseButton {
        let all = user.sight.views(of: KeelPanelCloseButton.self).compactMap { $0 as? KeelPanelCloseButton }
        let button = try #require(all.last { surface.contains(CGPoint(x: $0.convert($0.bounds, to: nil).midX, y: $0.convert($0.bounds, to: nil).midY)) })
        #expect(button.bounds.width >= 28 && button.bounds.height >= 28)
        #expect(button.title.isEmpty && !button.isBordered && button.toolTip == nil)
        #expect(button.accessibilityLabel() == Self.name && button.accessibilityRole() == .button)
        #expect(button.accessibilityChildren()?.isEmpty == true, "read once, not as a button in a button")
        #expect(button.accessibilityFrame().width >= 28 && button.accessibilityFrame().height >= 28)
        let place = button.convert(button.bounds, to: nil)
        #expect(place.midX - surface.minX < 40 && surface.maxY - place.midY < 40, "top left of its panel")
        return button
    }

    @Test("Preview: the button hides it, so does Esc, and VoiceOver presses it")
    func preview() async throws {
        try await AppUser.opensKeel { user in
            let panel = Spot.kind(PeekHeaderAndTabsView.self)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            for way in 0..<3 {
                await user.press(.space)
                #expect(await user.nowSees(panel))
                let header = try #require(user.sight.views(of: PeekHeaderAndTabsView.self).first)
                let button = try button(user, in: header.convert(header.bounds, to: nil))
                switch way {
                case 0: try await user.click(.view(button))
                case 1: await user.press(.escape)
                default: #expect(button.accessibilityPerformPress())
                }
                #expect(await user.waits { !user.store.overlays.isPeekOpen }, "way \(way)")
            }
        }
    }

    @Test("The preview of a position has room for all its commands beside More, in both languages", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func commandsOfAPosition(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel { user in
            try await user.store.setLanguage(language)
            await user.settle()
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            let bar = try #require(user.sight.views(of: PeekCommandBarView.self).first as? PeekCommandBarView)
            #expect(bar.commandBar.buttons.map(\.id) == ["cmd-add", "cmd-reduce", "cmd-close", "cmd-options"])
            #expect(bar.buttonHitRects.map(\.button.id) == bar.commandBar.buttons.map(\.id), "none is left out")
            for (one, next) in zip(bar.buttonHitRects, bar.buttonHitRects.dropFirst()) { #expect(next.rect.minX - one.rect.maxX >= 4) }
            #expect(bar.moreButtonRect.width == 30 && bar.moreButtonRect.minX - (bar.buttonHitRects.last?.rect.maxX ?? 0) >= 4)
        }
    }

    @Test("Order window: the button leaves it with the draft kept, also out of the review; no word Close stands at its foot")
    func orderWindow() async throws {
        try await AppUser.opensKeel { user in
            let orders = user.store.liveOpenOrders.map(\.id)
            try await user.opensOrder(.init(.buy, 40, "AAPL", limit: 200))
            #expect(await user.nowSees("Buy AAPL"))
            #expect(!user.sight.views(of: KeelButton.self).contains { ($0 as? KeelButton)?.title == "Close" })
            #expect(user.sees(.named("Clear")))
            try await user.click(.named(Self.name))
            #expect(await user.nowMisses("Buy AAPL"))
            #expect(user.store.activeOrderDraft == nil)

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy AAPL"))
            #expect(user.draft?.quantity == 40 && user.draft?.limitPrice == 200, "the draft was kept")

            try await user.click("Review\u{2026}")
            #expect(await user.waits { user.store.isOrderReviewOpen })
            await user.settle()
            try await user.click(.named(Self.name))
            #expect(await user.waits { !user.store.isOrderReviewOpen && user.store.activeOrderDraft == nil && user.store.overlays.sheet == nil })
            #expect(user.store.liveOpenOrders.map(\.id) == orders, "nothing was sent")

            await user.press("b")
            #expect(await user.nowSees("Buy AAPL"))
            #expect(user.draft?.quantity == 40 && user.draft?.limitPrice == 200, "and out of the review too")
            await user.press(.escape)
            #expect(await user.nowMisses("Buy AAPL"))
        }
    }

    @Test("Make Card: the button stands at the top left and closes the window")
    func makeCard() async throws {
        try await AppUser.opensKeel { user in
            for way in 0..<3 {
                try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
                try await user.click(.row("Make Card\u{2026}"))
                #expect(await user.waits { user.sight.views(of: MakeCardSheet.self).first != nil })
                let sheet = try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
                let button = try button(user, in: sheet.body.convert(sheet.body.bounds, to: nil))
                #expect(button === sheet.body.closeButton)
                switch way {
                case 0: try await user.click(.named(Self.name))
                case 1: await user.press(.escape)
                default: #expect(button.accessibilityPerformPress())
                }
                #expect(await user.nowMisses(.kind(MakeCardSheet.self)), "way \(way)")
            }
        }
    }

    @Test("The disc is quiet, stronger under the pointer and strongest while it is held; it is no stop of Tab")
    func looks() throws {
        let button = KeelPanelCloseButton(spokenTitle: Self.name)
        #expect(button.strength == 0.6 && !button.acceptsFirstResponder)
        var pressed = 0
        button.onClose = { pressed += 1 }
        button.performClick(nil)
        #expect(pressed == 1)
        button.mouseEntered(with: NSEvent())
        #expect(button.strength > 0.6 && button.strength < 1)
        // It goes with its panel while the pointer is on it, and comes back quiet.
        let panel = NSView(frame: button.bounds)
        panel.addSubview(button)
        panel.isHidden = true
        panel.isHidden = false
        #expect(button.strength == 0.6)
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            // About fifteen points of disc in the middle of the room to hit.
            let bitmap = try OffscreenRenderer.renderBitmap(view: button, size: CGSize(width: 28, height: 28), appearance: name)
            let inked = (0..<bitmap.pixelsWide).filter { x in
                (0..<bitmap.pixelsHigh).contains { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 }
            }
            let (first, last) = (try #require(inked.first), try #require(inked.last))
            #expect((28...33).contains(last - first + 1), "\(last - first + 1) pixels wide")
            #expect(abs(first - (55 - last)) <= 2, "in the middle")
        }
    }
}
