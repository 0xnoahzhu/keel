import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A129 through the real window: Alerts (DND pinned, timeline date), index alert title, Portfolio (Halted, What If beside Peek, Filled at 960), and Proof-1 checks.
@Suite("Using the app: A129", .serialized)
@MainActor
struct UsingStepA129Tests {
    private static let haltedEn = Localizer.english.string("trade.halted")
    private static let haltedZh = Localizer(choice: .simplifiedChinese).string("trade.halted")

    private func waitHalted(
        _ user: AppUser, _ symbol: String, until isSo: @MainActor () -> Bool
    ) async throws -> Bool {
        let contract = try #require(user.store.equityOrIndexContract(forSymbol: symbol))
        let last = try #require(user.store.quote(for: contract)?.last)
        return await user.waits {
            if isSo() { return true }
            user.broker.publishForTests([.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 2,
                isHalted: true, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            return false
        }
    }

    // MARK: 1b — Do Not Disturb always in sight

    @Test("1b: Do Not Disturb stays in sight in a long list of alerts, before and after turning it on")
    func doNotDisturbAlwaysInSight() async throws {
        try await AppUser.opensKeel { user in
            for i in 0..<30 {
                try await user.store.addOrReplaceAlertRule(try AlertRule(
                    id: "dnd-long-\(i)",
                    subject: .symbol(try Contract.stock("NVDA")),
                    condition: .priceAbove(300 + Double(i)),
                    createdAt: user.store.clock.now
                ))
            }
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            user.store.togglePopover("notifications.bell", anchor: OverlayAnchorRect(x: 1_200, y: 40, width: 40, height: 28))
            await user.settle()

            let popover = user.controller.bellPopoverController.bodyView
            let tab = popover.alertsTab
            let button = tab.quietButton

            #expect(popover.alertsScroll.documentView.map { $0.bounds.height > popover.alertsScroll.bounds.height } == true)
            #expect(!button.isDescendant(of: popover.alertsScroll), "Do Not Disturb stands outside the scrolled list")
            #expect(!button.isHiddenOrHasHiddenAncestor)
            #expect(button.visibleRect.height >= button.bounds.height - 0.5, "\(button.visibleRect) vs \(button.bounds)")
            let rectInPopover = popover.convert(button.bounds, from: button)
            #expect(popover.bounds.contains(rectInPopover.insetBy(dx: 0.5, dy: 0.5)), "\(rectInPopover) in \(popover.bounds)")

            // Scroll the alert list all the way to the bottom and verify DND stays in sight.
            if let last = tab.alertRows.last {
                last.scrollToVisible(last.bounds)
                await user.settle()
            }
            #expect(button.visibleRect.height >= button.bounds.height - 0.5)

            // Turn Do Not Disturb on: content grows with status banner, DND stays completely in sight.
            button.onPress?(.zero)
            await user.settle()
            let menus = user.controller.alertsCoordinator.menus
            let oneHour = try #require(menus.openTitles.first { !menus.checkedTitles.contains($0) })
            #expect(menus.choose(oneHour))
            #expect(await user.waits { user.controller.alertsCoordinator.notifications.bell.isQuiet })
            await user.settle()
            #expect(button.visibleRect.height >= button.bounds.height - 0.5, "Still completely in sight after enabling DND")
        }
    }

    // MARK: 1c — Alert timeline shows date in Notifications page

    @Test("1c: Notifications timeline draws the date beside Alert set when set on another day")
    func alertTimelineShowsDateOnAnotherDay() async throws {
        try await AppUser.opensKeel { user in
            let prevDay = user.store.clock.now.addingTimeInterval(-86_400)
            let rule = try AlertRule(
                id: "other-day-rule",
                subject: .symbol(try Contract.stock("NVDA")),
                condition: .priceAbove(190),
                repeatRule: .onlyOnce,
                hours: .allSessions,
                createdAt: prevDay,
                lastEvaluatedValue: 184
            )
            try await user.store.addOrReplaceAlertRule(rule)
            await user.settle()

            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            user.broker.publishForTests([.quoteUpdated(contractId: nvda.id, quote: Quote(
                symbol: "NVDA", last: 191, previousClose: 178, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            #expect(await user.waits { user.store.notificationEntries.contains { $0.item.id.hasPrefix("alert-other-day-rule-") } })

            try await user.chooses("View", "Notifications")
            let entry = try #require(user.store.notificationEntries.first { $0.item.id.hasPrefix("alert-other-day-rule-") })
            let model = user.controller.alertsCoordinator.notifications
            model.chooseCategory(.all)
            await model.select(entry.id)
            await user.settle()

            let expectedDate = EasternWallTime(date: prevDay).calendarDate.shortLabel
            let reader = user.controller.notificationsPageViewController.pageView.reader
            let drawn = user.drawnTexts(in: reader)
            let dateDrawn = try #require(drawn.first { $0.text == expectedDate }, "\(drawn.map(\.text))")
            #expect(!dateDrawn.isCutOff, "\(dateDrawn)")
        }
    }

    // MARK: 2 — Index alert dialog title in window

    @Test("2: pressing B while previewing an index shows an index title, not Orders cannot be sent right now")
    func indexAlertTitleInWindow() async throws {
        try await AppUser.opensKeel { user in
            user.store.setSelection(.index("SPX"))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.press("b")
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            let alert = try #require(user.store.overlays.confirmationAlert)
            #expect(alert.title == "SPX is an index", "\(alert.title)")
            #expect(alert.title != user.store.localizer.string("review.blocked.title"))
            let drawn = user.drawnTexts().map(\.text)
            #expect(drawn.contains("SPX is an index") && !drawn.contains("Orders cannot be sent right now"))
        }
    }

    // MARK: 3a — Halted on Portfolio rows and tiles

    @Test("3a: Portfolio rows and gallery tiles of a halted stock say Halted in English and Chinese")
    func haltedInPortfolioRowsAndTiles() async throws {
        for (language, expectedWord) in [(AppLanguageChoice.english, Self.haltedEn), (.simplifiedChinese, Self.haltedZh)] {
            var settings = KeelSettings()
            settings.language = language
            try await AppUser.opensKeel(settings: settings) { user in
                let portfolio = user.controller.portfolioPageViewController
                let table = portfolio.tableView
                let gallery = portfolio.galleryView

                // 1. Positions table rows (NVDA has both stock and option positions).
                let posHalted = try await waitHalted(user, "NVDA") {
                    user.drawnTexts(in: table).contains { $0.text == expectedWord && !$0.isCutOff }
                }
                #expect(posHalted, "Positions table row should draw \(expectedWord)")

                // 2. Orders table rows (NVDA has a working stop order).
                user.store.selectPortfolioTab(.orders)
                await user.settle()
                let ordHalted = try await waitHalted(user, "NVDA") {
                    user.drawnTexts(in: table).contains { $0.text == expectedWord && !$0.isCutOff }
                }
                #expect(ordHalted, "Orders table row should draw \(expectedWord)")

                // 3. Portfolio Gallery: Orders tile and Positions tile.
                user.store.setDisplayMode(.gallery, for: .portfolio)
                await user.settle()
                let ordGalHalted = try await waitHalted(user, "NVDA") {
                    user.drawnTexts(in: gallery).contains { $0.text == expectedWord && !$0.isCutOff }
                }
                #expect(ordGalHalted, "Orders gallery tile should draw \(expectedWord)")

                user.store.selectPortfolioTab(.positions)
                await user.settle()
                let posGalHalted = try await waitHalted(user, "NVDA") {
                    let texts = user.drawnTexts(in: gallery)
                    return texts.contains { $0.text == expectedWord && !$0.isCutOff }
                        && texts.contains { $0.text == "NVDA" && !$0.isCutOff }
                }
                #expect(posGalHalted, "Positions gallery tile should draw \(expectedWord) and keep NVDA whole")
            }
        }
    }

    // MARK: 3b — What If ends where the docked preview begins

    @Test("3b: What If ends where the docked preview begins and nothing overflows behind it", arguments: [960.0, 1080.0, 1200.0, 1440.0])
    func whatIfEndsAtDockedPreview(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 900) { user in
            _ = await user.store.dispatchCommand(.whatIf)
            await user.settle()
            user.store.setSelection(.position(id: "NVDA"))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && !user.store.overlays.isPeekFloating })
            await user.settle()

            let portfolio = user.controller.portfolioPageViewController
            let whatIf = portfolio.whatIfStressView
            let peek = user.controller.peekContainerController.view
            let root = user.controller.workspaceRootView

            #expect(!whatIf.isHidden)
            let whatIfInRoot = root.convert(whatIf.bounds, from: whatIf)
            let peekInRoot = root.convert(peek.bounds, from: peek)
            #expect(whatIfInRoot.maxX <= peekInRoot.minX + 0.5, "What If (\(whatIfInRoot)) must end before Peek (\(peekInRoot)) at \(width)")

            // Every visible subview inside WhatIfStressView stays strictly within its bounds.
            for sub in whatIf.subviews where !sub.isHidden {
                #expect(sub.frame.minX >= -0.5, "subview \(sub) left edge \(sub.frame)")
                #expect(sub.frame.maxX <= whatIf.bounds.width + 0.5, "subview \(sub) overflows WhatIf width \(whatIf.bounds.width): \(sub.frame)")
                #expect(sub.frame.maxY <= whatIf.bounds.height + 0.5, "subview \(sub) overflows WhatIf height \(whatIf.bounds.height): \(sub.frame)")
            }

            // Drawn texts inside WhatIfStressView stay inside its width and are not pushed past the right edge.
            let drawn = user.drawnTexts(in: whatIf)
            let marginTitle = user.store.localizer.string("portfolio.whatif.marginAfter")
            #expect(drawn.contains { $0.text == "What If" })
            #expect(drawn.contains { $0.text == "Largest contributors" })
            #expect(drawn.contains { $0.text == marginTitle }, "\(drawn.map(\.text))")
            let rightEdge = whatIf.bounds.width
            for text in drawn where text.text == "Largest contributors" || text.text == marginTitle {
                #expect(text.availableSize.width > 0 && text.availableSize.width <= rightEdge, "\(text) in width \(rightEdge)")
                #expect(!text.isCutOff, "\(text) is cut off at \(width)")
            }
            #expect(whatIf.clipsToBounds, "WhatIfStressView should clip to bounds as defense in depth")
        }
    }

    // MARK: 3c — Filled at 960 wide with six-figure day sum vs Today (from IBKR)

    @Test("3c: in Filled at 960 wide, a six-figure day sum never lies under Today (from IBKR)", arguments: [
        (false, TextSizeChoice.default),
        (true, TextSizeChoice.default),
        (true, TextSizeChoice.large)
    ])
    func filledSixFiguresAt960(withDockedPreview: Bool, textSize: TextSizeChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 900, settings: KeelSettings(textSize: textSize)) { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let bigFill = try OrderExecution(
                execId: "exec-big-a129",
                orderId: 9901,
                accountId: CanonicalMarket.accountId,
                contract: nvda,
                side: .sell,
                quantity: 1000,
                price: 250.00,
                venue: "NASDAQ",
                timestamp: user.store.clock.now.addingTimeInterval(-300),
                session: "Regular",
                commission: 15.00,
                realizedPnL: 123_456.78
            )
            user.broker.publishForTests([.executionRecorded(bigFill)])
            user.store.selectPortfolioTab(.filled)
            #expect(await user.waits {
                user.store.portfolioViewModelImmediate().filledTab.daySections.first?.realizedSubtotalText.contains("123,") == true
            })
            if withDockedPreview {
                await user.press(.space)
                #expect(await user.waits { user.store.overlays.isPeekOpen })
            }
            await user.settle()

            let table = user.controller.portfolioPageViewController.tableView
            let filled = table.filledTableView
            let vm = user.store.portfolioViewModelImmediate()
            let sec = try #require(vm.filledTab.daySections.first)
            let drawn = user.drawnTexts(in: filled)
            let sumDrawn = try #require(drawn.first { $0.text == sec.realizedSubtotalText }, "\(drawn.map(\.text))")
            #expect(!sumDrawn.isCutOff, "\(sumDrawn)")

            // When the provenance pill is drawn, it must sit clearly to the right of the six-figure day sum.
            let bannerWidth = max(80, filled.bounds.width - 20)
            let pillDrawn = drawn.contains { $0.text == sec.provenancePillText }
            let pillWidth = KeelTagView.measuredSize(for: KeelTagModel(text: sec.provenancePillText, tone: .neutral)).width
            let pillMinX = (10 + bannerWidth) - 8 - pillWidth
            if pillDrawn {
                let dayBold = KeelTypography.systemFont(ofSize: 12, weight: .bold, tabularDigits: false)
                let daySub = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
                let leftEnd: CGFloat = 18
                    + KeelTypography.measureSingleLine(sec.dayLabel, font: dayBold).width + 14
                    + KeelTypography.measureSingleLine(sec.fillCountLabel, font: daySub).width + 14
                    + KeelTypography.measureSingleLine(sec.commissionSubtotalText, font: daySub).width + 14
                    + KeelTypography.measureSingleLine(sec.realizedSubtotalText, font: daySub).width
                #expect(pillMinX >= leftEnd + 14, "Today (from IBKR) at \(pillMinX) overlaps day sum ending at \(leftEnd)")
            }
        }
    }

    // MARK: 4a — PRF-outage-9: five-digit total of Day P&L in Positions

    @Test("4a (PRF-outage-9): five-digit Day P&L total in Positions is drawn whole at 1440", arguments: [TextSizeChoice.default, .large])
    func dayPnLTotalFiveDigits(textSize: TextSizeChoice) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(textSize: textSize)) { user in
            let nvdaPos = try #require(user.store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
            let aaplPos = try #require(user.store.livePositions.first { $0.contract.symbol == "AAPL" && $0.contract.kind == .stock })
            // Push NVDA and AAPL day P&L so their sum crosses 5 digits while individual rows stay 4 digits.
            user.broker.publishForTests([
                .positionPnLUpdated(accountId: CanonicalMarket.accountId, positionId: nvdaPos.id, marketPrice: nil, dayPnL: 6_100.00, unrealizedPnL: nil, realizedPnL: nil),
                .positionPnLUpdated(accountId: CanonicalMarket.accountId, positionId: aaplPos.id, marketPrice: nil, dayPnL: 4_189.45, unrealizedPnL: nil, realizedPnL: nil)
            ])
            #expect(await user.waits {
                let dayCell = user.store.portfolioViewModelImmediate().positionsTab.totalFooterRow.cells.first { $0.columnKey == "pf-th-day" }
                return dayCell.map { $0.text.filter(\.isNumber).count >= 7 } == true
            })
            await user.settle()

            let footer = try #require(user.sight.views(of: PortfolioStickyFooterView.self).first)
            let dayTotal = try #require(user.store.portfolioViewModelImmediate().positionsTab.totalFooterRow.cells.first { $0.columnKey == "pf-th-day" })
            #expect(dayTotal.text.contains(","), "\(dayTotal.text)")
            let drawn = try #require(user.drawnTexts(in: footer).first { $0.text == dayTotal.text }, "\(user.drawnTexts(in: footer).map(\.text))")
            #expect(!drawn.isCutOff, "Day P&L total \(drawn) was cut off")
        }
    }

    // MARK: 4b — PRF-fates-26 / PRF-loose-15 in the real window

    @Test("4b (PRF-fates-26, PRF-loose-15): Chinese Positions table draws symbols on grouped options")
    func chineseGroupedOptionsInWindow() async throws {
        var settings = KeelSettings()
        settings.language = .simplifiedChinese
        try await AppUser.opensKeel(settings: settings) { user in
            // Add an NVDA option alongside NVDA shares so NVDA forms a multi-row group.
            let nvdaCall = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 190, right: .call)
            let groupedOptionPos = try Position(
                id: "NVDA-C190",
                accountId: CanonicalMarket.accountId,
                contract: nvdaCall,
                quantity: 3,
                averagePrice: 6.50,
                marketPrice: 7.20,
                previousClose: 6.80,
                dayPnL: 120,
                unrealizedPnL: 210
            )
            user.broker.publishForTests([.positionsUpdated(accountId: CanonicalMarket.accountId, positions: user.store.livePositions + [groupedOptionPos])])
            #expect(await user.waits {
                user.store.portfolioViewModelImmediate().positionsTab.rows.contains {
                    $0.kind == .position && $0.isChildOfMultiRowGroup && $0.symbolTitle.contains("\u{770B}")
                }
            })
            await user.settle()

            let table = user.controller.portfolioPageViewController.tableView
            let vm = user.store.portfolioViewModelImmediate()
            let groupedOptions = vm.positionsTab.rows.filter { $0.kind == .position && $0.isChildOfMultiRowGroup && $0.symbolTitle.contains("\u{770B}") }
            #expect(!groupedOptions.isEmpty)
            let drawn = user.drawnTexts(in: table)
            for row in groupedOptions {
                #expect(row.symbolTitle.hasPrefix("\(row.underlyingSymbol) "), "\(row.symbolTitle)")
                let match = try #require(drawn.first { $0.text == row.symbolTitle }, "\(row.symbolTitle) missing in \(drawn.map(\.text))")
                #expect(!match.isCutOff, "\(match)")
            }
        }
    }
}
