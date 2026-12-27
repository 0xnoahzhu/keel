import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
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
            try await user.opensOrder(.init(.buy, 10, "NVDA", limit: 170))
            #expect(await user.nowSees("Buy NVDA"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees("Review Order"))
            await user.waits(.seconds(2))
            try await user.click(user.button("Confirm"))
            #expect(await user.nowMisses("Review Order"))
            try await user.chooses("Trade", "Cancel All Orders…")
            // The answer to the question itself belongs to S1.
            let alert = try #require(user.store.overlays.confirmationAlert)
            let answer = try #require(alert.buttons.firstIndex { $0.title == "Cancel All Orders" })
            await user.store.answerConfirmationAlert(id: alert.id, buttonIndex: answer)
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
            try await user.rightClick(.named("Add to the strategy: buy one NVDA Dec 11 180 Call"))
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
            if let buttonView = try? await user.finds(.named(name)).view {
                buttonView.scrollToVisible(buttonView.bounds)
                await user.settle()
            }
            let found = try await user.finds(.named(name))
            let button = try await user.frame(of: .named(name))
            try await user.click(.named(name))
            let menu = try #require(user.nativeMenuPresentation, "\(name) did not open a native NSMenu")
            #expect(user.sight.views(of: KeelMenuView.self).isEmpty)
            #expect(menu.anchorView === found.view)
            #expect(menu.menu.items.count > 1)
            #expect(menu.positionedItem?.state == .on)
            let across = max(0, menu.anchorPointInWindow.x - button.maxX, button.minX - menu.anchorPointInWindow.x)
            let down = max(0, menu.anchorPointInWindow.y - button.maxY, button.minY - menu.anchorPointInWindow.y)
            #expect(hypot(across, down) <= 8)
            #expect(CGRect(origin: .zero, size: user.window.frame.size).contains(menu.anchorPointInWindow))
            await user.press(.escape)
            #expect(user.nativeMenu == nil)
        }
    }

    @MainActor private static func stripCard(in view: NSView?) -> MarketStripReorderView? {
        guard let view else { return nil }
        if let strip = view as? MarketStripReorderView { return strip }
        return view.subviews.lazy.compactMap { stripCard(in: $0) }.first
    }

    @Test("S9: a chip of the market strip is dragged to another place in Settings while the market moves")
    func dragsChip() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            // The card stands below the fold of the pane.
            let card = try #require(Self.stripCard(in: user.window.contentView))
            card.scrollToVisible(card.bounds)
            await user.settle()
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

    @Test("A23: after Add Alert it is told once, also with the bell open on Alerts")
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
            if let candlesView = try? await user.finds(.named("Candles")).view {
                candlesView.scrollToVisible(candlesView.bounds)
                await user.settle()
            }
            let style = user.store.settings.candleStyle
            @MainActor func opensMenu() async throws {
                try await user.click("Candles")
                #expect(await user.waits { user.nativeMenu != nil })
                #expect(user.sight.views(of: KeelMenuView.self).isEmpty)
            }
            try await opensMenu()
            let initialHighlight = user.nativeMenuPresentation?.highlightedIndex
            await user.press(.down)
            #expect(user.nativeMenuPresentation?.highlightedIndex != initialHighlight)
            #expect(user.store.settings.candleStyle == style)
            await user.press(.escape)
            #expect(user.nativeMenu == nil)
            #expect(user.store.auxiliaryWindow("settings") != nil)
            #expect(user.store.settings.candleStyle == style)

            try await opensMenu()
            await user.press(.down)
            await user.press(.return)
            #expect(user.nativeMenu == nil)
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

    /// Opens Settings at a pane.
    private func opensSettings(_ pane: SettingsPane, _ user: AppUser) async throws {
        user.store.openSettings(pane: pane)
        await user.turns(to: try #require(await user.opensWindow("settings")))
        await user.settle()
    }

    @MainActor
    private func spokenTexts(_ user: AppUser) -> [String] {
        (user.window.contentView?.spokenElements ?? []).flatMap {
            [$0.accessibilityLabel(), $0.accessibilityValue() as? String].compactMap(\.self)
        }
    }

    @Test("N92: VoiceOver reads the stocks added for the lock screen, the values of Connection, and why a PIN was refused")
    func settingsSpeak() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            try await opensSettings(.connection, user)
            let version = try #require(user.store.gatewayInfo?.gatewayVersionLabel)
            #expect(await user.waits { spokenTexts(user).contains { $0.contains(version) } }, "\(spokenTexts(user))")
            #expect(spokenTexts(user).contains { $0.contains("DU\u{2022}\u{2022}\u{2022}0000") } && !spokenTexts(user).contains { $0.contains("DU0000000") })

            // Outside the simulated market the part Added by You begins empty (A84).
            for entry in LockSymbolList.canonicalDefaultUserSymbols { try await user.store.addLockSymbol(entry) }
            try await opensSettings(.privacyAndSecurity, user)
            #expect(await user.waits { spokenTexts(user).contains { $0.hasPrefix("AMD") } }, "\(spokenTexts(user))")
            #expect(spokenTexts(user).contains { $0.hasPrefix("SPY") })
            let own = try #require(user.window.contentView?.spokenElements.first { $0.accessibilityLabel()?.hasPrefix("SPY") == true })
            #expect(own.accessibilityPerformPress())
            #expect(await user.waits {
                user.window.contentView?.spokenElements.first { $0.accessibilityLabel()?.hasPrefix("SPY") == true }?.isAccessibilitySelected() == true
            })

            try await user.click("Change PIN…")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))
            for pin in ["123456", "135790", "135791"] {
                await user.type(pin)
                if pin != "135791" { await user.press(.tab) }
            }
            await user.press(.return)
            #expect(await user.waits { spokenTexts(user).contains("The two new PINs are not the same.") }, "\(spokenTexts(user))")
        }
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees(.kind(ResetKeelDialog.self)))
            let dialog = try #require(user.window.contentView?.firstSubview(ResetKeelDialog.self))
            #expect(dialog.spokenElements.contains { ($0.accessibilityLabel()?.count ?? 0) > 80 })
        }
    }

    @Test("N93: after a change of the language VoiceOver calls everything by its new name")
    func namesFollowTheLanguage() async throws {
        let (english, chinese) = (Localizer(language: .english), Localizer(language: .simplifiedChinese))
        try await AppUser.opensKeel { user in
            // Everything that keeps its views is built in English first.
            for page in ["1", "2", "3"] { await user.press(Key(Character(page)), .command) }
            await user.press("2", .command)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(spokenTexts(user).contains(english.string("a11y.group.tif")) || spokenTexts(user).contains("Time in force"))
            await user.press(.escape)
            try await opensSettings(.general, user)
            let main = try #require(user.controller.window)
            try await user.store.changeSetting(.language(.simplifiedChinese))
            await user.settle()
            // The words of the English table that Chinese does not use as they are.
            let words = Set(Localizer.allKeys(for: .english).filter { chinese.string($0) != english.string($0) && english.string($0).contains(where: \.isLowercase) }.map { english.string($0) })
                .subtracting(Localizer.allKeys(for: .simplifiedChinese).map { chinese.string($0) })
            @MainActor func expectsNoEnglish(_ place: String) {
                let left = Set(spokenTexts(user)).intersection(words)
                #expect(left.isEmpty, "\(place): \(left)")
            }
            for pane in SettingsPane.allCases {
                user.store.openSettings(pane: pane)
                await user.settle()
                expectsNoEnglish("\(pane)")
            }
            await user.turns(to: main)
            for page in ["1", "2", "3"] {
                await user.press(Key(Character(page)), .command)
                await user.settle()
                expectsNoEnglish("page \(page)")
            }
            await user.press("2", .command)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            expectsNoEnglish("order window")
        }
    }

    @Test("A63: whoever switches a sound on hears it once, there and then; switching off and the other columns are silent")
    func switchedOnSoundsAreHeard() async throws {
        let mac = SlowMac()
        try await AppUser.opensKeel(mac: mac) { user in
            try await opensSettings(.notifications, user)
            let before = mac.playCount
            var expected: [KeelSoundCue] = []
            for (kind, cue) in [("Orders placed or changed", KeelSoundCue.order), ("Fills", .fill), ("Rejected orders", .reject)] {
                let preference = NotificationPreferenceKind(rawValue: cue.rawValue)!
                for _ in 0 ..< 2 {
                    let wasOn = user.store.settings.channels(for: preference).sound
                    try await user.click(.named("\(kind) sound"))
                    #expect(await user.waits { user.store.settings.channels(for: preference).sound != wasOn })
                    if !wasOn { expected.append(cue) }
                    #expect(await user.waits { mac.playedCues.dropFirst(before).elementsEqual(expected) }, "\(kind): \(mac.playedCues)")
                }
                try await user.click(.named("\(kind) in Keel"))
                try await user.click(.named("\(kind) in Keel"))
            }
            #expect(mac.playedCues.dropFirst(before).elementsEqual(expected))
            #expect(expected.count == 3)

            user.store.openSettings(pane: .privacyAndSecurity)
            await user.settle()
            let row = user.store.settings.lockSoundEnabled
            try await user.click("Lock sound")
            #expect(await user.waits { user.store.settings.lockSoundEnabled != row })
            try await user.click("Lock sound")
            #expect(await user.waits { user.store.settings.lockSoundEnabled == row })
            #expect(await user.waits { mac.playedCues.dropFirst(before).elementsEqual(expected + [.lock]) }, "\(mac.playedCues)")
        }
    }

    @Test("N96: the strip's search says that nothing matches what is typed, and adds a known one whose Return came before the answer")
    func stripSaysWhy() async throws {
        try await AppUser.opensKeel { user in
            try await opensSettings(.general, user)
            let editor = try #require(user.window.contentView?.firstSubview(MarketStripReorderView.self))
            editor.scrollToVisible(editor.bounds)
            await user.settle()
            try await user.click(.named("Add\u{2026}", in: MarketStripReorderView.self))
            await user.type("zzzz")
            let nothing = "No US stock, ETF or index matches \u{201C}zzzz\u{201D}"
            #expect(await user.waits { spokenTexts(user).contains(nothing) }, "\(spokenTexts(user))")

            await user.press("a", .command)
            await user.type("avgo")
            await user.press(.return)
            #expect(await user.waits { user.store.settings.marketStripSymbols.last == "AVGO" }, "\(user.store.settings.marketStripSymbols)")
        }
    }

    @Test("N99: the switch in Notifications keeps balances and positions out of what macOS shows, and is on at first", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func balancesInNotifications(language: AppLanguageChoice) async throws {
        let mac = SlowMac()
        try await AppUser.opensKeel(settings: KeelSettings(language: language), mac: mac) { user in
            #expect(user.store.settings.hideBalancesInNotifications)
            #expect(user.store.alertEngineState.configuration.redactBalancesInNotifications)
            try await opensSettings(.notifications, user)
            let name = user.store.localizer.string("settings.macOS.hideBalances")
            let control = try #require(user.window.contentView?.spokenElements.compactMap { $0 as? KeelSwitch }.first { $0.accessibilityLabel() == name })
            control.scrollToVisible(control.bounds)
            await user.settle()
            try await user.click(.view(control))
            #expect(await user.waits { !user.store.settings.hideBalancesInNotifications })
            #expect(await user.waits { !user.store.alertEngineState.configuration.redactBalancesInNotifications })
            #expect(!user.store.localizer.string("settings.macOS.hideBalances.help").isEmpty)
        }
    }

    @Test("A47 point 9: an index has no headlines: New Alert does not offer New Headline, and News says so in one sentence")
    func noHeadlinesForAnIndex() async throws {
        var settings = KeelSettings()
        settings.alertConfiguration.allowIndexAlerts = true
        try await AppUser.opensKeel(settings: settings) { user in
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.named("New Headline", in: AlertFormView.self)))
            await user.press(.escape)
            user.store.openAlertWindow(.symbol("SPX"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            #expect(await user.nowSees(.named("RSI", in: AlertFormView.self)))
            #expect(!user.sees(.named("New Headline", in: AlertFormView.self)))
            await user.press(.escape)
            await user.store.selectSymbol("SPX", page: .trade)
            #expect(await user.waits { user.store.navigation.activeSymbol == "SPX" })
            try await user.click("News")
            let sentence = "IBKR has no headlines for an index."
            #expect(await user.waits { user.controller.window?.contentView?.spokenElements.contains { $0.accessibilityLabel() == sentence } == true
                    || user.sees(.named(sentence)) })
        }
    }

    @Test("A47 point 9: when the alerts cannot be written the window stays open and says why, and a second try makes one alert")
    func alertThatCannotBeWritten() async throws {
        try await AppUser.opensKeel { user in
            let file = user.store.diskStore.rootDirectory.appendingPathComponent("data/alerts.json")
            let before = user.store.alertEngineState.rules
            // A folder in the place of the file: nothing can be written there.
            let kept = try? Data(contentsOf: file)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file.appendingPathComponent("in the way"), withIntermediateDirectories: true)
            try await user.chooses("Trade", "Add Alert…")
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            for _ in 0..<2 {
                try await user.click(user.button("Add Alert"))
                #expect(await user.waits { user.sight.things().contains { ($0.name + $0.value).contains("The alert could not be saved.") } })
                #expect(user.sees(.kind(AlertFormView.self)))
                #expect(user.store.alertEngineState.rules.map(\.id) == before.map(\.id))
            }
            try FileManager.default.removeItem(at: file)
            try kept?.write(to: file)
            try await user.click(user.button("Add Alert"))
            #expect(await user.nowMisses(.kind(AlertFormView.self)))
            #expect(user.store.alertEngineState.rules.count == before.count + 1)
        }
    }

    @Test("A24: Open the Option Chain of a notification opens it at the expiry and the row of its contract")
    func notificationOpensItsContract() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Notifications")
            try await user.click("Open the Option Chain")
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { chain.viewModel.expiryId == "20261218" })
            #expect(await user.waits { chain.viewModel.contractUnderCursor?.displayLabel == "TSLA Dec 18 340 P" })
            #expect(await user.nowSees(.named("Add to the strategy: buy one TSLA Dec 18 340 Put")))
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
            // The shake is over in a third of a second, and a busy Mac may look later than that: its time stands still until it was seen.
            cells.layer?.speed = 0
            for _ in 0..<6 { await user.press("9") }
            var hasShaken = false
            #expect(await user.waits {
                hasShaken = hasShaken || cells.layer?.animation(forKey: LockPinCellsView.shakeKey) != nil
                return user.controller.lockScreenCoverView.messageView.text == "Incorrect PIN" && (hasShaken || reduceMotion)
            })
            #expect(hasShaken == !reduceMotion)
            cells.layer?.speed = 1
            #expect(await user.waits { cells.layer?.animation(forKey: LockPinCellsView.shakeKey) == nil })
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
            try await user.click(.view(user.controller.alertWindowSheetController.bodyView.subjectButton))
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

    @Test("N75: a sentence with choices is written anew when its kind changes: nothing of the kind before stays under it")
    func sentenceOfAnotherKind() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            for kind in [AlertKindId.reminderAtTime, .rsi, .macd, .reminderAtTime, .movingAverage, .risesAbove, .bollinger, .kdj] {
                #expect(model.chooseKind(kind))
                await user.settle()
                let row = try #require(user.sight.views(of: AlertSentenceRowView.self).first as? AlertSentenceRowView)
                let written = model.sentence.compactMap { part -> String? in
                    switch part {
                    case .text: return nil
                    case .number(let token): return "number \(token.id.rawValue)"
                    case .picker(let token): return "choice \(token.id.rawValue)"
                    }
                }
                #expect(user.sight.views(of: AlertNumberTokenView.self).count + user.sight.views(of: KeelPullDownButton.self, in: row).count
                    == written.count, "\(kind): \(written)")
            }
        }
    }

    @Test("N76: Esc closes the menu of the symbol and nothing else, the next Esc closes the window")
    func escapeInTheMenuOfTheSymbol() async throws {
        try await AppUser.opensKeel { user in
            _ = try await user.opensAlertWindow()
            try await user.click(.named("NVDA", in: AlertWindowBodyView.self))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            #expect(user.sees("New Alert"))
            await user.press(.escape)
            #expect(await user.nowMisses("New Alert"))
        }
    }

    @Test("PRF-alerts-15, A124: Portfolio says that an alert was added for some seconds, and Command-Z takes it back")
    func alertAddedOnPortfolio() async throws {
        try await AppUser.opensKeel { user in
            let before = user.store.alertEngineState.rules.count
            try await user.chooses("View", "Portfolio")
            await user.press("a", [.command, .option])
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            await user.press(.return)
            #expect(await user.waits { user.store.alertEngineState.rules.count == before + 1 })
            #expect(await user.waits { user.capsule?.notice?.title == "Alert added" })
            await user.waits(.seconds(12))
            #expect(await user.waits { user.capsule == nil })
            await user.press("z", .command)
            #expect(await user.waits { user.store.alertEngineState.rules.count == before })
            #expect(user.notes("Alert added").count == 1)
        }
    }

    @Test("N76: Esc closes the menu of a notification and of an alert")
    func escapeInMenusOfNotifications() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Notifications")
            try await user.rightClick(.kind(NotificationRowView.self))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
        }
    }

    @Test("N77: the first Tab of New Alert goes to the value, or to the first choice of a sentence without one")
    func firstTab() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            await user.press(.tab)
            await user.type("191.5")
            #expect(await user.waits { model.sentenceText == "NVDA rises above 191.5" }, "\(model.sentenceText)")
            await user.press(.escape)
            #expect(await user.nowMisses("New Alert"))

            let time = try await user.opensAlertWindow()
            #expect(time.chooseKind(.reminderAtTime))
            await user.settle()
            await user.press(.tab)
            let row = try #require(user.sight.views(of: AlertSentenceRowView.self).first)
            #expect(user.window.firstResponder.flatMap { $0 as? NSView }?.isDescendant(of: row) == true, "\(String(describing: user.window.firstResponder))")
        }
    }

    @Test("N78: a wrong value says why beside the field, and Add Alert is dimmed until it is right", arguments: ["0", "abc", "99999", ""])
    func wrongValue(typed: String) async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            #expect(model.chooseKind(.downMoreThanPct))
            await user.settle()
            try await user.click(.kind(NSTextField.self, in: AlertNumberTokenView.self))
            await user.press("a", .command)
            await user.press(.delete)
            await user.type(typed)
            let reason = try #require(model.invalidText)
            #expect(await user.nowSees(.named(reason, in: AlertSentenceRowView.self)))
            let button = try #require(user.sight.views(of: KeelButton.self).compactMap { $0 as? KeelButton }.first { $0.title == "Add Alert" })
            #expect(!button.isEnabled)
            #expect(button.customToolTip == reason)
            #expect(user.sees(.named("Down More Than \u{2014}", in: AlertFormView.self)), "\(user.describesWindow("Down More"))")
            let alerts = user.store.alertEngineState.rules.count
            await user.press(.return)
            await user.settle()
            #expect(user.sees("New Alert"))
            #expect(user.store.alertEngineState.rules.count == alerts)

            await user.press("a", .command)
            await user.type("4")
            #expect(await user.waits { button.isEnabled })
            #expect(!user.sees(.named(reason, in: AlertSentenceRowView.self)))
            #expect(user.sees(.named("Down More Than 4%", in: AlertFormView.self)))
        }
    }

    @Test("N81: the notification of an alert keeps the level at which it sounded, also when the alert has moved since")
    func levelOfThatMoment() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            model.typeText("186", in: .value)
            #expect(await model.save())
            let id = try #require(user.store.alertEngineState.rules.last?.id)
            await user.broker.setPriceOverride(186.4, for: try #require(user.store.equityOrIndexContract(forSymbol: "NVDA")))
            await user.marketMovesOnce()
            try await user.chooses("View", "Notifications")
            try await user.click(.named("Alerts, ", in: NotificationCategoriesView.self))
            try await user.click(.named("NVDA rises above 186.00", in: NotificationListView.self))
            #expect(await user.nowSees("NVDA that day \u{00B7} alert at 186.00"))
            try await user.store.moveAlertLevel(id: id, to: 195)
            await user.settle()
            #expect(user.sees("NVDA that day \u{00B7} alert at 186.00"))
        }
    }

    @Test("N78: in the smallest window the reason of a wrong value is in view while it is typed")
    func reasonInASmallWindow() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            let option = try #require(user.store.livePositions.first { $0.contract.kind == .option }).contract
            user.store.openAlertWindow(.option(contractId: option.id))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let model = try #require(user.controller.alertWindowSheetController.viewModel)
            #expect(model.chooseKind(.optionPriceAbove))
            await user.settle()
            await user.press(.tab)
            await user.type("0")
            let reason = try #require(model.invalidText)
            #expect(await user.nowSees(.named(reason, in: AlertSentenceRowView.self)))
            let row = try #require(user.sight.views(of: AlertSentenceRowView.self).first)
            #expect(row.visibleRect.contains(row.bounds), "\(row.visibleRect) of \(row.bounds)")
        }
    }

    @Test("N79: the notification of an option's price draws the option and its price, not the stock at the option's price")
    func chartOfAnOptionAlert() async throws {
        try await AppUser.opensKeel { user in
            let option = try #require(user.store.livePositions.first { $0.contract.kind == .option }).contract
            let last = try #require(await user.waitsForPrice(of: option))
            user.store.openAlertWindow(.option(contractId: option.id))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let model = try #require(user.controller.alertWindowSheetController.viewModel)
            #expect(model.chooseKind(.optionPriceAbove))
            let level = (last * 1.2 * 20).rounded() / 20
            model.typeText(KeelFormat.decimal(level, decimals: 2), in: .value)
            #expect(await model.save())
            await user.broker.setPriceOverride(last * 1.4, for: option)
            await user.marketMovesOnce()
            let item = try #require(user.store.alertEngineState.notifications.first { $0.alertedLevel?.optionContract != nil })
            #expect(item.alertedLevel?.price == level)
            try await user.chooses("View", "Notifications")
            try await user.click(.named("Alerts, ", in: NotificationCategoriesView.self))
            try await user.click(.kind(NotificationRowView.self, in: NotificationListView.self))
            #expect(await user.nowSees(.named("\(option.displayLabel) that day \u{00B7} alert at \(KeelFormat.decimal(level, decimals: 2))")),
                "\(user.describesWindow("that day"))")
        }
    }

    @Test("N80: an index offers no condition on a bid, a volume or a halt")
    func kindsOfAnIndex() async throws {
        var settings = KeelSettings()
        settings.alertConfiguration.allowIndexAlerts = true
        try await AppUser.opensKeel(settings: settings) { user in
            user.store.openAlertWindow(.symbol("SPX"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            for name in ["Enters a Range", "MACD", "RSI", "At a Time"] {
                #expect(await user.nowSees(.named(name, in: AlertFormView.self)), "\(name)")
            }
            for name in ["Bid Rises Above", "Ask Falls Below", "Volume Above", "Turnover Above", "Bid Size Above", "Halted or Resumed"] {
                #expect(!user.sees(.named(name, in: AlertFormView.self)), "\(name)")
            }
        }
    }

    @Test("N82: a range typed the wrong way round is kept in its order")
    func rangeInItsOrder() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            #expect(model.chooseKind(.entersRange))
            model.typeText("190", in: .low)
            model.typeText("186", in: .high)
            await user.settle()
            try await user.click(user.button("Add Alert"))
            #expect(await user.nowMisses("New Alert"))
            let rule = try #require(user.store.alertEngineState.rules.last)
            #expect(rule.condition.parameters.number(for: .low) == 186)
            #expect(rule.condition.parameters.number(for: .high) == 190)
            #expect(rule.summaryText == "NVDA enters 186.00 to 190.00", "\(rule.summaryText)")
        }
    }

    @Test("N83: choosing the symbol that is chosen already leaves the sentence as it is")
    func sameSymbolAgain() async throws {
        try await AppUser.opensKeel { user in
            let model = try await user.opensAlertWindow()
            model.typeText("191", in: .value)
            await user.settle()
            let field = try #require(user.sight.views(of: AlertNumberTokenView.self).first)
            try await user.click(.named("NVDA", in: AlertWindowBodyView.self))
            try await user.click(.row("NVDA", in: KeelMenuView.self))
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            #expect(user.sight.views(of: AlertNumberTokenView.self).first === field)
            #expect(model.sentenceText == "NVDA rises above 191")
        }
    }

    @Test("N84: without a connection the preview speaks of its own bars and not of orders, and they come with the connection")
    func previewWithoutConnection() async throws {
        try await AppUser.opensKeel { user in
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            user.store.openAlertWindow(.symbol("AMZN"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let model = try #require(user.controller.alertWindowSheetController.viewModel)
            #expect(await user.nowSees("Not connected. This comes when the connection is back."),
                "\(user.describesWindow("onnect"))")
            #expect(model.previewSeries == nil)
            await user.broker.setConnectionUp(true)
            #expect(await user.waits { model.previewSeries != nil })
        }
    }

    @Test("A46: an alert on a position that is closed by now says so, and stays")
    func alertOnAClosedPosition() async throws {
        try await AppUser.opensKeel { user in
            let gone = try Position(contract: .stock("GOOG"), quantity: 100, averagePrice: 170, marketPrice: 175)
            try await user.store.addOrReplaceAlertRule(AlertRule(
                id: "gone", subject: .stockPosition(gone), condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(1_000)]),
                repeatRule: .onceADay, createdAt: user.store.clock.now
            ))
            try await user.click("Notifications, 3 unread, needs attention")
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            #expect(await user.nowSees(.named("Not watching: the GOOG position is closed", in: BellPopoverBodyView.self)), "\(user.describesWindow("GOOG"))")
            #expect(user.store.alertEngineState.rules.first { $0.id == "gone" }?.isEnabled == true)
        }
    }

    @Test("A74: an alert that could not be looked up says so in its line, whole and in both languages", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func alertNotLookedUp(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let words = Localizer(language: language == .english ? .english : .simplifiedChinese).string("alerts.status.notLookedUp")
            let rule = try AlertRule(
                id: "late", subject: .symbol(.stock("GOOG")), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(9_000)]),
                repeatRule: .everyTime, createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(rule)
            let now = user.store.clock.now
            user.store.alertWatch.notLookedUp = [.init(start: now.addingTimeInterval(-3_600), end: now, why: .closed, rules: [rule])]
            let missed = MissedAlertScanner.scanAwayGap(
                rules: [rule.copying(condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(200)]))],
                leftAt: now.addingTimeInterval(-3_600), backAt: now, oneMinuteBarsBySymbol: ["GOOG": [198.0, 199, 201].enumerated().map { index, close in
                    Bar(timestamp: now.addingTimeInterval(Double(index - 30) * 60), open: close, high: close, low: close, close: close, volume: 1, interval: .minute1)
                }]
            )
            let entry = try #require(missed.silentSummaryNotification)
            try await user.store.notificationStore.append(entry, of: .everyone, asOf: now)
            await user.store.refreshNotificationsAndUndoState()

            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let lead = Localizer(language: language == .english ? .english : .simplifiedChinese).string("notifications.missed.away.one")
                .replacing("{clauses}", with: "")
            #expect(await user.nowSees(.named(lead, in: BellPopoverBodyView.self)), "\(user.describesWindow("GOOG"))")
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            #expect(await user.nowSees(.named(words, in: BellPopoverBodyView.self)), "\(user.describesWindow("GOOG"))")
            let row = try #require(user.sight.views(of: AlertListRowView.self).compactMap { $0 as? AlertListRowView }.first { $0.row?.id == "late" })
            #expect(row.stateLabel.text.hasPrefix(words))
            #expect(row.stateLabel.height(forWidth: row.stateLabel.bounds.width) <= row.stateLabel.bounds.height + 0.5, "All its lines have room.")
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
    fileprivate func waitsForPrice(of contract: Contract) async -> Double? {
        _ = await waits { self.store.liveQuote(for: contract)?.last != nil }
        return store.liveQuote(for: contract)?.last
    }
}
