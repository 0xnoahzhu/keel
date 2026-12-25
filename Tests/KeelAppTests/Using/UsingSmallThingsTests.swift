import AppKit
import Foundation
@testable import KeelApp
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelUI
import Testing

/// A76: small things that the reports of the steps had left open, tried in the real window.
@Suite("Using: small things left over (A76)", .serialized)
@MainActor
struct UsingSmallThingsTests {
    @Test("One click beside the popover of the lists closes it together with the scanner presets; one on it closes the presets alone")
    func popoverOfTheLists() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            var newList = CGRect.zero
            @MainActor func opensPresets() async throws {
                try await user.click(user.inListPane(40, 18))
                #expect(await user.nowSees(.kind(WatchlistPickerPopover.self)))
                newList = try await user.frame(of: .named("New List", in: WatchlistPickerPopover.self))
                try await user.click(.named("New Scanner List", in: WatchlistPickerPopover.self))
                #expect(await user.waits { user.store.overlays.contextMenu != nil })
            }
            try await opensPresets()
            try await user.click(.at(900, 500))
            #expect(await user.nowMisses(.kind(WatchlistPickerPopover.self)))
            #expect(user.store.overlays.contextMenu == nil && user.store.overlays.popover == nil)

            try await opensPresets()
            try await user.click(.at(newList.midX, newList.midY))
            #expect(user.store.overlays.contextMenu == nil && user.sees(.kind(WatchlistPickerPopover.self)))

            // The name of the list, which opened the popover, is beside it too.
            try await user.click(user.inListPane(40, 18))
            #expect(await user.nowMisses(.kind(WatchlistPickerPopover.self)))
            try await opensPresets()
            try await user.click(user.inListPane(40, 18))
            #expect(await user.nowMisses(.kind(WatchlistPickerPopover.self)))
            #expect(user.store.overlays.contextMenu == nil && user.store.overlays.popover == nil)
        }
    }

    @Test("A window of charts tells when it is minimized or covered and when it is seen again")
    func windowOfCharts() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.chooses("File", "Open Chart in New Window")
            #expect(await user.waits { !user.controller.chartsPageViewController.popOutWindows.isEmpty })
            let (setId, controller) = try #require(user.controller.chartsPageViewController.popOutWindows.first)
            let surface = MarketSurface("charts.window.\(setId)"), window = try #require(controller.window)
            NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: window)
            #expect(!user.store.market.isScanInSight(surface))
            NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: window)
            #expect(user.store.market.isScanInSight(surface))
        }
    }

    @Test("While the price is empty or no number, neither the line under the field nor the chart speaks of the last good price")
    func noLastGoodPrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 171.37))
            #expect(await user.waits { user.drawnTexts().contains { $0.text.contains("Buy limit 171.37") } })
            @MainActor func types(_ text: String) async throws {
                try await user.click(.named("Limit price", in: OrderFormView.self))
                await user.press("a", .command)
                if text.isEmpty { await user.press(.delete) } else { await user.type(text) }
                await user.press(.tab)
            }
            for (typed, words) in [("", "Enter a limit price."), ("abc", "Type a price, or bid, ask")] {
                try await types(typed)
                #expect(await user.waits { user.drawnTexts().contains { $0.text.contains(words) } }, "\(typed): \(user.drawnTexts().map(\.text).filter { $0.lowercased().contains("price") || $0.contains("abc") })")
                #expect(!user.drawnTexts().contains { $0.text.contains("171.37") }, "\(typed): \(user.drawnTexts().map(\.text).filter { $0.contains("171.37") })")
                // Under the field, at the foot beside Review, and in the corner of the chart.
                #expect(user.drawnTexts().filter { $0.text.contains(words) }.count == 3, "\(typed): \(user.drawnTexts().map(\.text).filter { $0.contains(words) })")
            }
            try await types("171.37")
            #expect(await user.waits { user.drawnTexts().contains { $0.text.contains("Buy limit 171.37") } })
        }
    }

    @Test("The captions of the account figures stand at one height in each row", arguments: [1440.0, 960])
    func captionsOfTheAccount(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            let summary = try #require(user.window.contentView?.firstSubview(AccountSummaryView.self))
            #expect(summary.captionTops.count == summary.viewModel.tiles.count)
            #expect(Set(summary.captionTops).count == (width == 960 ? 2 : 1), "\(summary.captionTops)")
        }
    }

    @Test("Add Alert on a working order for an option opens the alert window for that option")
    func alertForAnOptionOrder() async throws {
        try await AppUser.opensKeel { user in
            let contract = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" && $0.contract.kind == .option }?.contract)
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: contract, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 5))
            try await user.click("Orders 5")
            #expect(await user.waits { user.sees(.row("TSLA Dec 18 340 P", in: PortfolioTableView.self)) }, "\(user.drawnTexts().map(\.text).filter { $0.contains("TSLA") || $0.contains("Put") || $0.contains("Orders") })")
            try await user.rightClick(.row("TSLA Dec 18 340 P", in: PortfolioTableView.self))
            try await user.click(.row("Add Alert…", in: KeelMenuView.self))
            #expect(await user.waits { user.store.overlays.sheet?.id == "alertwin" })
            let sheet = try #require(user.store.overlays.sheet)
            #expect(AlertWindowRequest(argument: sheet.argument ?? "") == .option(contractId: contract.id))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
        }
    }
}
