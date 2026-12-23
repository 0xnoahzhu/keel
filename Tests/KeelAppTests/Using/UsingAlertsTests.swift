import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// Alerts, the bell, Notifications and Settings, used the way a person uses them.
@Suite("Using the app: alerts and settings")
@MainActor
struct UsingAlertsTests {
    @Test("Command-Comma opens Settings in a window of its own, and Esc closes it")
    func commandCommaOpensSettings() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            #expect(await user.nowSees("Open at launch"))
            await user.press(.escape)
            #expect(user.store.auxiliaryWindow("settings") == nil)
        }
    }

    @Test("A1: Fix and Send Again… opens a stop for as many shares as the rejected one had")
    func fixesRejectedStop() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Notifications")
            try await user.click("Rejected, 1")
            try await user.click(user.button("Fix and Send Again…"))
            #expect(await user.nowSees("Sell AAPL"))
            #expect(user.draft?.quantity == 50)
            #expect(user.draft?.tif == .gtc)
            let stop = try #require(user.draft?.stopPrice)
            let last = try #require(user.draft.flatMap { user.store.quote(for: $0.contract)?.last })
            #expect(stop < last)
        }
    }

    @Test("P14: a sent, a changed and a cancelled order stand in Notifications")
    func ordersAreInNotifications() async throws {
        try await AppUser.opensKeel { user in
            await user.press("k", .command)
            try await user.click(.kind(NSTextField.self, in: CommandPalettePopover.self))
            await user.type("buy 10 nvda @ 170")
            await user.press(.return)
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses("Review Order"))
            try await user.chooses("Trade", "Cancel All Orders…")
            // The answer to the question itself belongs to S1.
            let answer = try #require(user.store.overlays.confirmationAlert?.buttons.firstIndex { $0.title == "Cancel All Orders" })
            await user.store.answerConfirmationAlert(buttonIndex: answer)
            #expect(await user.waits { !user.store.liveOpenOrders.contains(where: \.status.isWorking) })
            try await user.chooses("View", "Notifications")
            try await user.click(.named("Orders, ", in: NotificationCategoriesView.self))
            #expect(await user.nowSees(.named("Buy limit 170.00 × 10 NVDA placed", in: NotificationListView.self)))
            #expect(user.sees(.named("Buy limit 170.00 × 10 NVDA cancelled", in: NotificationListView.self)))
        }
    }

    @Test("N22: under 'comes within 1.0% of the strike' stands how far the stock is from the strike")
    func distanceToTheStrike() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            try await user.rightClick(.named("Buy one NVDA Dec 11 180 Call"))
            try await user.click(.row("Add Alert\u{2026}"))
            let nvidia = try #require(user.store.market.knownContract("NVDA"))
            let last = try #require(user.store.quote(for: nvidia)?.last)
            let distance = "now \(KeelFormat.decimal(last, decimals: 2)), \(KeelFormat.decimal((last / 180 - 1) * 100, decimals: 1))% away"
            let sentence = try #require(try await user.finds(.kind(AlertSentenceRowView.self)).view as? AlertSentenceRowView)
            #expect(await user.waits { sentence.nowLabel.text == distance }, "\(sentence.nowLabel.text) is not \(distance)")
        }
    }

    @Test("A2: the menu of a notification opens at the pointer")
    func menuOfNotification() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Notifications")
            let list = try #require(user.sight.views(of: NotificationRowView.self).last)
            try await user.rightClick(.view(list))
            try await user.expectsMenuAtPointer("the last notification")
        }
    }

    @Test("A7: the choices of a pop-up button in Settings open at the button", arguments: ["Open at launch", "Language", "Candles"])
    func choicesOpenAtButton(name: String) async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let button = try await user.frame(of: .named(name))
            try await user.click(.named(name))
            #expect(try await user.distance(from: .kind(KeelMenuView.self), to: button) <= 8)
            let menu = try await user.frame(of: .kind(KeelMenuView.self))
            #expect(CGRect(origin: .zero, size: user.window.frame.size).contains(menu))
        }
    }

    @Test("S9: a chip of the market strip is dragged to another place in Settings while the market moves")
    func dragsChip() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Edit market strip")
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let strip = try #require(user.sight.views(of: MarketStripReorderView.self).first as? MarketStripReorderView)
            let before = user.store.settings.marketStripSymbols
            try await user.holdMouse(on: .view(strip.chipViews[0]))
            await user.marketMovesOnce()
            let step = strip.chipViews[2].frame.midX - strip.chipViews[0].frame.midX
            await user.dragPointer(by: CGVector(dx: step + 6, dy: 0))
            await user.letGo()
            let after = [before[1], before[2], before[0]] + before.dropFirst(3)
            #expect(await user.waits { user.store.settings.marketStripSymbols == after })
            #expect(strip.window != nil, "the pane keeps its views")
        }
    }

    @Test("A14: Command-Z takes a stock of the lock screen back out of the list that Settings shows")
    func undoIsShownInSettings() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .privacyAndSecurity)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let list = try #require(user.sight.views(of: LockStocksListBoxView.self).first as? LockStocksListBoxView)
            let before = list.rows.map(\.symbol)
            try await user.store.addLockSymbol(LockSymbolEntry(contract: .stock("PLTR", conId: 444_857_009, name: "Palantir", primaryExchange: "NASDAQ")))
            #expect(await user.waits { list.rows.count == before.count + 1 })
            await user.press("z", .command)
            #expect(await user.waits { list.rows.map(\.symbol) == before })
        }
    }

    @Test("A23: after Add Alert its note stands once, also with the bell open on Alerts")
    func alertNoteStandsOnce() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Add Alert…")
            await user.press(.return)
            #expect(await user.waits { user.notes("Alert added").count == 1 })
            try await user.click("Notifications, 3 unread, needs attention")
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            await user.settle()
            #expect(user.notes("Alert added").count == 1)
        }
    }

    @Test("A3: prices and the badge go on while the sound of an alert plays")
    func pricesGoOnDuringSoundOfAlert() async throws {
        let mac = SlowMac()
        try await AppUser.opensKeel(mac: mac) { user in
            let nvda = try #require(user.store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" })
            let price = try #require(user.store.equityOrIndexQuote(forSymbol: "NVDA")?.last)
            for kind in [AlertKindId.risesAbove, .fallsBelow] {
                let level = price + (kind == .risesAbove ? 0.02 : -0.02)
                try await user.store.addOrReplaceAlertRule(
                    AlertRule(
                        id: "sound-\(kind.rawValue)", subject: nvda.subject,
                        condition: AlertCondition(kind: kind, parameters: [.value: .number(level)]),
                        summaryText: "NVDA", repeatRule: .everyTime, hours: .allSessions, createdAt: user.store.clock.now
                    )
                )
            }
            let unread = user.store.notificationBadge.unreadCount
            for _ in 0..<40 where mac.playCount == 0 { await user.marketMovesOnce() }
            #expect(mac.playCount > 0)
            #expect(await user.waits { user.store.notificationBadge.unreadCount > unread })
            let quote = user.store.equityOrIndexQuote(forSymbol: "NVDA")
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(user.store.equityOrIndexQuote(forSymbol: "NVDA") != quote)
            #expect(!mac.hasEnded, "the app waited for macOS")
        }
    }

    @Test("A8: the menu of a pop-up button in Settings has the keys until it closes")
    func menuInSettings() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let style = user.store.settings.candleStyle
            func opensMenu() async throws {
                try await user.click("Candles")
                #expect(await user.nowSees(.kind(KeelMenuView.self)))
            }
            try await opensMenu()
            await user.press(.down)
            #expect(user.store.settings.candleStyle == style)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            #expect(user.store.auxiliaryWindow("settings") != nil)
            #expect(user.store.settings.candleStyle == style)

            try await opensMenu()
            await user.press(.down)
            await user.press(.return)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            #expect(await user.waits { user.store.settings.candleStyle != style })
        }
    }

    @Test("A11: Esc closes the sheet for the PIN and leaves Settings open")
    func escapeInPinSheet() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            try await user.click(.at(70, 163))  // Privacy and Security
            try await user.click("Change PIN…")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ChangePinSheet.self)))
            #expect(user.store.auxiliaryWindow("settings") != nil)
        }
    }

    @Test("A24: Open the Option Chain of a notification opens it at the expiry and the row of its contract")
    func notificationOpensItsContract() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Notifications")
            try await user.click("Open the Option Chain")
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { chain.viewModel.expiryId == "20261218" })
            #expect(chain.viewModel.contractUnderCursor?.displayLabel == "TSLA Dec 18 340 P")
            #expect(await user.nowSees(.named("Buy one TSLA Dec 18 340 Put")))
        }
    }

    @Test("A28: a kind button says the same number as the sentence, and a fall of 100 % is not taken")
    func buttonSaysNumber() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            #expect(model.chooseKind(.upMoreThanPct))
            model.typeText("5.5", in: .value)
            await user.settle()
            #expect(user.sees(.named("Up More Than 5.5%", in: AlertFormView.self)))
            model.typeText("3", in: .value)
            await user.settle()
            #expect(user.sees(.named("Up More Than 3%", in: AlertFormView.self)))
            for kind in [AlertKindId.downMoreThanPct, .pullbackFromHigh] {
                #expect(model.chooseKind(kind))
                model.typeText("150", in: .value)
                await user.settle()
                let field = try #require(user.sight.views(of: AlertNumberTokenView.self).first as? AlertNumberTokenView)
                #expect(field.input.toolTip?.contains("99.9") == true, "A29: \(kind)")
                let alerts = user.store.alertEngineState.rules.count
                #expect(await model.save() == false)
                #expect(user.store.alertEngineState.rules.count == alerts)
            }
        }
    }

    @Test("A22: the chart of a new alert draws candles the way Settings says", arguments: CandleStyleChoice.allCases)
    func previewCandles(style: CandleStyleChoice) async throws {
        var settings = KeelSettings()
        settings.candleStyle = style
        try await AppUser.opensKeel(settings: settings) { user in
            let model = try await user.opensAlertWindow()
            #expect(await user.waits { model.previewSeries != nil })
            await user.settle()
            let chart = try #require(user.sight.views(of: AlertPreviewChartView.self).first as? AlertPreviewChartView)
            #expect(chart.canvas.model.candleFillStyle == (style == .hollowRising ? .hollow : .filled))
        }
    }

    @Test("A21: a moment that would have sounded is drawn over one that stays quiet")
    func soundingMarksOnTop() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            #expect(await user.waits { model.previewSeries != nil })
            #expect(model.chooseKind(.fallsBelow))
            for rule in [AlertRepeatRule.onlyOnce, .onceADay] {
                model.chooseRepeat(rule)
                let sounds = try #require(model.previewSeries).marks.map(\.isFilled)
                #expect(sounds.contains(true) && sounds.contains(false))
                #expect(sounds == sounds.filter { !$0 } + sounds.filter { $0 })
            }
        }
    }

    @Test("A26: another pane of Settings begins at its top")
    func paneBeginsAtTop() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .privacyAndSecurity)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let pane = try #require(user.sight.views(of: NSScrollView.self).compactMap { $0 as? NSScrollView }.first)
            // The wheel moves a scroll view of AppKit only with a window on the screen.
            pane.contentView.scroll(to: CGPoint(x: 0, y: 100))
            #expect(pane.contentView.bounds.minY > 0, "\(pane.documentView?.frame.height ?? 0) in \(pane.frame)")
            try await user.click(.named("Notifications", in: nil))
            #expect(await user.waits { pane.contentView.bounds.minY <= 0 })
        }
    }

    @Test("A16, A25: the lock screen tells VoiceOver what it asks for, how much is typed and that the PIN was wrong")
    func lockScreenSpeaks() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            #expect(await user.nowSees("Enter 6-character PIN"))
            let cover = user.controller.lockScreenCoverView
            @MainActor func value() -> String? { cover.pinCellsView.accessibilityValue() as? String }
            #expect(user.sight.things().contains { $0.name == "Keel" || $0.value == "Keel" })
            #expect(value() == "0 of 6 entered")
            await user.press("9")
            #expect(await user.waits { value() == "1 of 6 entered" })
            for _ in 0..<5 { await user.press("9") }
            #expect(await user.waits { cover.messageView.text == "Incorrect PIN" })
            #expect(await user.waits { value() == "0 of 6 entered" })
            #expect(cover.messageView.accessibilityValue() as? String == "Incorrect PIN")
        }
    }

    @Test("A25: a wrong PIN shakes its places, which come to rest where they were, and stays still with Reduce Motion", arguments: [false, true])
    func wrongPinShakes(reduceMotion: Bool) async throws {
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: reduceMotion)
            await user.press("l", .command)
            #expect(await user.nowSees("Enter 6-character PIN"))
            let cells = user.controller.lockScreenCoverView.pinCellsView
            let place = cells.frame
            for _ in 0..<6 { await user.press("9") }
            var hasShaken = false
            #expect(await user.waits {
                hasShaken = hasShaken || cells.layer?.animation(forKey: LockPinCellsView.shakeKey) != nil
                return user.controller.lockScreenCoverView.messageView.text == "Incorrect PIN" && (hasShaken || reduceMotion)
            })
            #expect(hasShaken == !reduceMotion)
            #expect(cells.frame == place)
        }
    }

    @Test("A25: only Return in the field and the button reset Keel")
    func leavingFieldResetsNothing() async throws {
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            #expect(await user.nowSees("Enter 6-character PIN"))
            try await user.click("Forgot PIN?")
            let dialog = try #require(try await user.finds(.kind(ResetKeelDialog.self)).view as? ResetKeelDialog)
            try await user.click(.kind(NSTextField.self, in: ResetKeelDialog.self))
            await user.type("RESET")
            #expect(await user.waits { user.sees(.named("Cancel", in: ResetKeelDialog.self)) })
            try await user.click(.named("Cancel", in: ResetKeelDialog.self))
            #expect(await user.waits { dialog.window == nil })
            await user.settle()
            #expect(user.store.isLocked)
            #expect(!user.store.watchlists.isEmpty)
        }
    }

    @Test("A20: the alert on the account shows the profit of the day that its head shows")
    func profitOfTheDay() async throws {
        try await AppUser.opensKeel { user in
            await user.press("a", [.command, .option])
            #expect(await user.nowSees("New Alert"))
            try await user.click(.at(273, 104))
            try await user.click(.row("My Account"))
            for _ in 0..<3 {
                await user.marketMovesOnce()
                await user.settle()
                let account = user.store.accountOfThisMoment
                let profit = KeelFormat.usd(try #require(account).dayPnL, decimals: 0, signed: true)
                #expect(user.sees(.named("now \(profit)")))
                #expect(user.sees(.named("today \(profit)")))
            }
        }
    }

    @Test("A37: a reminder whose time passed while the connection was down stands in Notifications, without a sound")
    func missedWhileTheConnectionWasDown() async throws {
        var settings = KeelSettings()
        settings.autoLockTimeout = .never
        try await AppUser.opensKeel(settings: settings) { user in
            let nvda = try #require(user.store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" })
            try await user.store.addOrReplaceAlertRule(AlertRule(
                id: "reminder", subject: nvda.subject,
                condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("close15")]),
                repeatRule: .onceADay, createdAt: user.store.clock.now
            ))
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            user.clock.setNow(TradeDate(easternCalendarDateOf: user.clock.now).easternDate(hour: 15, minute: 55))
            await user.broker.setConnectionUp(true)
            #expect(await user.waits { user.store.connectionState.isConnected })
            try await user.chooses("View", "Notifications")
            try await user.click(.named("Alerts, ", in: NotificationCategoriesView.self))
            #expect(await user.nowSees(.named(
                "While the connection was down: the NVDA reminder of 3:45 PM was due", in: NotificationListView.self
            )))
            let rule = try #require(user.store.alertEngineState.rules.first { $0.id == "reminder" })
            #expect(rule.sounds.isEmpty)
            #expect(rule.isEnabled)
        }
    }
}

extension AppUser {
    fileprivate func opensAlertWindow() async throws -> AlertWindowViewModel {
        try await chooses("View", "Trade")
        try await chooses("Trade", "Add Alert…")
        #expect(await nowSees(.kind(AlertFormView.self)))
        return try #require(controller.alertWindowSheetController.viewModel)
    }
}
