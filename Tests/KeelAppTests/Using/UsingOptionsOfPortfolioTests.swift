import AppKit
import KeelStorage
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelUI

/// Options in the tables of Portfolio and in the preview (`PLAN.md` A93, `REH-P4`, `REH-P10`, `REH-P11`, `REH-P20`).
@Suite("Using the app: options in Portfolio and in the preview")
@MainActor
struct UsingOptionsOfPortfolioTests {
    private static let title = "TSLA Dec 18 340 Put"

    /// A working order that closes the held put, above its price.
    private func placeClosingOrder(_ user: AppUser) async throws -> Contract {
        let held = try #require(user.store.effectivePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" })
        _ = try await user.store.placeOrder(BrokerOrderRequest(
            contract: held.contract, side: held.quantity < 0 ? .buy : .sell, orderType: "LMT", quantity: 1, limitPrice: 0.05, tif: .gtc
        ))
        return held.contract
    }

    @Test("P4: the row of an option shows bid, ask, range and volume of its own quote")
    func ownFigures() async throws {
        try await AppUser.opensKeel(width: 1_900) { user in
            for id in [PortfolioColumnId.bid, .ask, .dayRange, .volume, .realizedToday] {
                await user.store.setPortfolioColumnVisible(id, isVisible: true)
            }
            let held = try #require(user.store.effectivePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" })
            @MainActor func cell(_ column: PortfolioColumnId) -> String? {
                let tab = user.controller.portfolioPageViewController.viewModel.positionsTab
                let key = tab.headers.first { $0.columnId == column }?.id
                return tab.rows.first { $0.positionId == held.id }?.cells.first { "pf-th-\($0.columnKey)" == key }?.text
            }
            let quote = try #require(user.store.quote(for: held.contract))
            let bid = try #require(quote.bid), ask = try #require(quote.ask)
            #expect(await user.waits { cell(.bid) != KeelFormat.emDash && cell(.bid) != nil })
            #expect(bid < ask)
            #expect(cell(.ask) != KeelFormat.emDash && cell(.volume) != KeelFormat.emDash)
        }
    }

    @Test("P10: a working order of an option says how far it is from the price of the option")
    func distance() async throws {
        try await AppUser.opensKeel { user in
            let contract = try await placeClosingOrder(user)
            try await user.click("Orders 5")
            let table = user.controller.portfolioPageViewController.tableView.ordersTableView
            let row = try #require(user.controller.portfolioPageViewController.viewModel.ordersTab.workingRows.firstIndex { $0.instrumentDisplayLabel == contract.displayLabel })
            let column = try #require(table.tableColumns.first { $0.title == "Distance" })
            let text = table.dataSource?.tableView?(table, objectValueFor: column, row: row) as? String
            #expect(text?.contains("% below last") == true, "\(text ?? "nothing")")
        }
    }

    @Test("P11, P20: the preview of an option has its quote at once and names its working order, in the overview and in the details")
    func preview() async throws {
        try await AppUser.opensKeel { user in
            _ = try await placeClosingOrder(user)
            try await user.click(.row(Self.title, in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.peekPanelViewModel().kind == .optionPosition })
            @MainActor func panel() -> PeekPanelViewModel { user.store.peekPanelViewModel() }
            #expect(await user.waits { panel().overviewFacts.contains { $0.id == "f-ord" } })
            let lower = user.controller.peekContainerController.overviewLowerView
            #expect(await user.waits { lower.facts.contains { $0.id == "f-ord" } })
            #expect(lower.facts.count == 4 && lower.measuredContentHeight <= 104.5, "nothing hangs below the edge")
            try await user.click("Details")
            #expect(await user.waits { panel().detailGroups.contains { $0.id.hasPrefix("g-ord-") } })
            let contract = try #require(panel().detailGroups.first { $0.id == "g-contract" })
            for row in contract.rows where ["dc-ba", "dc-last", "dc-vol"].contains(row.id) {
                guard case .text(let value, _, _, _, _) = row.kind else { Issue.record("no text in \(row.id)"); continue }
                #expect(!value.contains(KeelFormat.emDash), "\(row.id): \(value)")
            }
        }
    }

    @Test("The mark of an adjusted contract is the last to go when the column of the strikes is narrow", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func adjustedKeepsItsMark(language: SupportedLanguage) {
        let words = Localizer(language: language)
        let tags = [
            OptionStrikeTag(id: .heldCall, text: "+2C", help: ""), OptionStrikeTag(id: .working, text: "W", help: ""),
            OptionStrikeTag(id: .adjusted, text: words.string("options.tag.adjusted"), help: "")
        ]
        #expect(OptionsLook.tagsThatFit(tags, room: 200).tags.map(\.tag.id) == [.heldCall, .working, .adjusted])
        for room in stride(from: 90.0, through: 30, by: -5) {
            let kept = OptionsLook.tagsThatFit(tags, room: room)
            #expect(kept.tags.last?.tag.id == .adjusted, "\(room)")
            #expect(kept.tags.reduce(0) { $0 + $1.width + kept.gap } <= room)
        }
    }
}
