import AppKit
import Foundation
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelSimulate
import KeelStorage
@testable import KeelUI
import Testing

/// A84: the second list of small things, tried in the real window.
@Suite("Using: small things left over, the second list (A84)", .serialized)
@MainActor
struct UsingTheSecondListTests {
    private static func words(of element: Any) -> String {
        guard let element = element as? NSAccessibilityElement else { return "" }
        return [element.accessibilityLabel(), element.accessibilityValue() as? String].compactMap(\.self).joined(separator: ": ")
    }

    @Test("1 and 11: VoiceOver reads every account figure with its name, and Excess liquidity with the word of its bar; below zero that word is one of its own")
    func figuresOfTheAccount() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            let summary = try #require(user.window.contentView?.firstSubview(AccountSummaryView.self))
            @MainActor func read() throws -> [String] { try #require(summary.accessibilityChildren()).map(Self.words) }
            let before = try read()
            for tile in summary.viewModel.tiles {
                #expect(before.contains { $0.hasPrefix("\(tile.caption): \(tile.formattedValue)") }, "\(tile.caption): \(before)")
            }
            for item in summary.viewModel.detailFigures {
                #expect(before.contains("\(item.caption): \(item.formattedValue)"), "\(before)")
            }
            let excess = try #require(summary.viewModel.tiles.first { $0.id == .excessLiquidity })
            let word = try #require(excess.cushionBandWord)
            #expect(before.contains { $0.hasPrefix(excess.caption) && $0.contains(word) })

            let account = try #require(user.store.liveAccount)
            let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(account))
            var fields = try #require(written as? [String: Any])
            fields["excessLiquidity"] = -1_200
            user.marketMoves = false
            await user.broker.say([.accountUpdated(try JSONDecoder().decode(AccountFigures.self, from: JSONSerialization.data(withJSONObject: fields)))])
            await user.store.flushBrokerEvents()
            let own = user.store.localizer.string("account.band.belowZero")
            #expect(await user.waits { summary.viewModel.tiles.contains { $0.cushionBandWord == own } })
            #expect(try read().contains { $0.hasPrefix(excess.caption) && $0.contains(own) && !$0.contains(user.store.localizer.string("account.band.low")) })
            let meter = try #require(summary.subviews.first { $0 is KeelMeterView } as? KeelMeterView)
            #expect(meter.captionText == own && meter.captionTone == .critical)

            // The figure that opens Margin Outlook can be pressed without a mouse.
            let button = try #require(summary.accessibilityChildren()?.compactMap { $0 as? PageAccessibilityElement }.first { $0.accessibilityLabel() == excess.caption })
            #expect(button.accessibilityRole() == .button && button.accessibilityPerformPress())
            #expect(await user.waits { summary.viewModel.marginOutlook.isOpen })
        }
    }

    @Test("5: the three fields of a new PIN take six digits and no more")
    func sixDigits() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            try await user.click(.at(70, 163))  // Privacy and Security
            try await user.click("Change PIN…")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))
            let sheet = try #require(user.sight.views(of: ChangePinSheet.self).first as? ChangePinSheet)
            for field in [sheet.currentPinField, sheet.newPinField, sheet.repeatPinField] {
                #expect(user.keyboardOwner.responder === field)
                await user.type("13579024")
                #expect(user.keyboardOwner.text?.count == LockManager.pinLength)
                await user.press(.tab)
                #expect(field.stringValue == "135790")
            }
        }
    }

    @Test("7: a notice about another account of the same login says to choose it in the title, one of another login to sign in with it")
    func noticeOfAnotherAccount() async throws {
        let login = [CanonicalMarket.liveAccountId, AccountNumber("U0000042")]
        try await AppUser.opensKeel(likeGateway: true, login: login) { user in
            let store = user.store, shown = try #require(store.shownAccount)
            let other = try #require(login.first { $0 != shown })
            for (account, key) in [(other, "notifications.otherAccount.inLogin"), (AccountNumber("U0000099"), "notifications.otherAccount.text")] {
                #expect(store.turnsAwayNotice(of: account))
                #expect(store.overlays.confirmationAlert?.message == store.localizer.string(key))
                await user.settle()
                await user.press(.escape)
                #expect(await user.waits { store.overlays.confirmationAlert == nil })
            }
        }
    }

    @Test("9: while the price in the order window cannot be read, neither chart draws the draft; with a price both do again")
    func draftOnBothCharts() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 171.37))
            @MainActor func behind() async -> [String] {
                await user.store.tradeChartViewModel().horizontalLevels.map(\.displayText).filter { $0.contains("Buy limit") && $0.contains("171.37") }
            }
            #expect(await !behind().isEmpty)
            @MainActor func types(_ text: String) async throws {
                try await user.click(.named("Limit price", in: OrderFormView.self))
                await user.press("a", .command)
                await user.type(text)
                await user.press(.tab)
            }
            try await types("abc")
            #expect(await behind().isEmpty)
            try await types("171.37")
            #expect(await !behind().isEmpty)
            // The window closes while the price cannot be read: what is left of the draft is the last good price.
            try await types("abc")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            #expect(user.store.trading.unreadDraftFields.isEmpty)
        }
    }

    @Test("12: without a connection the bar of the replay says that prices stand still, not Live")
    func replayBar() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let live = user.store.localizer.string("replay.live"), frozen = user.store.localizer.string("common.frozen")
            let bar = try #require(user.window.contentView?.firstSubview(ReplayTimelineBarView.self))
            let tag = try #require(bar.firstSubview(ReplayLiveTagView.self))
            #expect(!tag.isHidden && tag.text == live && !tag.isStanding)
            await user.store.setSimulatedConnection(up: false)
            #expect(await user.waits { tag.text == frozen && tag.isStanding })
            #expect(bar.accessibilityLabel()?.contains(live) == false, "\(bar.accessibilityLabel() ?? "")")
            await user.store.setSimulatedConnection(up: true)
            #expect(await user.waits { tag.text == live && !tag.isStanding })
        }
    }

    @Test("17: hovered row buttons stand inside the row at its right end, and clicking one opens the order window (A225)", arguments: [1440.0, 1320.0, 1100.0])
    func buttonsBesideThePreview(width: Double) async throws {
        let settings = KeelSettings()
        try await AppUser.opensKeel(width: width, settings: settings) { user in
            let table = user.controller.portfolioPageViewController.tableView
            let posTV = table.positionsTableView
            let colsBefore = table.visiblePositionColumns
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            // Part 2: docked preview covers the page directly without dropping columns.
            #expect(table.visiblePositionColumns == colsBefore)
            // Close preview so the right-end hover buttons are uncovered and clickable.
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            await user.settle()
            let index = try #require(table.portfolioViewModel.positionsTab.rows.firstIndex { $0.isSelected })
            let rowRect = posTV.rect(ofRow: index)
            let hoverWin = posTV.convert(CGPoint(x: rowRect.minX + 40, y: rowRect.midY), to: nil)
            let height = try #require(user.window.contentView?.bounds.height)
            try await user.hover(over: .at(hoverWin.x, height - hoverWin.y))
            let shown = table.shownActionRects(ofRow: index)
            #expect(shown.buttons.count == 4)
            for button in shown.buttons {
                #expect(shown.row.contains(button), "\(button) \(shown.row)")
                #expect(abs(button.height - 24) <= 0.5)
            }
            let first = try #require(shown.buttons.first)
            // The button is where it is drawn: a click on it opens the order window.
            let place = posTV.convert(first, to: nil)
            try await user.click(.at(place.midX, height - place.midY))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
        }
    }

    @Test("18: every page scrolls in the one scroll view of Keel; bars that are always there have room of their own on each", arguments: ["1", "2", "3", "4"])
    func scrollBars(page: String) async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            await user.press(Key(stringLiteral: page), .command)
            await user.settle()
            let panes = user.sight.views(of: NSScrollView.self)
            #expect(!panes.isEmpty && panes.allSatisfy { $0 is KeelScrollView }, "\(panes.map { type(of: $0) })")
            await user.showsScrollBarsAlways()
            _ = try user.expectsNothingUnderScrollBars()
            // The results of the search.
            await user.press("k", .command)
            await user.type("a")
            #expect(await user.nowSees(.kind(SearchRowView.self)))
            await user.showsScrollBarsAlways()
            _ = try user.expectsNothingUnderScrollBars()
        }
    }

    @Test("19: --only takes every name up to the next option, and a name that no picture has is told")
    func severalNames() throws {
        let mode = try KeelCommandLineMode.parse(arguments: ["KeelApp", "--snapshot", "out", "--only", "a", "b", "c", "--language", "zh-Hans"])
        guard case .snapshot(_, let names, let language) = mode else { return #expect(Bool(false), "\(mode)") }
        #expect(names == ["a", "b", "c"] && language == .simplifiedChinese)
        let known = try #require(SnapshotHarness.allCases.first?.name)
        #expect(SnapshotHarness.unknownNames(in: [known, "no-such-picture"]) == ["no-such-picture"])
        #expect(SnapshotHarness.unknownNames(in: nil).isEmpty)
    }
}
