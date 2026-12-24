import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
import KeelTestSupport

/// An expiry of 165 strikes, used with mouse and keyboard.
@Suite("G02: the option chain has every strike", .timeLimit(.minutes(2)))
@MainActor
struct UsingTheLongChainTests {
    private func quoted(_ user: AppUser) -> Set<Double> {
        Set(user.store.market.needs(for: .optionChain).compactMap {
            if case .quote(let contract) = $0 { contract.option?.strike } else { nil }
        })
    }

    /// The option at the money keeps its line wherever the chain is scrolled to: the header speaks of it (`A93`).
    private func atTheMoney(_ page: OptionChainViewController) -> Double {
        page.viewModel.chain.map { $0.rows[$0.atmIndex].strike } ?? 0
    }

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views($0) } }

    private func opensChain(_ user: AppUser) async throws -> OptionChainViewController {
        await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
        let page = user.controller.tradePageViewController.optionChainViewController
        #expect(await user.waits { page.viewModel.phase == .chain })
        _ = await page.selectExpiry(LongExpiry.nvidia.expiryId)
        #expect(await user.waits { page.chainTableView.rows.count == 166 })
        return page
    }

    @Test("The chain opens at the price; a quick pull across it asks for nothing on the way, and for the rows where it rests")
    func scrolling() async throws {
        try await AppUser.opensKeel(longExpiry: .nvidia) { user in
            let page = try await opensChain(user)
            let table = page.chainTableView
            #expect(table.visibleStrikes.contains(184) && table.visibleStrikes.count < 50)
            #expect(await user.waits { quoted(user) == Set(table.visibleStrikes) })
            let atPrice = quoted(user)

            var widest = 0
            for _ in 0..<10 {
                try await user.scroll(over: .view(table), down: 160)
                widest = max(widest, quoted(user).subtracting(atPrice).count)
            }
            #expect(widest == 0, "Nothing is asked while it moves.")
            #expect((table.visibleStrikes.first ?? 0) > 200)
            await user.waits(.milliseconds(400))
            let far = Set(table.visibleStrikes)
            #expect(quoted(user) == far.union([atTheMoney(page)]))
            #expect(await user.waits {
                far.allSatisfy { page.viewModel.chain?.quote(strike: $0, right: .call)?.ask != nil }
            }, "The rows in sight have figures.")

            for _ in 0..<10 { try await user.scroll(over: .view(table), down: -160) }
            await user.waits(.milliseconds(400))
            #expect(quoted(user) == atPrice)
            await user.waits(.seconds(4))
            let budget = try #require(user.store.gatewayInfo?.budget)
            #expect(budget.marketDataLinesUsed < 100, "The lines of the far rows came back: \(budget.marketDataLinesUsed)")
        }
    }

    @Test("Open Chain on a contract held far from the price scrolls to it")
    func heldFarAway() async throws {
        try await AppUser.opensKeel(longExpiry: .nvidia) { user in
            let row = Spot.row("NVDA Jan 15 230 Call", in: PortfolioTableView.self)
            try await user.rightClick(row)
            try await user.click(.row("Open NVDA Option Chain"))
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { page.viewModel.expiryId == LongExpiry.nvidia.expiryId })
            #expect(page.viewModel.contractUnderCursor?.option?.strike == 230)
            #expect(await user.waits { page.chainTableView.visibleStrikes.contains(230) })
            #expect(!page.chainTableView.visibleStrikes.contains(184))
            #expect(await user.waits { quoted(user) == Set(page.chainTableView.visibleStrikes).union([atTheMoney(page)]) })
            // It does not jump back when prices come.
            await user.marketMovesOnce()
            #expect(page.chainTableView.visibleStrikes.contains(230))
        }
    }

    @Test("The chain opened at a contract with a working order far below the price stands on its row, which has the mark and a quote")
    func orderedFarAway() async throws {
        try await AppUser.opensKeel(longExpiry: .nvidia) { user in
            let order = try #require(user.store.effectiveOpenOrders.first {
                $0.contract.option?.strike == LongExpiry.nvidia.orderedStrike
            })
            // The menu of an order has no Open Option Chain: the store opens it as the menu of a position does.
            await user.store.openOptionChain(of: "NVDA", at: order.contract)
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { page.chainTableView.visibleStrikes.contains(LongExpiry.nvidia.orderedStrike) })
            #expect(page.viewModel.contractUnderCursor?.id == order.contract.id)
            #expect(!page.chainTableView.visibleStrikes.contains(184))
            let rows = page.chainTableView.rows
            let index = try #require(rows.index(ofStrike: LongExpiry.nvidia.orderedStrike))
            guard case .strike(let row) = rows[index] else {
                Issue.record("The row of the order is a strike")
                return
            }
            #expect(row.tags.map(\.text) == ["W"])
            #expect(page.viewModel.chain?.quote(strike: row.id, right: .put)?.ask != nil)
        }
    }

    @Test("An iron condor on it stands far from the price and can be reviewed once all its legs have a quote")
    func condor() async throws {
        try await AppUser.opensKeel(longExpiry: .nvidia) { user in
            let page = try await opensChain(user)
            _ = await page.applyStrategyTemplate(.ironCondor)
            let strikes = page.viewModel.builder.legs.compactMap(\.strike)
            #expect((strikes.min() ?? 184) < 170 && (strikes.max() ?? 184) > 199, "Outside the strikes that came with quotes.")
            #expect(await user.waits { page.viewModel.builder.reviewDisabledReason == nil })
            #expect(page.viewModel.builder.netPrice != nil)
        }
    }

    @Test("Each figure of the head says what it means, under the pointer and to VoiceOver")
    func headHelp() async throws {
        try await AppUser.opensKeel(longExpiry: .nvidia) { user in
            let page = try await opensChain(user)
            let header = page.viewModel.header
            let figures = [
                (try #require(header.impliedVolatilityText), header.impliedVolatilityHelp),
                (try #require(header.rankText), header.rankHelp),
                (try #require(header.expectedMoveText), try #require(header.expectedMoveHelp)),
                (try #require(header.volumeText), try #require(header.volumeHelp)),
                (header.greeksText, header.greeksHelp)
            ]
            for (text, help) in figures {
                let elements = views(page.view).flatMap { $0.accessibilityChildren() ?? [] }.compactMap { $0 as? NSAccessibilityElement }
                let element = try #require(elements.first { $0.accessibilityLabel() == text }, "\(text)")
                #expect(element.accessibilityHelp() == help)
                try await user.hover(over: .named(text))
                #expect(views(page.view).contains { $0.toolTip == help }, "\(text)")
            }
        }
    }
}
