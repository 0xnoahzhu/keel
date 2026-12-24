import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// `G03`: a risk of a held option is told once, and a notice of macOS can be answered.
@Suite("Option risk and the buttons of notices")
@MainActor
struct OptionRiskTests {
    private typealias Support = WorkspaceTestSupport

    /// A store with a short NVDA call in it, silent stand-ins, and prices that the test says.
    @MainActor
    private struct Desk {
        let store: KeelStore
        let broker: SimulatedBroker
        let clock: TestClock
        let sound: SilentSoundOutput
        let notifier: SilentUserNotifier

        var risks: [StoredNotificationEntry] { store.notificationEntries.filter { $0.id.hasPrefix("risk-") } }
        var riskSounds: Int { sound.playedCues.filter { $0 == .optionRisk }.count }

        func call(expiry: String = "20270115", strike: Double = 195, quantity: Decimal = -2) throws -> Position {
            let contract = try Contract.option(underlying: "NVDA", expiry: expiry, strike: strike, right: .call)
            return try Position(
                id: "NVDA-C\(Int(strike))-\(expiry)", accountId: "DU0000000", contract: contract, quantity: quantity,
                averagePrice: 3, marketPrice: 2, previousClose: 2, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0, greeks: nil
            )
        }

        func hold(_ positions: [Position]) async {
            await broker.say([.positionsUpdated(accountId: "DU0000000", positions: positions)])
            await store.flushBrokerEvents()
        }

        /// NVDA moves to `price`, and stands there for two seconds.
        func nvda(at price: Double) async throws {
            await broker.setPriceOverride(price, for: try #require(store.equityOrIndexContract(forSymbol: "NVDA")))
            await store.stepSimulatedTick()
            try await secondsPass(2)
        }

        /// The risks are looked at once in a second: a price that comes within one is looked at when it is over.
        func secondsPass(_ count: Int) async throws {
            for _ in 0..<count {
                clock.advance(by: .seconds(1))
                await store.stepSimulatedTick()
            }
        }
    }

    private func withDesk(folder: URL? = nil, _ body: @MainActor (Desk) async throws -> Void) async throws {
        let clock = TestClock()
        // Quotes come only when a test asks for them.
        let broker = SimulatedBroker(clock: clock, tickInterval: .seconds(86_400))
        let (sound, notifier) = (SilentSoundOutput(), SilentUserNotifier())
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, rootDirectory: folder, initialPIN: folder == nil ? "123456" : nil,
            effects: .silent(sound: sound, notifier: notifier)
        )
        defer { if folder == nil { try? FileManager.default.removeItem(at: root) } }
        try await store.start()
        do {
            try await body(Desk(store: store, broker: broker, clock: clock, sound: sound, notifier: notifier))
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    @Test("PRF-alerts-9: a risk is told again with the bell of the next trading day, and not at midnight nor at a weekend")
    func notAtMidnight() async throws {
        try await withDesk { desk in
            desk.store.isAppInForeground = false
            await desk.hold([try desk.call()])
            try await desk.nvda(at: 187)
            #expect(desk.risks.count == 1 && desk.riskSounds == 1)
            let day = EasternWallTime(date: desk.clock.now).calendarDate, next = SessionSchedule.usEquities.nextTradingDay(after: day)
            func goes(to moment: Date) async throws {
                desk.clock.advance(by: .seconds(moment.timeIntervalSince(desk.clock.now)))
                try await desk.nvda(at: 187.1)
            }
            try await goes(to: day.addingCalendarDays(1).easternDate(hour: 0, minute: 1))
            #expect(desk.risks.count == 1 && desk.riskSounds == 1, "midnight")
            try await goes(to: next.easternDate(hour: 9, minute: 20))
            #expect(desk.risks.count == 1 && desk.riskSounds == 1, "before the bell")
            try await goes(to: next.easternDate(hour: 9, minute: 31))
            #expect(desk.riskSounds == 2, "the next trading day has begun")
        }
    }

    @Test("A short call that comes near the money is told once, and once more when it is urgent")
    func toldOnceAndOnceMore() async throws {
        try await withDesk { desk in
            let store = desk.store
            await store.markAllNotificationsRead()
            store.isAppInForeground = false
            let call = try desk.call()
            await desk.hold([call])
            #expect(desk.risks.isEmpty, "5.8% out of the money is no risk")

            try await desk.nvda(at: 187)
            let first = try #require(desk.risks.first)
            #expect(desk.risks.count == 1)
            #expect(first.item.title == "NVDA Jan 15 195 C may be assigned")
            #expect(!first.activeNeedsAction)
            #expect(desk.riskSounds == 1)
            #expect(store.notificationBadge.unreadCount == 1)
            #expect(!store.notificationBadge.isUrgent)

            try await desk.nvda(at: 192)
            #expect(desk.risks.count == 1, "the urgent one takes the place of the first")
            let urgent = try #require(desk.risks.first)
            #expect(urgent.activeNeedsAction)
            #expect(store.notificationBadge.isUrgent)
            #expect(desk.riskSounds == 2)
            #expect(desk.notifier.postedRequests.filter { $0.kind == .optionRisk }.count == 2)
            #expect(desk.notifier.postedRequests.last?.isTimeSensitive == true)
            #expect(urgent.item.facts.map(\.value) == ["Short 2 \u{00B7} NVDA Jan 15 195 C", "NVDA 192.00"])

            // Around the strike, and away and back again: nothing is said a second time.
            for price in [194.9, 195.1, 194.8, 196, 187, 193] {
                try await desk.nvda(at: price)
            }
            #expect(desk.riskSounds == 2)
            #expect(desk.risks.count == 1)
            #expect(desk.risks.first?.activeNeedsAction == true)

            // Far away the risk is over: the notice stays and wants nothing. When it comes back, it does again, without a sound.
            try await desk.nvda(at: 180)
            #expect(desk.risks.first?.activeNeedsAction == false)
            #expect(desk.risks.first?.item.title == urgent.item.title)
            #expect(!store.notificationBadge.isUrgent)
            try await desk.nvda(at: 194)
            #expect(desk.risks.first?.activeNeedsAction == true)
            #expect(desk.riskSounds == 2)

            // What the person has dealt with stays so.
            await store.setNotificationHandled(id: urgent.id, true)
            try await desk.nvda(at: 180)
            try await desk.nvda(at: 194)
            #expect(desk.risks.first?.isHandled == true)

            // A deleted one does not come back on the same day.
            await store.deleteNotification(id: urgent.id)
            try await desk.nvda(at: 193)
            #expect(desk.risks.isEmpty)
        }
    }

    @Test("The closed position leaves its notice behind, and the button of the notice opens the option chain")
    func closedPosition() async throws {
        try await withDesk { desk in
            await desk.hold([try desk.call()])
            try await desk.nvda(at: 192)
            let notice = try #require(desk.risks.first)
            let model = NotificationsViewModel(store: desk.store)
            #expect(await model.perform(.primary, on: notice.id) == .optionChain)
            #expect(desk.store.navigation.tradeSubView == .optionChain)
            #expect(desk.store.navigation.activeSymbol == "NVDA")

            await desk.hold([])
            try await desk.secondsPass(1)
            let left = try #require(desk.risks.first)
            #expect(!left.activeNeedsAction)
            #expect(left.item.body == notice.item.body)
        }
    }

    @Test("The sample day's own notice about the TSLA put is not doubled, and the concentration of a stock is no notification")
    func sampleDay() async throws {
        try await withDesk { desk in
            #expect(desk.store.positionRisks().contains { $0.kind == .concentration })
            #expect(desk.store.positionRisks().contains { $0.id == "as-TSLA-P340" && $0.isUrgent })
            try await desk.nvda(at: 185)
            try await desk.nvda(at: 186)
            #expect(desk.risks.isEmpty)
            #expect(desk.riskSounds == 0)
            #expect(desk.store.notificationEntries.first { $0.id == "n2" }?.activeNeedsAction == true)
        }
    }

    @Test("After a restart nothing is told again, and the next trade date tells anew")
    func restart() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-option-risk")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await withDesk(folder: folder) { desk in
            await desk.hold([try desk.call()])
            try await desk.nvda(at: 192)
            #expect(desk.riskSounds == 1)
        }
        try await withDesk(folder: folder) { desk in
            await desk.hold([try desk.call()])
            try await desk.nvda(at: 193)
            #expect(desk.riskSounds == 0)
            let first = try #require(desk.risks.first)
            #expect(desk.risks.count == 1)
            #expect(first.activeNeedsAction)

            desk.clock.setNow(TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 10, minute: 0))
            try await desk.nvda(at: 193)
            let ofCall = desk.risks.filter { $0.item.symbol == "NVDA" }
            #expect(ofCall.count == 2)
            #expect(ofCall.filter(\.activeNeedsAction).count == 1, "the notice of the new day stands for both")
            #expect(ofCall.first { $0.id == first.id }?.activeNeedsAction == false)
        }
    }

    @Test("A frozen price or a lost connection starts nothing and ends nothing")
    func frozenPrice() async throws {
        try await withDesk { desk in
            let store = desk.store
            let nvidia = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            @MainActor func say(_ price: Double, _ feed: MarketDataFeedKind) async throws {
                desk.clock.advance(by: .seconds(1))
                let old = try #require(store.liveQuotesByContractId[nvidia.id])
                await desk.broker.say([.quoteUpdated(contractId: nvidia.id, quote: old.said(price, feed))])
                await store.flushBrokerEvents()
            }
            await desk.hold([try desk.call()])
            try await say(192, .frozen)
            try await say(192, .delayedFrozen)
            #expect(desk.risks.isEmpty)
            try await say(192, .live)
            #expect(desk.risks.count == 1)
            try await say(170, .frozen)
            #expect(desk.risks.first?.activeNeedsAction == true)
            await store.setSimulatedConnection(up: false)
            desk.clock.advance(by: .seconds(5))
            #expect(desk.risks.first?.activeNeedsAction == true)
            #expect(desk.riskSounds == 1)
        }
    }

    @Test("The risks are looked at once in a second at the most, and the last price is not missed")
    func atMostOnceASecond() async throws {
        try await withDesk { desk in
            await desk.hold([try desk.call()])
            try await desk.nvda(at: 187)
            #expect(desk.risks.count == 1)
            // Two more prices come within one second.
            let nvidia = try #require(desk.store.equityOrIndexContract(forSymbol: "NVDA"))
            for price in [187.5, 193] {
                await desk.broker.setPriceOverride(price, for: nvidia)
                await desk.store.stepSimulatedTick()
            }
            #expect(desk.risks.first?.activeNeedsAction == false)
            try await desk.secondsPass(1)
            #expect(desk.risks.first?.activeNeedsAction == true)

            // When no price comes any more, the clock of the alerts looks.
            for price in [193.0, 180] {
                await desk.broker.setPriceOverride(price, for: nvidia)
                await desk.store.stepSimulatedTick()
            }
            #expect(desk.risks.first?.activeNeedsAction == true)
            desk.clock.advance(by: .seconds(5))
            await desk.store.alertClockTicked()
            #expect(desk.risks.first?.activeNeedsAction == false)
        }
    }

    @Test("An option near its strike on its last days has pin risk, and its expiry is told too")
    func pinAndExpiry() async throws {
        try await withDesk { desk in
            await desk.hold([try desk.call(expiry: "20261204", strike: 185)])
            try await desk.nvda(at: 185.2)
            #expect(Set(desk.risks.map(\.item.title)) == ["NVDA Dec 4 185 C has pin risk near 185", "NVDA Dec 4 185 C expires today"])
            #expect(desk.risks.count(where: \.activeNeedsAction) == 2)
        }
    }

    @Test("JOIN2-2: an option that stopped trading at 4:00 PM is not told again when the next trade date begins")
    func notToldAfterItsEnd() async throws {
        try await withDesk { desk in
            await desk.hold([try desk.call(expiry: "20261204", strike: 185)])
            desk.clock.setNow(TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 15, minute: 0))
            try await desk.nvda(at: 185.2)
            let (told, sounds) = (Set(desk.risks.map(\.id)), desk.riskSounds)
            #expect(told.count == 2 && sounds > 0)

            desk.clock.setNow(TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 20, minute: 10))
            await desk.store.alertClockTicked()
            try await desk.nvda(at: 185.3)
            #expect(Set(desk.risks.map(\.id)) == told && desk.riskSounds == sounds)
            #expect(desk.risks.allSatisfy { !$0.activeNeedsAction }, "nothing can be done about it any more")
        }
    }

    @Test("JOIN2-2: what was told on Thursday evening as `this week` is told on Friday as `today`")
    func toldAgainOnItsDay() async throws {
        try await withDesk { desk in
            await desk.hold([try desk.call(expiry: "20261211", strike: 195, quantity: 2)])
            desk.clock.setNow(TradeDate(year: 2026, month: 12, day: 10).easternDate(hour: 20, minute: 10))
            try await desk.nvda(at: 185)
            let evening = try #require(desk.risks.first)
            #expect(desk.risks.count == 1 && !evening.item.title.contains("today"), "\(evening.item.title)")

            desk.clock.setNow(TradeDate(year: 2026, month: 12, day: 11).easternDate(hour: 9, minute: 31))
            try await desk.nvda(at: 185)
            #expect(desk.risks.count == 2 && desk.risks.contains { $0.item.title.contains("expires today") })
        }
    }

    @Test("Each switch of Option Risk turns off its own way of telling", arguments: ["inKeel", "sound", "macOS", "allOfMacOS"])
    func switches(off: String) async throws {
        try await withDesk { desk in
            let store = desk.store
            store.isAppInForeground = false
            if off == "allOfMacOS" {
                try await store.changeSetting(.macOSNotifications(false))
            } else {
                let all = NotificationChannelFlags(inKeel: off != "inKeel", macOS: off != "macOS", sound: off != "sound")
                try await store.changeSetting(.channels(.optionRisk, all))
            }
            await desk.hold([try desk.call()])
            for price in [192.0, 193, 194] { try await desk.nvda(at: price) }
            // What needs action stays in Keel, whatever the switches say (`A107`).
            #expect(desk.risks.count == 1)
            #expect(desk.riskSounds == (off == "sound" ? 0 : 1))
            #expect(desk.notifier.postedRequests.filter { $0.kind == .optionRisk }.count == (off.hasSuffix("macOS") || off == "allOfMacOS" ? 0 : 1))
        }
    }

    @Test("In Chinese no word of it is English, locked it names nothing, and without positions it names the stock only")
    func words() async throws {
        try await withDesk { desk in
            let store = desk.store
            store.isAppInForeground = false
            try await store.changeSetting(.language(.simplifiedChinese))
            await desk.hold([try desk.call(expiry: "20261218")])
            try await desk.nvda(at: 192)
            #expect(desk.risks.count == 2)
            let engine = store.engineText
            for entry in desk.risks {
                Support.expectTranslated(engine.title(of: entry.item), from: entry.item.title, .simplifiedChinese)
                Support.expectTranslated(engine.body(of: entry.item), from: entry.item.body, .simplifiedChinese)
                Support.expectTranslated(engine.guidance(of: entry.item), from: entry.item.actionGuidance, .simplifiedChinese)
                // "Dec 18" is written as the 12th month and the 18th day.
                #expect(engine.title(of: entry.item).contains("12\u{6708}18\u{65E5}"))
                for fact in entry.item.facts where fact.label == "Position" {
                    #expect(!engine.fact(fact).value.contains("Short") && !engine.fact(fact).value.contains("Dec"))
                }
            }

            try await store.changeSetting(.hideBalances(true))
            await desk.hold([try desk.call(strike: 200)])
            try await desk.nvda(at: 198)
            let hidden = try #require(desk.notifier.postedRequests.last)
            #expect(hidden.title.contains("NVDA") && !hidden.title.contains("200") && !hidden.body.contains { $0.isNumber })
            #expect(Support.isReadable(hidden.title) && hidden.title.contains("\u{671F}\u{6743}"), "it says: option")

            #expect(await store.lockWorkspace())
            await desk.hold([try desk.call(strike: 205)])
            try await desk.nvda(at: 204)
            let locked = try #require(desk.notifier.postedRequests.last)
            #expect(locked.id != hidden.id)
            #expect(!(locked.title + locked.body).contains("NVDA") && !(locked.title + locked.body).contains { $0.isNumber })
        }
    }

    // MARK: - Buttons

    private func sound(_ repeatRule: AlertRepeatRule, on desk: Desk) async throws -> SystemNotificationRequest {
        let store = desk.store
        store.isAppInForeground = false
        let nvda = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" }).subject
        try await store.addOrReplaceAlertRule(AlertRule(
            id: "mine", subject: nvda, condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(188)]),
            repeatRule: repeatRule, createdAt: store.clock.now
        ))
        try await desk.nvda(at: 188.5)
        return try #require(desk.notifier.postedRequests.last { $0.id.hasPrefix("mine:") })
    }

    @Test("The notice of an alert has the two buttons of its rule, and a set of that name is registered in the language of now")
    func buttonsOfEachRule() async throws {
        let expected: [AlertRepeatRule: [AlertPostFireAction]] = [
            .onlyOnce: [.watchAgain, .moveLevel], .onceADay: [.turnOff, .moveLevel], .everyTime: [.notAgainToday, .turnOff]
        ]
        for rule in AlertRepeatRule.allCases {
            try await withDesk { desk in
                let request = try await sound(rule, on: desk)
                #expect(request.actions == expected[rule])
                let set = try #require(desk.notifier.offeredButtonSets.first { $0.id == NoticeButtonSet.id(for: request.actions) })
                #expect(set.buttons.map(\.title) == request.actions.map(\.label))
                try await desk.store.changeSetting(.language(.simplifiedChinese))
                let chinese = try #require(desk.notifier.offeredButtonSets.first { $0.id == set.id })
                #expect(chinese.buttons.map(\.action) == request.actions)
                #expect(zip(chinese.buttons, set.buttons).allSatisfy { $0.title != $1.title })
            }
        }
    }

    @Test("While Keel is locked a notice has no buttons, and an alert without a level cannot be moved")
    func withoutButtons() async throws {
        try await withDesk { desk in
            #expect(await desk.store.lockWorkspace())
            let request = try await sound(.everyTime, on: desk)
            #expect(request.actions.isEmpty)
            #expect(!request.title.contains("NVDA"))
        }
        #expect(NoticeButtonSet.all(in: .english).allSatisfy { (1...2).contains($0.buttons.count) })
    }

    @Test("A press does what the button in the bell does; a gone alert and a locked Keel take none")
    func presses() async throws {
        try await withDesk { desk in
            let store = desk.store
            let model = NotificationsViewModel(store: store)
            @MainActor func rule() -> AlertRule? { store.alertEngineState.rules.first { $0.id == "mine" } }
            let notice = try await sound(.onlyOnce, on: desk).inAppNotificationId
            #expect(rule()?.isEnabled == false)
            await model.press(.watchAgain, inNotice: notice)
            #expect(rule()?.isEnabled == true)
            await model.press(.notAgainToday, inNotice: notice)
            #expect(rule()?.isQuietForToday(on: SessionSchedule.usEquities.tradeDate(at: store.clock.now)) == true)

            #expect(await store.lockWorkspace())
            await model.press(.turnOff, inNotice: notice)
            #expect(rule()?.isEnabled == true)
            _ = await store.enterLockPINText("123456")
            await model.press(.turnOff, inNotice: notice)
            #expect(rule()?.isEnabled == false)

            await model.press(.moveLevel, inNotice: notice)
            #expect(model.levelEditor?.ruleId == "mine")
            #expect(model.isPopoverOpen && model.tab == .alerts)
            #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "NVDA")

            try await store.deleteAlert(id: "mine")
            let before = store.alertEngineState.rules
            #expect(!model.hasAlert(ofNotice: notice))
            await model.press(.watchAgain, inNotice: notice)
            #expect(store.alertEngineState.rules == before)
        }
    }

    @Test("The same contract in two accounts: each has its own notice, neither is told twice, and the badge counts the account on show")
    func twoAccounts() async throws {
        try await withDesk { desk in
            let store = desk.store
            let (paper, live) = (CanonicalMarket.accountId, CanonicalMarket.liveAccountId)
            @MainActor func holds(in account: AccountNumber) async throws {
                let call = try desk.call()
                let held = try Position(
                    id: "\(call.id)-\(account.mode)", accountId: account, contract: call.contract, quantity: -2, averagePrice: 3, marketPrice: 2,
                    previousClose: 2, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0, greeks: nil
                )
                await desk.broker.say([.positionsUpdated(accountId: account, positions: store.livePositions + [held])])
                await store.flushBrokerEvents()
            }
            try await holds(in: paper)
            try await desk.nvda(at: 192)
            #expect(desk.risks.count == 1 && desk.risks.first?.owner == .account(paper) && desk.riskSounds == 1)
            #expect(store.notificationBadge.isUrgent)

            await store.gatewaySignsIn(to: [paper, live])
            await store.changeAccount(to: live)
            await store.flushBrokerEvents()
            #expect(desk.risks.isEmpty && !store.notificationBadge.isUrgent)
            try await holds(in: live)
            try await desk.secondsPass(2)
            #expect(desk.risks.count == 1 && desk.risks.first?.owner == .account(live) && desk.riskSounds == 2)

            await store.changeAccount(to: paper)
            await store.flushBrokerEvents()
            try await holds(in: paper)
            try await desk.secondsPass(2)
            #expect(desk.risks.count == 1 && desk.risks.first?.owner == .account(paper))
            #expect(desk.risks.first?.activeNeedsAction == true && desk.riskSounds == 2)
        }
    }

    @Test("What macOS answers is a click, one of the buttons, or nothing")
    func answers() {
        func answer(_ action: String, isClick: Bool = false) -> NoticeAnswer? {
            NoticeAnswer(actionIdentifier: action, isClick: isClick, notificationIdentifier: "mine:20261204", userInfo: [:])
        }
        #expect(answer("any", isClick: true) == .open(noticeId: "alert-mine-20261204"))
        for action in AlertPostFireAction.allCases {
            #expect(answer(action.rawValue) == .press(action, noticeId: "alert-mine-20261204"))
        }
        #expect(answer("com.apple.UNNotificationDismissActionIdentifier") == nil)
    }

    // MARK: - Replay and Option Alerts

    @Test("In a replay of the morning the bell and the sidebar count what had arrived by then; the Dock counts what is there now")
    func badgesInAReplay() async throws {
        try await withDesk { desk in
            let store = desk.store
            let model = NotificationsViewModel(store: store)
            let now = store.notificationBadge
            #expect(store.shownNotificationBadge == now)
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 600))
            let arrived = store.notificationEntries.filter { $0.item.timestamp <= store.replayEngine.moment.timestamp }
            #expect(arrived.count < store.notificationEntries.count)
            #expect(store.shownNotificationBadge.unreadCount == arrived.filter(\.item.isUnread).count)
            #expect(store.toolbarStatus.notificationBadge == store.shownNotificationBadge)
            #expect(store.shownNotificationBadge.unreadCount < now.unreadCount)
            #expect(arrived.contains { $0.id == "n1" } && !arrived.contains { $0.id == "n2" })
            #expect(model.bell.countText == store.shownNotificationBadge.badgeText)
            #expect(model.bell.accessibilityLabel == store.accessibilityLabels.notificationsBellLabel(badge: store.shownNotificationBadge))
            #expect(desk.notifier.currentBadgeCount == now.unreadCount)
            #expect(store.returnToLive())
            #expect(store.shownNotificationBadge == now)
        }
    }

    @Test("An alert on an option names its contract in Chinese: in the window, the list, the bell and the notice; stored it is English")
    func optionAlertInChinese() async throws {
        try await withDesk { desk in
            let store = desk.store
            store.isAppInForeground = false
            try await store.changeSetting(.language(.simplifiedChinese))
            let put = try #require(store.livePositions.first { $0.contract.kind == .option })
            let window = try #require(AlertWindowViewModel(request: .option(contractId: put.contract.id), store: store))
            defer { window.close() }
            for kind in AlertKindId.allCases where kind.watchesOptionContract {
                guard window.chooseKind(kind) else { continue }
                let said = window.sentenceText
                #expect(!said.contains("Dec") && said.contains("12\u{6708}18\u{65E5}"), "\(kind): \(said)")
            }

            let rule = try AlertRule(
                id: "mine", subject: .option(contract: put.contract, position: put),
                condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(12)]),
                repeatRule: .onceADay, createdAt: store.clock.now
            )
            try await store.addOrReplaceAlertRule(rule)
            #expect(rule.summaryText.contains("TSLA Dec 18 340 P"))
            let model = NotificationsViewModel(store: store)
            let listed = try #require(model.alertRows.first { $0.id == "mine" })
            #expect(listed.sentence.contains("TSLA 12\u{6708}18\u{65E5} 340 \u{770B}\u{8DCC}"), "\(listed.sentence)")

            desk.clock.advance(by: .seconds(2))
            await desk.broker.setPriceOverride(14, for: put.contract)
            await store.stepSimulatedTick()
            let told = try #require(desk.notifier.postedRequests.last { $0.id.hasPrefix("mine:") })
            #expect(told.title.contains("TSLA 12\u{6708}18\u{65E5} 340 \u{770B}\u{8DCC}"), "\(told.title)")
            let kept = try #require(store.notificationEntries.first { $0.id == told.inAppNotificationId })
            #expect(kept.item.title.contains("TSLA Dec 18 340 P"))
            #expect(store.engineText.title(of: kept.item) == told.title)
        }
    }
}

private extension Quote {
    /// The same quote at another price, from another feed.
    func said(_ price: Double, _ feed: MarketDataFeedKind) -> Quote {
        Quote(symbol: symbol, last: price, bid: price - 0.01, ask: price + 0.01, previousClose: previousClose, feedKind: feed)
    }
}
