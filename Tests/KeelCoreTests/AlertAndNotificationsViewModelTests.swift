import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// What the tests of the alert window, the notifications, the settings, and the lock screen share.
enum WorkspaceTestSupport {
    static let translations: [AppLanguageChoice] = [.simplifiedChinese]

    /// Runs `body` with a started store at the canonical moment, Friday, December 4, 1:52 PM ET.
    @MainActor
    static func withStore(
        clock: TestClock = TestClock(),
        broker: SimulatedBroker? = nil,
        initialPIN: String? = "123456",
        effects: SystemEffects = .silent(),
        _ body: @MainActor (KeelStore) async throws -> Void
    ) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialPIN: initialPIN, effects: effects
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        do {
            try await body(store)
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    /// A text that a person can read: no key of the catalogs, no slot that was left open, nothing empty.
    static func isReadable(_ text: String) -> Bool {
        !text.isEmpty
            && !text.contains(where: { $0 == "{" || $0 == "}" })
            && !(text.contains(".") && keyAreas.contains { area in
                text.range(of: area).map { text[$0.upperBound...].first?.isLowercase == true } ?? false
            })
    }

    private static let keyAreas = [
        "alertwin.", "alerts.", "notifications.", "settings.", "lock.", "shortcuts.", "about.", "phrase.", "a11y.", "menu.",
        "page.", "session.", "palette."
    ]

    /// `translation` says what `english` says, in the user's language: other words, the same numbers, nothing left over.
    static func expectTranslated(
        _ translation: String,
        from english: String,
        _ language: AppLanguageChoice,
        except typed: String = "",
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let shown = typed.isEmpty ? translation : translation.replacingOccurrences(of: typed, with: "")
        // One plain check for each text: there are tens of thousands.
        if translation == english || !isReadable(translation) || !leftInEnglish(shown, from: english, language).isEmpty {
            Issue.record("\(language): \(english) \u{2192} \(translation)", sourceLocation: sourceLocation)
        }
    }

    /// English words of `english` that are still in its translation, apart from names and terms.
    private static func leftInEnglish(
        _ translation: String,
        from english: String,
        _ language: AppLanguageChoice
    ) -> Set<String> {
        func words(_ text: String) -> Set<String> {
            Set(text.split { !$0.isASCII || !$0.isLetter }.map { $0.lowercased() }.filter { $0.count > 2 })
        }
        return words(translation).intersection(words(english))
            .subtracting(namesAndTerms)
    }

    private static let namesAndTerms: Set<String> = [
        "nvda", "tsla", "aapl", "dec", "rsi", "macd", "kdj", "ema", "bollinger", "delta", "strike", "stop", "bid", "ask", "mid",
        "briefing", "com", "analyst", "actions", "dow", "jones", "keel", "ibkr", "gateway", "nasdaq", "arca", "spy", "usd",
        "spx", "ndx", "rut", "vix", "command", "macos", "mac", "tws", "mobile", "flex", "query", "xml", "csv", "api", "opra", "touch",
        "pin", "early", "delete", "app", "iex", "nyse", "bats", "bex", "pfe", "utc", "github"
    ]
}

private typealias Support = WorkspaceTestSupport

@Suite("KeelCore T19 — New Alert Window, Alert Texts, Bell, and Notifications")
@MainActor
struct AlertAndNotificationsViewModelTests {

    private func key(_ key: ShortcutKey, _ modifiers: KeyModifiers = [], editing: Bool = false) -> KeyInputEvent {
        KeyInputEvent(key: key, modifiers: modifiers, isEditingText: editing)
    }

    private func contract(_ symbol: String, in store: KeelStore) throws -> Contract {
        try #require(store.equityOrIndexContract(forSymbol: symbol))
    }

    // MARK: - New Alert Window

    @Test("New Alert opens on the stock with the defaults of Settings, and an index opens nothing")
    func newAlertOpensWithDefaults() async throws {
        try await Support.withStore { store in
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            #expect(window.title == "New Alert")
            #expect(window.saveTitle == "Add Alert")
            #expect(window.kind == .risesAbove)
            #expect(window.sentenceText == "NVDA rises above 190.00")
            #expect(window.nowText == "now 184.35, 3.1% away")
            #expect(window.lastPriceText == "184.35")
            #expect(window.repeatRule == .onlyOnce)
            #expect(window.hoursTitle == "Pre-market to After-hours")
            #expect(window.kindRows.map(\.title) == ["Price", "Today", "Fast Move", "Volume", "Indicators", "Events"])
            #expect(window.saveTooltip == "NVDA rises above 190.00 (Return)")

            // The stock, the position in it, the option positions, and the account.
            let titles = window.subjectMenu.compactMap { entry -> String? in
                if case .choice(_, let title, _) = entry { return title }
                return nil
            }
            #expect(titles.first == "NVDA")
            #expect(titles.contains("My NVDA Position"))
            #expect(titles.contains("TSLA Dec 18 340 P"))
            #expect(titles.last == "My Account")

            // What the window is about travels as the argument of its sheet.
            let requests: [AlertWindowRequest] = [
                .symbol("BRK B"), .position(id: "NVDA"), .option(contractId: "TSLA:20261218:P:340"), .account, .edit(ruleId: "a1")
            ]
            #expect(requests.map { AlertWindowRequest(argument: $0.argument) } == requests)
            await store.selectSymbol("TSLA", page: .trade, tradeSubView: .chart)
            _ = await store.dispatchCommand(.alert)
            #expect(store.overlays.sheet?.argument.map(AlertWindowRequest.init(argument:)) == .symbol("TSLA"))

            #expect(AlertWindowViewModel(request: .symbol("SPX"), store: store) == nil)
            var allowing = store.settings.alertConfiguration
            allowing.allowIndexAlerts = true
            allowing.defaultRepeatRule = .everyTime
            try await store.changeSetting(.alerts(allowing))
            let index = try #require(AlertWindowViewModel(request: .symbol("SPX"), store: store))
            #expect(index.repeatRule == .everyTime)
        }
    }

    @Test("Arrows walk the kinds, 1 2 3 choose Repeat, and Tab goes into the sentence")
    func alertWindowKeys() async throws {
        try await Support.withStore { store in
            let window = try #require(AlertWindowViewModel(request: .position(id: "NVDA"), store: store))
            let start = window.kind
            #expect(window.handleKey(key(.arrowLeft)) == .handled)
            #expect(window.kind == start, "Left at the first kind stays there")

            let ordered = window.kindRows.flatMap { $0.cells.flatMap(\.self) }.filter(\.isEnabled).map(\.id)
            for expected in ordered.dropFirst() {
                #expect(window.handleKey(key(.arrowRight)) == .handled)
                #expect(window.kind == expected)
            }
            #expect(window.handleKey(key(.arrowRight)) == .handled)
            #expect(window.kind == ordered.last)

            // Down goes to the next group at the same place, or to its last kind when it is shorter.
            _ = window.chooseKind(.askFallsBelow)
            #expect(window.handleKey(key(.arrowDown)) == .handled)
            #expect(window.kind == .breaksTodayLow)
            #expect(window.handleKey(key(.arrowUp)) == .handled)
            #expect(window.kind == .askFallsBelow)

            #expect(window.handleKey(key(.digit(2))) == .handled)
            #expect(window.repeatRule == .onceADay)
            #expect(window.repeatButtons.first(where: \.isSelected)?.title == "Once a Day")
            #expect(window.handleKey(key(.digit(3))) == .handled)
            #expect(window.repeatRule == .everyTime)
            #expect(window.repeatHint.hasSuffix("sounds at most once every 5 minutes."))
            #expect(window.handleKey(key(.digit(4))) == .ignored)
            // While a number is typed, digits and arrows belong to the field.
            #expect(window.handleKey(key(.digit(1), editing: true)) == .ignored)
            #expect(window.handleKey(key(.arrowRight, editing: true)) == .ignored)
            #expect(window.repeatRule == .everyTime)

            #expect(window.handleKey(key(.space)) == .handled)
            #expect(window.handleKey(key(.tab)) == .focus(.value))
            #expect(window.handleKey(key(.return)) == .save)
            #expect(window.handleKey(key(.return, editing: true)) == .save)
        }
    }

    @Test("A kind that cannot be watched is dimmed with its reason, and the arrows pass over it")
    func dimmedKinds() async throws {
        try await Support.withStore { store in
            // AMD is held without a stop at IB.
            let held = try #require(store.livePositions.first {
                $0.contract.kind == .stock && store.workingStopPrice(forSymbol: $0.contract.symbol, position: $0) == nil
            })
            let window = try #require(AlertWindowViewModel(request: .position(id: held.id), store: store))
            let buttons = window.kindRows.flatMap { $0.cells.flatMap(\.self) }
            let stop = try #require(buttons.first { $0.id == .nearMyStop })
            #expect(!stop.isEnabled)
            #expect(stop.title == "Near My Stop")
            #expect(stop.offReason == "No working stop order on \(held.contract.symbol).")
            #expect(!window.chooseKind(.nearMyStop))

            let place = try #require(buttons.firstIndex { $0.id == .nearMyStop })
            #expect(window.chooseKind(buttons[place - 1].id))
            _ = window.handleKey(key(.arrowRight))
            #expect(window.kind == buttons[place + 1].id)
            _ = window.handleKey(key(.arrowLeft))
            #expect(window.kind == buttons[place - 1].id)

            let nvda = try #require(AlertWindowViewModel(request: .position(id: "NVDA"), store: store))
            #expect(nvda.chooseKind(.nearMyStop))
            #expect(nvda.sentenceText == "NVDA comes within 1.0% of my stop 172.00")
        }
    }

    @Test("Numbers of the sentence are typed and stepped in place; an unreadable one is marked and Return refuses it")
    func inlineNumbers() async throws {
        try await Support.withStore { store in
            store.openAlertWindow(.symbol("NVDA"))
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.focusedField = .value
            window.typeText("abc", in: .value)
            guard case .number(let field)? = window.sentence.last else {
                Issue.record("the sentence ends with its number")
                return
            }
            #expect(field.text == "abc")
            #expect(!field.isValid)
            #expect(field.tooltip == "Type a number from 0.01")
            #expect(!window.canSave)
            let rules = store.alertEngineState.rules.count
            #expect(await window.save() == false)
            #expect(store.alertEngineState.rules.count == rules)
            #expect(store.overlays.sheet?.id == "alertwin")
            window.endEditing(.value)
            #expect(!window.canSave, "a text that is not a number stays marked")

            window.typeText("191.5", in: .value)
            #expect(window.canSave)
            #expect(window.sentenceText == "NVDA rises above 191.5")
            window.endEditing(.value)
            #expect(window.sentenceText == "NVDA rises above 191.50")

            #expect(window.handleKey(key(.arrowUp, editing: true)) == .handled)
            #expect(window.sentenceText == "NVDA rises above 191.55")
            // Shift steps ten times as far, to the next round value of that step.
            #expect(window.handleKey(key(.arrowDown, .shift, editing: true)) == .handled)
            #expect(window.sentenceText == "NVDA rises above 191.00")

            // A kind keeps the number typed into it while the window is open.
            _ = window.chooseKind(.fallsBelow)
            #expect(window.sentenceText == "NVDA falls below 180.00")
            _ = window.chooseKind(.risesAbove)
            #expect(window.sentenceText == "NVDA rises above 191.00")

            // Turning RSI around takes the other level.
            _ = window.chooseKind(.rsi)
            #expect(window.sentenceText == "NVDA RSI 14 on 1-hour bars rises above 70")
            window.chooseOption("down", for: .direction)
            #expect(window.sentenceText == "NVDA RSI 14 on 1-hour bars falls below 30")
            window.typeText("99", in: .value)
            #expect(!window.canSave, "RSI goes from 5 to 95")
        }
    }

    @Test("The preview counts the last five trading days as ALERTS2.md does, for each Repeat rule")
    func previewCounts() async throws {
        try await Support.withStore { store in
            let window = try #require(AlertWindowViewModel(request: .position(id: "NVDA"), store: store))
            #expect(window.preview.placeholder == "Waiting for IB history\u{2026}")
            #expect(window.preview.countText.isEmpty)
            await window.loadHistory()
            #expect(window.preview.placeholder == nil)
            #expect(window.preview.dateRangeText == "Mon, Nov 30 \u{2013} Fri, Dec 4")
            #expect(window.preview.barsCaption == "1-hour bars \u{00B7} Pre-market to After-hours")

            let expected: [(AlertKindId, [Int])] = [
                (.risesAbove, [0, 0, 0]), (.fallsBelow, [1, 4, 50]), (.entersRange, [1, 5, 83]),
                (.upMoreThanPct, [0, 0, 0]), (.breaksTodayHigh, [1, 5, 36]), (.breaksTodayLow, [1, 4, 12]),
                (.crossesPreviousClose, [1, 5, 77]), (.fastRise, [1, 3, 4]), (.fastFall, [1, 1, 1]),
                (.pullbackFromHigh, [1, 4, 17]), (.bounceFromLow, [1, 5, 9]),
                (.volumeAbove, [1, 2, 2]), (.usualFiveMinVolume, [0, 0, 0]), (.turnoverAbove, [1, 2, 2]),
                (.movingAverage, [1, 5, 33]), (.macd, [1, 3, 3]), (.bollinger, [1, 5, 8]), (.kdj, [1, 5, 6]),
                (.positionPnLAbove, [0, 0, 0]), (.positionPnLBelow, [1, 4, 56]), (.nearMyStop, [0, 0, 0]),
                (.losesMoreThanToday, [0, 0, 0])
            ]
            for (kind, counts) in expected {
                #expect(window.chooseKind(kind))
                let words = counts.map { $0 == 1 ? "1 time" : "\($0) times" }
                #expect(window.repeatButtons.map(\.countText) == words, "\(kind)")
            }

            #expect(window.chooseKind(.fallsBelow))
            let once = window.preview
            #expect(once.countText == "Last 5 trading days: 1 time")
            #expect(once.soundedText == "Would have sounded Nov 30 11:30 AM")
            #expect(once.dots.filter(\.isFilled).count == 1)
            #expect(once.dots.first?.isFilled == true)
            #expect(once.dots.last?.tooltip.hasSuffix(": true, but the Repeat rule keeps it quiet") == true)
            #expect(once.level?.text == "180.00")
            #expect(once.lastPrice?.text == "184.35")
            let frame = try #require(once.frame)
            #expect(frame.xTicks.map(\.label) == ["Dec 1", "Dec 2", "Dec 3", "Dec 4"])
            #expect(!once.priceTicks.map(\.label).contains("180.00"), "the level's tag covers this label")
            #expect(once.priceTicks.count < frame.yTicks.count)

            window.chooseRepeat(.onceADay)
            #expect(window.preview.countText == "Last 5 trading days: 4 times")
            #expect(window.preview.dots.filter(\.isFilled).count == 4)
            window.chooseRepeat(.everyTime)
            let every = window.preview
            #expect(every.dots.filter(\.isFilled).count == 50)
            #expect(every.soundedText.hasSuffix(" and 44 more"))

            // A number that is typed changes the count at once, and so do the hours.
            window.typeText("184", in: .value)
            #expect(window.preview.countText != every.countText)
            window.typeText("180", in: .value)
            window.chooseHours(.regularOnly)
            #expect(window.preview.countText != every.countText)
            #expect(window.preview.barsCaption == "1-hour bars \u{00B7} Regular Hours Only")

            #expect(window.chooseKind(.risesAbove))
            #expect(window.preview.soundedText == "It would not have sounded.")
        }
    }

    @Test("Bands, averages, and indicator panes are drawn, and a kind without history says why it has no count")
    func previewParts() async throws {
        try await Support.withStore { store in
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            await window.loadHistory()
            _ = window.chooseKind(.entersRange)
            let zone = try #require(window.preview.zone)
            #expect(zone.height > 0)
            #expect(window.preview.level == nil)

            _ = window.chooseKind(.movingAverage)
            #expect(window.preview.overlay.flatMap(\.self).count > 40)
            #expect(window.preview.pane == nil)
            _ = window.chooseKind(.macd)
            #expect(window.preview.pane?.lines.count == 2)
            _ = window.chooseKind(.rsi)
            let pane = try #require(window.preview.pane)
            #expect(pane.references.map(\.text).contains("70"))
            #expect(pane.lines.flatMap(\.self).flatMap(\.self).allSatisfy { (0...74).contains($0.y) })

            for (kind, reason) in [
                (AlertKindId.bidRisesAbove, "No count: the preview has trade prices only."),
                (.askSizeAbove, "No count: bars carry no sizes. Keel watches IB\u{2019}s live bid and ask size."),
                (.haltedOrResumed, "No count: bars do not show halts. Keel watches what IBKR says about halts."),
                (.reminderAtTime, "No count: a time comes once a day.")
            ] {
                _ = window.chooseKind(kind)
                #expect(window.preview.countText == "No count")
                #expect(window.preview.soundedText == reason)
                #expect(window.repeatButtons.allSatisfy { $0.countText == nil })
                #expect(window.preview.dots.isEmpty)
            }

            // The account has no chart and no hours.
            await window.chooseSubject(.account)
            #expect(window.kind == .accountDayPnLAbove)
            #expect(window.subjectDetail == "Net liquidation $248,840 \u{00B7} today +$5,640")
            #expect(window.preview.frame == nil)
            #expect(window.preview.placeholder?.hasPrefix("Account kinds have no chart") == true)
            #expect(!window.canChooseHours)
            #expect(window.hoursDetail == "Any time Keel is open")

            // The option position is counted on its stock.
            let put = try #require(store.livePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" })
            await window.chooseSubject(.option(contractId: put.contract.id))
            #expect(window.kind == .stockNearStrike)
            #expect(window.sentenceText == "TSLA comes within 1.0% of the 340 strike")
            #expect(window.repeatButtons.map(\.countText) == ["1 time", "4 times", "13 times"])
        }
    }

    @Test("Adding, changing, and deleting an alert each leave a note, and Undo puts back what was there")
    func savingWithUndo() async throws {
        try await Support.withStore { store in
            let before = store.alertEngineState.rules
            store.openAlertWindow(.symbol("NVDA"))
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.typeText("192", in: .value)
            window.chooseRepeat(.onceADay)
            window.setNote("Take-profit line")
            #expect(await window.save())
            #expect(store.overlays.sheet == nil)
            let added = try #require(store.alertEngineState.rules.last)
            #expect(added.summaryText == "NVDA rises above 192.00")
            #expect(added.repeatRule == .onceADay)
            #expect(added.note == "Take-profit line")
            #expect(added.chartLevelPrice == 192)

            let note = try #require(store.undoSnapshot.note(for: .alerts))
            #expect(note.text == "Alert added: NVDA rises above 192.00.")
            #expect(note.canUndo)
            #expect(await store.performUndo(entryId: note.undoEntryId))
            #expect(store.alertEngineState.rules == before)
            #expect(await store.performRedo())
            #expect(store.alertEngineState.rules.map(\.id) == before.map(\.id) + [added.id])
            #expect(store.alertEngineState.rules.last?.summaryText == added.summaryText)
            #expect(store.alertEngineState.rules.last?.note == "Take-profit line")

            // Editing the same alert: another level is a new condition, another note is not.
            let editor = try #require(AlertWindowViewModel(request: .edit(ruleId: added.id), store: store))
            #expect(editor.title == "Edit Alert")
            #expect(editor.saveTitle == "Save Alert")
            #expect(editor.note == "Take-profit line")
            #expect(editor.sentenceText == "NVDA rises above 192.00")
            editor.typeText("195.25", in: .value)
            #expect(await editor.save())
            #expect(store.alertEngineState.rules.count == before.count + 1)
            #expect(store.alertEngineState.rules.last?.summaryText == "NVDA rises above 195.25")
            #expect(store.undoSnapshot.note(for: .alerts)?.text == "Alert changed: NVDA rises above 195.25.")

            try await store.deleteAlert(id: before[0].id)
            #expect(!store.alertEngineState.rules.contains { $0.id == before[0].id })
            #expect(await store.performUndo())
            #expect(store.alertEngineState.rules.map(\.id) == before.map(\.id) + [added.id], "back at its place")
        }
    }

    // MARK: - Texts

    /// Adds one alert of each of the 44 kinds through the window, and hands each to `check`.
    @discardableResult
    private func addOneAlertOfEveryKind(
        to store: KeelStore,
        _ check: @MainActor (AlertWindowViewModel, AlertRule) async throws -> Void = { _, _ in }
    ) async throws -> [AlertRule] {
        let put = try #require(store.livePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" })
        let requests: [AlertWindowRequest] = [.position(id: "NVDA"), .option(contractId: put.contract.id), .account]
        var rules: [AlertRule] = []
        for request in requests {
            let window = try #require(AlertWindowViewModel(request: request, store: store))
            await window.loadHistory()
            for kind in window.kindRows.flatMap({ $0.cells.flatMap(\.self) }).filter(\.isEnabled).map(\.id)
            where !rules.contains(where: { $0.condition.kind == kind }) {
                #expect(window.chooseKind(kind))
                #expect(await window.save())
                let rule = try #require(store.alertEngineState.rules.last)
                rules.append(rule)
                try await check(window, rule)
            }
        }
        #expect(Set(rules.map(\.condition.kind)) == Set(AlertKindId.allCases))
        return rules
    }

    @Test("The sentence of every kind reads in all seven languages with the same numbers, in the window and in the lists")
    func everyKindInEveryLanguage() async throws {
        try await Support.withStore { store in
            try await addOneAlertOfEveryKind(to: store) { window, rule in
                let kind = rule.condition.kind
                @MainActor func title() -> String {
                    window.kindRows.flatMap { $0.cells.flatMap(\.self) }.first { $0.id == kind }?.title ?? ""
                }
                let fields = Self.fieldTexts(window.sentence)
                let plain = window.sentenceText
                let now = window.nowText
                let english = title()
                let numbers = Self.numbers(in: rule.summaryText)
                let note = try #require(store.undoSnapshot.note(for: .alerts)).text
                #expect(note == "Alert added: \(rule.summaryText).")

                for language in Support.translations {
                    try await store.changeSetting(.language(language))
                    let engine = store.engineText
                    let said = engine.alertSentence(rule)
                    Support.expectTranslated(said, from: rule.summaryText, language)
                    #expect(engine.note(note).contains(said), "\(kind) \(language): \(engine.note(note))")
                    // Without the rule at hand (a deleted alert), the sentence alone is enough.
                    #expect(engine.alertSentence(rule.summaryText) == said, "\(kind) \(language)")

                    #expect(Self.fieldTexts(window.sentence) == fields, "\(kind) \(language): the same fields")
                    Support.expectTranslated(window.sentenceText, from: plain, language)
                    // "Dec 18" is the 18th day of the 12th month: Chinese writes the month as a number (G03).
                    let month = rule.summaryText.contains("Dec 18") ? ["12"] : []
                    #expect(Self.numbers(in: said) == (numbers + month).sorted(), "\(kind) \(language): \(said)")
                    if now.first?.isLowercase == true {
                        Support.expectTranslated(window.nowText, from: now, language)
                    }
                    #expect(Support.isReadable(title()))
                    #expect(AlertTexts.untranslatedKinds.contains(kind) || title() != english, "\(kind) \(language): \(title())")
                    #expect(Support.isReadable(window.preview.soundedText + window.repeatHint + window.hoursTitle))
                }
                try await store.changeSetting(.language(.english))
            }
        }
    }

    @Test("Every state line of the alert engine reads in the six other languages")
    func everyStateLine() async throws {
        try await Support.withStore { store in
            var rules = try await addOneAlertOfEveryKind(to: store)
            // QCOM's options trade from 9:30 AM to 4:00 PM only.
            let regularOnly = try CanonicalMarket.optionContract(underlying: "QCOM", expiry: "20261218", strike: 180, right: .call)
            rules.append(try AlertRule(
                id: "qcom",
                subject: .option(contract: regularOnly, position: nil),
                condition: try #require(rules.first { $0.condition.kind == .optionPriceAbove }).condition
            ))
            // An unreadable reminder choice from a newer version reports "Cannot be read" (A162).
            rules.append(try AlertRule(
                id: "unreadable-reminder",
                subject: try .stock("NVDA"),
                condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t9999")])
            ))
            await store.feedAlertsWithBars()
            let now = store.clock.now
            let saturday = now.addingTimeInterval(24 * 3_600)
            let evening = now.addingTimeInterval(4 * 3_600)
            let snapshots = [
                snapshot(of: store), snapshot(of: store, at: saturday), snapshot(of: store, at: evening),
                snapshot(of: store, isConnected: false), snapshot(of: store, hasNews: false),
                snapshot(of: store, unwatched: Set(rules.map(\.id))), snapshot(of: store, hasPositions: false),
                snapshot(of: store, hasOrders: false),
                snapshot(of: store) { Self.quote($0, feed: .delayed) },
                snapshot(of: store) { Self.quote($0, times: 1.2) }, snapshot(of: store) { Self.quote($0, times: 0.8) }
            ]
            // The last three are written by the store (`AlertsNotLookedUpTests`, `AlertsNotWatchedTests`).
            var lines: Set<String> = ["Sounded 1:51 PM \u{00B7} again after trading halts", KeelStore.notLookedUpStatus, KeelStore.notWatchedWhileClosedStatus, KeelStore.noHistoryStatus, KeelStore.optionNotCheckedStatus("1:40 to 1:52 PM"), "Watching. Not checked 1:40 to 1:52 PM"]
            // And one more, while Keel itself holds the question back (`A100`).
            lines.insert("Missed alerts not checked yet: Keel asks IBKR for the candles again at about 1:51 PM")
            for rule in rules {
                for life in Self.lives(of: rule, at: now) {
                    for (index, market) in snapshots.enumerated() {
                        lines.insert(AlertEvaluator.statusLine(
                            for: life,
                            snapshot: market,
                            fastMoveWindows: index.isMultiple(of: 2) ? store.alertEngineState.fastMoveWindows : [:],
                            disconnectedSince: rule.id.hashValue.isMultiple(of: 2) ? now : nil
                        ))
                    }
                }
            }

            // The catalog knows every line, and none of its texts is a leftover that the engine never writes.
            var used: Set<String> = []
            var usedPhrases: Set<String> = []
            for line in lines {
                let key = try #require(Self.key(for: line, in: EngineText.statusKeys), "no text for \(line)")
                used.insert(key)
                if let phrase = EngineText.englishTemplate(key).slots(in: line)?["dip"] {
                    usedPhrases.insert(try #require(Self.key(for: phrase, in: EngineText.rearmKeys), "no text for \(phrase)"))
                }
            }
            #expect(used == Set(EngineText.statusKeys), "never written: \(Set(EngineText.statusKeys).subtracting(used))")
            #expect(usedPhrases == Set(EngineText.rearmKeys), "never written: \(Set(EngineText.rearmKeys).subtracting(usedPhrases))")

            for language in Support.translations {
                let engine = EngineText(localizer: Localizer(choice: language), now: TestClock.canonicalNow)
                for line in lines {
                    Support.expectTranslated(engine.alertStatus(line), from: line, language)
                }
            }
        }
    }

    @Test("Every notification of the alert engine reads in the six other languages")
    func everyAlertNotification() async throws {
        try await Support.withStore { store in
            var rules = try await addOneAlertOfEveryKind(to: store)
            await store.feedAlertsWithBars()
            let put = try #require(store.livePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" })
            let losing = try #require(rules.first { $0.condition.kind == .positionPnLBelow }).condition
            let earning = try #require(rules.first { $0.condition.kind == .accountDayPnLAbove }).condition
            rules.append(try AlertRule(id: "put", subject: .option(contract: put.contract, position: put), condition: losing))
            rules.append(try AlertRule(id: "day", subject: .account, condition: earning.updatingParameter(.value, to: .number(5_000))))
            let now = store.clock.now

            // Each Repeat rule, with and without a note, through a rise, an outage, a fall, another rise, and the afternoon.
            let day: [(minute: Int, factor: Double, isConnected: Bool)] = [
                (0, 1, true), (1, 1.2, true), (7, 1, true), (8, 1, false), (19, 0.8, true), (25, 1.2, true), (114, 1, true)
            ]
            var items: [NotificationItem] = []
            for repeatRule in AlertRepeatRule.allCases {
                for note in ["", "Take-profit line"] {
                    for (isLocked, hidesBalances, limit) in [
                        (false, false, 1_000), (true, false, 1_000), (false, true, 1_000), (false, false, 3)
                    ] {
                        var state = AlertEngineState(rules: rules.map { $0.copying(repeatRule: repeatRule, note: note) })
                        state.configuration.coalesceLimitPerMinute = limit
                        state.configuration.redactBalancesInNotifications = hidesBalances
                        for (minute, factor, isConnected) in day {
                            let moment = now.addingTimeInterval(Double(minute * 60))
                            let headlines = [1, 25].contains(minute) ? ["10-Q", "8-K", "S-4"].map {
                                AlertHeadlineEvent(id: "\($0) \(minute)", symbol: "NVDA", provider: "BRFG", headline: $0, timestamp: moment)
                            } : []
                            let step = AlertEvaluator.evaluate(state: state, snapshot: snapshot(
                                of: store,
                                at: moment,
                                isConnected: isConnected,
                                isAppInForeground: false,
                                isLocked: isLocked,
                                headlines: headlines
                            ) { Self.quote($0, times: factor, feed: hidesBalances ? .delayed : .live) })
                            state = step.state
                            items += step.state.notifications
                            items += step.deliveries.flatMap { [$0.inAppNotification, $0.systemNotification].compactMap(\.self) }
                        }
                    }
                }
            }
            let two = AlertEngineState(
                rules: rules.filter { [.risesAbove, .bidRisesAbove].contains($0.condition.kind) },
                configuration: AlertEngineConfiguration(coalesceLimitPerMinute: 1)
            )
            items += AlertEvaluator.evaluate(state: two, snapshot: snapshot(of: store) { Self.quote($0, times: 1.2) })
                .deliveries.map(\.inAppNotification)
            // The trading resumes, and the halt itself was not told (A103).
            for repeatRule in AlertRepeatRule.allCases {
                let halted = rules.filter { $0.condition.kind == .haltedOrResumed }.map { $0.copying(repeatRule: repeatRule, lastHaltedState: .some(true)) }
                items += AlertEvaluator.evaluate(state: AlertEngineState(rules: halted), snapshot: snapshot(of: store) { Self.quote($0) })
                    .deliveries.map(\.inAppNotification)
            }
            // A sound without a measured value.
            items += items.filter { $0.kind == .priceAlert && $0.body.contains(#/^.+? at \d{1,2}:\d{2} [AP]M ET/#) }.map { item in
                NotificationItem(
                    id: item.id, timestamp: item.timestamp, kind: item.kind, symbol: item.symbol, title: item.title,
                    body: item.body.replacing(#/^.+? at (?=\d{1,2}:\d{2} [AP]M ET)/#, with: "At "), lead: item.lead
                )
            }
            // What was missed while Keel was closed, and while there was no connection.
            let wild = [(47, 184.0, 230.0), (48, 230.0, 150.0), (49, 150.0, 420.0), (50, 420.0, 300.0)].map { minute, open, close in
                Bar(timestamp: TradeDate.canonicalMockToday.easternDate(hour: 9, minute: minute),
                    open: open, high: max(open, close), low: min(open, close), close: close, volume: 1_000, interval: .minute1)
            }
            let bars = ["NVDA": wild, "TSLA": wild]
            let closes = ["NVDA": [TradeDate.canonicalMockToday: 178.39]]
            let start = now.addingTimeInterval(-16 * 3_600)
            for some in [rules] + rules.map({ [$0] }) {
                items += [
                    MissedAlertScanner.scanClosedGap(
                        rules: some, closedAt: start, openedAt: now,
                        oneMinuteBarsBySymbol: bars, previousCloseBySymbolAndTradeDate: closes
                    ),
                    MissedAlertScanner.scanOutageGap(
                        rules: some, lostAt: start, restoredAt: now,
                        oneMinuteBarsBySymbol: bars, previousCloseBySymbolAndTradeDate: closes
                    ),
                    MissedAlertScanner.scanAwayGap(
                        rules: some, leftAt: start, backAt: now,
                        oneMinuteBarsBySymbol: bars, previousCloseBySymbolAndTradeDate: closes
                    )
                ].compactMap(\.silentSummaryNotification)
            }
            // Closed for longer than there are one-minute candles: the days before them (A107).
            let days = [18, 19, 20, 23].map { TradeDate(year: 2026, month: 11, day: $0) }
            let wildDays = zip(days, wild).map { day, bar in
                Bar(timestamp: day.easternDate(hour: 0, minute: 0), open: bar.open, high: bar.high, low: bar.low, close: bar.close,
                    volume: 1_000, interval: .day1)
            }
            let closesOfDays = ["NVDA": Dictionary(uniqueKeysWithValues: days.map { ($0, 178.39) })]
            for rule in rules {
                items += [MissedAlertScanner.scanClosedGap(
                    rules: [rule], closedAt: days[0].easternDate(hour: 8, minute: 0), openedAt: now, oneMinuteBarsBySymbol: [:],
                    previousCloseBySymbolAndTradeDate: closesOfDays, dailyBarsBySymbol: ["NVDA": wildDays, "TSLA": wildDays]
                )].compactMap(\.silentSummaryNotification)
            }
            // A reminder whose time came while Keel was closed (A37).
            let reminder = try AlertRule(
                id: "reminder", subject: try #require(rules.first { $0.subject.underlyingSymbol == "NVDA" }).subject,
                condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("close15")]),
                createdAt: now.addingTimeInterval(-86_400)
            )
            items += [MissedAlertScanner.scanClosedGap(
                rules: [reminder], closedAt: now, openedAt: now.addingTimeInterval(7 * 3_600), oneMinuteBarsBySymbol: [:]
            )].compactMap(\.silentSummaryNotification)
            // The headlines of an outage (A121).
            let news = try AlertRule(
                id: "news", subject: .symbol(try Contract.stock("NVDA")), condition: AlertCondition(kind: .newHeadline, parameters: [:]),
                hours: .allSessions, createdAt: now.addingTimeInterval(-86_400)
            )
            for count in 1...2 {
                let headlines = (1...count).map {
                    AlertHeadlineEvent(id: "\($0)", symbol: "NVDA", provider: "BRFG", headline: "NVDA", timestamp: now.addingTimeInterval(Double($0) * 60))
                }
                let missed = try #require(MissedAlertScanner.missedHeadlines(headlines, of: news, from: now, to: now.addingTimeInterval(600)))
                items += [MissedAlertScanner.summary(of: [missed.crossing], from: now, to: now.addingTimeInterval(600), why: .outage)].compactMap(\.self)
            }
            let texts = Set(items.map(NotificationTexts.init))
            #expect(texts.count > 200)

            let keys = EngineText.alertTitleKeys + EngineText.alertBodyKeys + EngineText.systemAlertBodyKeys
                + EngineText.missedBodyKeys + EngineText.missedClauseKeys + EngineText.momentKeys
            var used: Set<String> = []
            for text in texts {
                let lead = text.item.lead
                let bare = lead.isEmpty ? text.item.body : text.item.body.replacingOccurrences(of: "\(lead) \u{00B7} ", with: "")
                for line in [text.item.title, bare] {
                    guard let key = Self.key(for: line, in: keys) else { continue }
                    used.insert(key)
                    let slots = EngineText.englishTemplate(key).slots(in: line) ?? [:]
                    let clauses = (slots["clauses"] ?? slots["clause"] ?? "").components(separatedBy: "; ")
                    for part in clauses + [slots["moment"] ?? ""] {
                        Self.key(for: part, in: EngineText.missedClauseKeys + EngineText.momentKeys).map { _ = used.insert($0) }
                    }
                }
            }
            #expect(used == Set(keys), "never written: \(Set(keys).subtracting(used).sorted())")

            for language in Support.translations {
                let engine = EngineText(localizer: Localizer(choice: language), now: TestClock.canonicalNow)
                for text in texts {
                    let item = text.item
                    Support.expectTranslated(engine.title(of: item), from: item.title, language, except: item.lead)
                    Support.expectTranslated(engine.body(of: item), from: item.body, language, except: item.lead)
                    #expect(item.lead.isEmpty || item.lead == item.body || engine.lead(of: item) == item.lead)
                    for fact in item.facts where fact.label != "Note" {
                        let shown = engine.fact(fact)
                        if fact.label != fact.label.uppercased() {
                            Support.expectTranslated(shown.label, from: fact.label, language)
                        }
                        if fact.value.contains(where: \.isLetter), !fact.value.hasSuffix(" ET") {
                            Support.expectTranslated(shown.value, from: fact.value, language)
                        }
                    }
                }
            }
        }
    }

    /// Two notifications are the same here when they say the same.
    private struct NotificationTexts: Hashable {
        let item: NotificationItem

        init(_ item: NotificationItem) { self.item = item }

        static func == (left: Self, right: Self) -> Bool {
            left.item.title == right.item.title && left.item.body == right.item.body && left.item.facts == right.item.facts
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(item.title)
            hasher.combine(item.body)
        }
    }

    // MARK: - Alerts That Sound

    @Test("An alert on an average gets its bars from IB, sounds in the running store, and gives the bars back")
    func indicatorAlertSounds() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let notifications = NotificationsViewModel(store: store)
            notifications.start()
            defer { notifications.stop() }

            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            await window.loadHistory()
            _ = window.chooseKind(.movingAverage)
            #expect(window.sentenceText == "NVDA crosses below its 20-day average")
            #expect(await window.save())
            let id = try #require(store.alertEngineState.rules.last?.id)
            let series = AlertBarSeriesKey(symbol: "NVDA", interval: .day1)
            await settleAlertBars(of: store)
            #expect(store.liveBarsBySeries[series]?.count == 120)
            #expect(!store.needsAlertBarChange)
            #expect(store.alertStatusLines()[id] == "Watching")

            await broker.setPriceOverride(179, for: try contract("NVDA", in: store))
            await store.stepSimulatedTick()
            let fired = try #require(store.alertEngineState.rules.first { $0.id == id })
            #expect(fired.sounds.count == 1)
            #expect(!fired.isEnabled)
            #expect(store.notificationEntries.first?.item.title == "NVDA crosses below its 20-day average")

            // It turned itself off, so nobody needs the bars any more; turned on again, they are asked for again.
            await settleAlertBars(of: store)
            #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 0)
            try await store.setAlertEnabled(id: id, true)
            await settleAlertBars(of: store)
            #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 1)
            await store.stepSimulatedTick()
            #expect(store.alertEngineState.rules.first { $0.id == id }?.sounds.count == 1, "still below the average: not at once")

            // A lost connection ends the series; they come back with it.
            await store.setSimulatedConnection(up: false)
            await settleAlertBars(of: store)
            #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 0)
            await store.setSimulatedConnection(up: true)
            await settleAlertBars(of: store)
            #expect(await broker.gatewayInfo().budget.liveBarStreamsUsed == 1)
        }
    }

    @Test("An alert on usual volume compares the running 5 minutes with the same 5 minutes of the nine days before")
    func usualVolumeAlertSounds() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let nvda = try contract("NVDA", in: store)
            let bars = try await broker.bars(
                contract: nvda, interval: .minute5, query: BarQuery(durationTradingDays: 10), extendedHours: true, keepUpToDate: false
            )
            let running = try #require(bars.last)
            #expect(EasternWallTime(date: running.timestamp).minuteOfDay == 830)
            let before = bars.dropLast().filter { EasternWallTime(date: $0.timestamp).minuteOfDay == 830 }
            #expect(before.count == 9)
            let usual = Double(before.map(\.volume).reduce(0, +)) / 9

            // Each tick of the simulated market adds 100 shares to the running bar: the first one passes this multiple.
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            #expect(window.chooseKind(.usualFiveMinVolume))
            #expect(await window.save())
            let rule = try #require(store.alertEngineState.rules.last)
            #expect(store.alertStatusLines()[rule.id] == "Waiting for live data", "it does not claim to watch without its bars")
            let multiple = (Double(running.volume) + 50) / usual
            try await store.addOrReplaceAlertRule(rule.copying(
                condition: rule.condition.updatingParameter(.value, to: .number(multiple))
            ))
            await settleAlertBars(of: store)
            #expect(store.alertStatusLines()[rule.id] == "Watching")
            #expect(store.alertEngineState.rules.last?.sounds.isEmpty == true)

            await store.stepSimulatedTick()
            #expect(store.alertEngineState.rules.last?.sounds.count == 1)
        }
    }

    @Test("Every kind is watched in the running store, and none sounds at once, also when it is already true")
    func everyKindIsWatched() async throws {
        try await Support.withStore { store in
            try await addOneAlertOfEveryKind(to: store)
            await settleAlertBars(of: store)
            await store.stepSimulatedTick()
            let rules = store.alertEngineState.rules
            // A headline has no value, and a fast move needs its first five minutes.
            let withoutValue = rules.filter { $0.lastEvaluatedValue == nil }.map(\.condition.kind)
            #expect(Set(withoutValue) == [.newHeadline, .fastRise, .fastFall])
            #expect(rules.filter { !$0.sounds.isEmpty }.map(\.summaryText) == [])
            // NVDA is at the upper band, well above the day's low, and its RSI of an hour is over 70: these three wait for the next time.
            #expect(rules.filter { !$0.isArmed }.map(\.condition.kind) == [.bounceFromLow, .rsi, .bollinger])
            let rsi = try #require(rules.first { $0.condition.kind == .rsi })
            #expect((rsi.lastEvaluatedValue ?? 0) > 70, "\(String(describing: rsi.lastEvaluatedValue))")
        }
    }

    /// Waits until the bars that the alerts need are there, and the others are given back.
    private func settleAlertBars(of store: KeelStore) async {
        // Another feed may be running, started by the change itself.
        for _ in 0..<10_000 where store.needsAlertBarChange {
            await store.feedAlertsWithBars()
            await store.flushBrokerEvents()
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(!store.needsAlertBarChange)
    }

    @Test("A sounded alert is in the bell with its next steps, and it sounds again only after a dip")
    func afterASound() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let nvda = try contract("NVDA", in: store)
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.typeText("186", in: .value)
            window.chooseRepeat(.everyTime)
            window.setNote("Add here")
            #expect(await window.save())
            let id = try #require(store.alertEngineState.rules.last?.id)

            await broker.setPriceOverride(186.4, for: nvda)
            await store.stepSimulatedTick()
            let model = NotificationsViewModel(store: store)
            #expect(model.bell.countText == "4")
            let entryId = try #require(model.entries.first?.id)
            #expect(entryId == "alert-\(id)-20261204")
            model.chooseCategory(.kind(.priceAlert))
            await model.select(entryId)
            let reader = try #require(model.reader(width: 1_000))
            #expect(reader.title == "NVDA rises above 186.00 \u{00B7} Add here")
            #expect(reader.text == "Add here")
            #expect(reader.afterSound.map(\.title) == ["Not Again Today", "Turn Off"])
            #expect(reader.primary?.title == "Show NVDA Chart")

            // It does not sound a second time before the price has gone back and five minutes have passed.
            await broker.setPriceOverride(186.9, for: nvda)
            await store.stepSimulatedTick()
            await broker.setPriceOverride(184, for: nvda)
            await store.stepSimulatedTick()
            clock.advance(by: .seconds(301))
            await store.flushBrokerEvents()
            await broker.setPriceOverride(186.2, for: nvda)
            await store.stepSimulatedTick()
            #expect(store.alertEngineState.rules.first { $0.id == id }?.sounds.count == 2)
            #expect(model.entries.filter { $0.id == entryId }.count == 1, "one row for the day")
            let again = try #require(model.reader(width: 1_000))
            #expect(again.title.hasPrefix("NVDA rises above 186.00 \u{00B7} 2 times \u{00B7} last "))
            #expect(again.timeline.count == 3)

            // The switch of the row turns it off; the row offers the step that the switch cannot do.
            let row = try #require(model.alertRows.first { $0.id == id })
            #expect(row.stateText.hasPrefix("Sounded 2 times today"))
            #expect(row.afterSound.map(\.title) == ["Not Again Today"])
            await model.perform(.afterSound(.notAgainToday), onAlert: id)
            #expect(model.alertRows.first { $0.id == id }?.stateText.hasPrefix("Not again today \u{00B7} from Mon 4:00 AM") == true)
            #expect(model.alertRows.first { $0.id == id }?.isOn == true)
            #expect(await store.performUndo())
            #expect(model.alertRows.first { $0.id == id }?.stateText.hasPrefix("Sounded 2 times today") == true)

        }
    }

    @Test("Move Level proposes the next level, refuses what is not a price, and keeps the rest of the alert")
    func moveLevel() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.typeText("185", in: .value)
            window.setNote("Add here")
            #expect(await window.save())
            let id = try #require(store.alertEngineState.rules.last?.id)
            await broker.setPriceOverride(185.02, for: try contract("NVDA", in: store))
            await store.stepSimulatedTick()

            let model = NotificationsViewModel(store: store)
            let row = try #require(model.alertRows.first { $0.id == id })
            #expect(!row.isOn)
            #expect(row.stateText.hasPrefix("Sounded 1:5") && row.stateText.contains(" at 185.02 \u{00B7} off"))
            #expect(row.afterSound.map(\.title) == ["Move Level\u{2026}"])

            // 185.02 x 1.03, rounded the way a person writes a price.
            await model.perform(.afterSound(.moveLevel), onAlert: id)
            #expect(model.levelEditor?.text == "191.00")
            model.typeLevel("18x")
            #expect(model.levelEditor?.isValid == false)
            #expect(await model.commitLevel() == false)
            model.typeLevel("188.5")
            #expect(await model.commitLevel())
            #expect(model.levelEditor == nil)
            let moved = try #require(store.alertEngineState.rules.first { $0.id == id })
            #expect(moved.summaryText == "NVDA rises above 188.50")
            #expect(moved.isEnabled)
            #expect(moved.note == "Add here")
            #expect(store.undoSnapshot.note(for: .alerts)?.text == "Alert moved: NVDA rises above 188.50.")
            #expect(await store.performUndo())
            #expect(store.alertEngineState.rules.first { $0.id == id }?.summaryText == "NVDA rises above 185.00")

            // Watch Again never sounds at once: the price has to go back first.
            let sounds = store.alertEngineState.rules.first { $0.id == id }?.sounds.count
            await model.perform(.setOn(true), onAlert: id)
            await store.stepSimulatedTick()
            #expect(store.alertEngineState.rules.first { $0.id == id }?.sounds.count == sounds)
            let state = try #require(model.alertRows.first { $0.id == id }?.stateText)
            #expect(state.hasPrefix("On \u{00B7} NVDA is above 185.00 now. Sounds after a dip to "))
        }
    }

    // MARK: - Bell and Popover

    @Test("The bell counts what is unread, and a click on a row reads it and goes where it belongs")
    func bellAndPopover() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            #expect(model.bell.countText == "3")
            #expect(model.bell.isUrgent)
            #expect(model.bell.tooltip == "Show notifications (3 unread, 2 need action)")

            model.togglePopover()
            #expect(model.isPopoverOpen)
            #expect(model.tab == .notifications)
            #expect(model.filterChips.map(\.title) == ["All", "Unread", "Trading", "Connection"])
            #expect(model.popoverGroups.map(\.title) == ["Today", "Yesterday", "This Week"])
            model.chooseFilter(.unread)
            #expect(Set(model.popoverGroups.flatMap(\.rows).map(\.id)) == ["n1", "n2", "n5"])
            model.chooseFilter(.trading)
            #expect(Set(model.popoverGroups.flatMap(\.rows).map(\.kind)) == [.fill, .order, .reject, .priceAlert, .optionRisk])
            model.chooseFilter(.connection)
            #expect(model.popoverGroups.flatMap(\.rows).map(\.id) == ["n4", "n9"])

            model.chooseFilter(.all)
            #expect(await model.openFromPopover("n5") == .filled)
            #expect(model.bell.countText == "2")
            #expect(store.navigation.page == .portfolio)
            #expect(!model.isPopoverOpen)

            #expect(model.canMarkAllRead)
            await model.markAllRead()
            #expect(!model.canMarkAllRead)
            #expect(model.markAllReadOffReason == "Everything is read.")
            #expect(model.bell.tooltip == "Show notifications")
            #expect(!model.bell.showsBadge)
            model.chooseFilter(.unread)
            #expect(model.popoverGroups.isEmpty)
            #expect(model.popoverEmptyText == "Everything is read.")
        }
    }

    // MARK: - Notifications Page

    @Test("The page opens on Needs Action; reading, handling, and deleting keep the counts, the selection, and Undo right")
    func notificationsPage() async throws {
        try await Support.withStore { store in
            await store.navigate(to: .notifications)
            let model = NotificationsViewModel(store: store)
            #expect(model.pageTitle == "Needs Action")
            #expect(model.pageCountText == "2 notifications")
            #expect(model.pageGroups.flatMap(\.rows).map(\.id) == ["n2", "n1"])
            #expect(model.shownId == "n2", "the newest is shown, and stays unread until it is clicked")
            #expect(model.pageGroups.first?.rows.first?.isUnread == true)
            #expect(model.categories.map(\.menuTitle) == [
                "Needs Action (2)", "All (10)", "Unread (3)", "Fills (3)", "Orders (1)", "Rejected (1)",
                "Price Alerts (2)", "Option Risk (1)", "Connection (1)", "Keel (1)"
            ])

            await model.select("n1")
            #expect(model.reader(width: 1_000)?.toggleRead.title == "Mark as Unread")
            #expect(model.bell.countText == "2")
            #expect(model.reader(width: 1_000)?.quote == "IBKR: the stop price is above the last price.")

            // Handled: out of Needs Action, still in All, and back with Undo.
            let handled = try #require(model.reader(width: 1_000)?.handled)
            #expect(handled.title == "I\u{2019}ve Handled It")
            await model.perform(handled.command, on: "n1")
            #expect(model.pageGroups.flatMap(\.rows).map(\.id) == ["n2"])
            #expect(store.undoSnapshot.note(for: .notifications)?.text == "Marked as handled.")
            #expect(model.bell.tooltip == "Show notifications (2 unread, one needs action)")
            model.chooseCategory(.all)
            #expect(model.pageGroups.flatMap(\.rows).count == 10)
            await model.select("n1")
            #expect(model.reader(width: 1_000)?.needsAction == false)
            #expect(await store.performUndo())
            #expect(model.reader(width: 1_000)?.needsAction == true)

            // Deleting shows the next row of the list; the order and the fill it tells of are not touched.
            model.chooseCategory(.kind(.fill))
            #expect(model.pageGroups.flatMap(\.rows).map(\.id) == ["n5", "n6", "n8"])
            await model.select("n6")
            let fills = store.liveExecutions.count
            await model.delete("n6")
            #expect(model.shownId == "n8")
            await model.delete("n8")
            #expect(model.shownId == "n5", "at the end of the list, the one before")
            #expect(store.liveExecutions.count == fills)
            #expect(store.undoSnapshot.note(for: .notifications)?.text == "Notification dismissed.")
            #expect(await store.performUndo())
            #expect(await store.performUndo())
            #expect(model.pageGroups.flatMap(\.rows).map(\.id) == ["n5", "n6", "n8"])

            for id in ["n5", "n6", "n8"] { await model.delete(id) }
            #expect(model.pageGroups.isEmpty)
            #expect(model.shownId == nil)
            #expect(model.reader(width: 1_000) == nil)
            #expect(model.pageEmptyText == "No notifications of this kind in the last 90 days.")
            #expect(model.showAllTitle == "Show All")
        }
    }

    @Test("Up, Down, Return, U, and Delete work on the page and in the popover, and never while typing")
    func notificationKeys() async throws {
        try await Support.withStore { store in
            await store.navigate(to: .notifications)
            let model = NotificationsViewModel(store: store)
            model.chooseCategory(.all)
            #expect(await model.handleKey(key(.arrowDown)))
            #expect(model.selectedId == "n5")
            #expect(await model.handleKey(key(.arrowDown)))
            #expect(await model.handleKey(key(.arrowUp)))
            #expect(model.selectedId == "n5")
            #expect(await !model.handleKey(key(.arrowDown, editing: true)))
            #expect(await !model.handleKey(key(.letter("U"), .command)))

            #expect(model.bell.countText == "3", "walking with the keys does not read anything")
            #expect(await model.handleKey(key(.letter("U"))))
            #expect(model.bell.countText == "2")
            #expect(await model.handleKey(key(.letter("U"))))
            #expect(model.bell.countText == "3")
            #expect(await model.handleKey(key(.delete)))
            #expect(!model.entries.contains { $0.id == "n5" })
            #expect(model.selectedId == "n3")

            model.togglePopover()
            #expect(await model.handleKey(key(.return)))
            #expect(!model.isPopoverOpen)
            #expect(store.navigation.page == .trade)
            #expect(store.navigation.activeSymbol == "NVDA")
            #expect(await !model.handleKey(key(.arrowDown)), "another page is shown now")
        }
    }

    @Test("The first button goes where the notification can be dealt with")
    func primaryActions() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            // The stop that never went live: a new stop 2% under the bid for the 50 shares of the rejected one. Nothing is sent.
            let orders = store.liveOpenOrders.count
            #expect(await model.perform(.primary, on: "n1") == .stopTicket)
            let draft = try #require(store.activeOrderDraft)
            let bid = try #require(store.liveQuote(for: try contract("AAPL", in: store))?.bid)
            #expect(draft.contract.symbol == "AAPL")
            #expect(draft.side == .sell)
            #expect(draft.orderType == "STP")
            #expect(draft.quantity == 50)
            #expect(abs((draft.stopPrice ?? 0) - bid * 0.98) < 0.01)
            #expect(store.liveOpenOrders.count == orders)
            store.closeSheet("orderWindow")

            #expect(await model.perform(.primary, on: "n2") == .optionChain)
            #expect(store.navigation.page == .trade)
            #expect(store.navigation.activeSymbol == "TSLA")
            #expect(store.navigation.tradeSubView == .optionChain)

            #expect(await model.perform(.primary, on: "n5") == .filled)
            #expect(store.navigation.page == .portfolio)
            #expect(await model.perform(.primary, on: "n7") == .orders)
            #expect(await model.perform(.primary, on: "n4") == .none)

            #expect(await model.perform(.openNotificationSettings, on: "n4") == .none)
            #expect(store.overlays.auxiliaryWindow?.id == "settings")
        }
    }

    @Test("What the store reports itself, a lost connection, a fill, and a rejection, reads in the six other languages")
    func storeNotifications() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            let known = Set(store.notificationEntries.map(\.id))
            let model = NotificationsViewModel(store: store)
            var items: [NotificationItem] = []
            @MainActor func collect() { items += store.notificationEntries.map(\.item).filter { !known.contains($0.id) } }

            await store.setSimulatedConnection(up: false)
            collect()
            let lost = try #require(items.first)
            #expect(lost.title == "Connection lost")
            model.chooseCategory(.all)
            await model.select(lost.id)
            #expect(model.reader(width: 1_000)?.timeline.map(\.text).last == "Still waiting for the connection")
            #expect(model.alertsFrozenText == "Frozen since 1:52 PM ET: distances wait for the connection.")
            clock.advance(by: .seconds(42))
            await store.setSimulatedConnection(up: true)
            collect()
            #expect(items.contains { $0.title.hasPrefix("Connection lost for ") })
            #expect(model.alertsFrozenText == nil)

            // The working sell limit at 238.00 fills, and an order far beyond the margin is turned down.
            await broker.setPriceOverride(252.40, for: try contract("AAPL", in: store))
            _ = try await broker.placeOrder(BrokerOrderRequest(
                contract: try contract("NVDA", in: store), side: .buy, orderType: "LMT", quantity: 5_000, limitPrice: 185
            ))
            await store.stepSimulatedTick()
            collect()
            #expect(Set(items.map(\.kind)).isSuperset(of: [.connection, .fill, .reject]))
            items.append(NotificationItem(
                id: "restart", timestamp: clock.now, kind: .system,
                title: "IB Gateway nightly restart completed", body: "Reconnected after 96s."
            ))
            let noLine = AlertEvaluator.evaluate(
                state: store.alertEngineState,
                snapshot: snapshot(of: store, unwatched: Set(store.alertEngineState.rules.map(\.id)))
            ).deliveries.map(\.inAppNotification)
            #expect(noLine.first?.title == "Alerts not watched: no market data line")
            items += noLine

            for language in Support.translations {
                let engine = EngineText(localizer: Localizer(choice: language), now: TestClock.canonicalNow)
                for item in items where item.kind != .priceAlert {
                    Support.expectTranslated(engine.title(of: item), from: item.title, language)
                    // IB's own reason stays in IB's words.
                    if item.kind != .reject {
                        Support.expectTranslated(engine.body(of: item), from: item.body, language)
                    }
                    if !item.actionGuidance.isEmpty {
                        Support.expectTranslated(engine.guidance(of: item), from: item.actionGuidance, language)
                    }
                }
            }
        }
    }

    @Test("A notification of this launch does not replace one of the launch before")
    func notificationsOfTwoLaunches() async throws {
        let clock = TestClock()
        let (first, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await first.start()
        await first.setSimulatedConnection(up: false)
        let lost = try #require(first.notificationEntries.first?.id)
        await first.shutdown()

        clock.advance(by: .seconds(3_600))
        let (second, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, rootDirectory: root, seedCanonicalData: false)
        try await second.start()
        #expect(second.notificationEntries.contains { $0.id == lost })
        await second.setSimulatedConnection(up: false)
        let titles = second.notificationEntries.map(\.item.title).filter { $0.hasPrefix("Connection lost") }
        #expect(titles.count == 3, "one of each launch, and the one of the simulated market")
        #expect(second.notificationEntries.contains { $0.id == lost })
        await second.shutdown()
    }

    @Test("While Keel is locked nothing of a notification can be read, also not in the list")
    func redactionWhileLocked() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            #expect(await store.lockWorkspace())
            for language in [AppLanguageChoice.english, .simplifiedChinese] {
                try await store.changeSetting(.language(language))
                model.chooseCategory(.all)
                let rows = model.pageGroups.flatMap(\.rows)
                #expect(rows.count == 10)
                for row in rows {
                    let entry = try #require(model.entries.first { $0.id == row.id })
                    let engine = store.engineText
                    let shown = [row.title, engine.body(of: entry.item), engine.lead(of: entry.item)].joined(separator: " ")
                    #expect(shown.filter(\.isNumber).isEmpty, "\(shown)")
                    for symbol in ["NVDA", "AAPL", "TSLA", "AMD", "MSFT"] {
                        #expect(!shown.contains(symbol), "\(shown)")
                    }
                    #expect(Support.isReadable(shown))
                }
            }
            _ = await store.enterLockPINText("123456")
            #expect(!store.isLocked)
            #expect(model.pageGroups.flatMap(\.rows).contains { $0.title.contains("AAPL") })
        }
    }

    @Test("In the background macOS notifications come in the user's language, and while Keel is locked without a symbol or a price")
    func macOSNotifications() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let notifier = SilentUserNotifier()
        try await Support.withStore(clock: clock, broker: broker, effects: .silent(notifier: notifier)) { store in
            try await store.changeSetting(.language(.simplifiedChinese))
            await broker.setPriceOverride(191, for: try contract("NVDA", in: store))
            await store.stepSimulatedTick()
            #expect(notifier.postedRequests.isEmpty, "the bell is enough while Keel is in front")

            store.isAppInForeground = false
            await broker.setPriceOverride(214, for: try contract("AAPL", in: store))
            await store.stepSimulatedTick()
            let alert = try #require(notifier.postedRequests.last)
            // What is stored stays in English, for a language that is chosen later.
            let kept = try #require(store.notificationEntries.first { $0.item.title == "AAPL falls below 215.00" }?.item)
            Support.expectTranslated(alert.title, from: kept.title, .simplifiedChinese)
            Support.expectTranslated(alert.body, from: kept.body, .simplifiedChinese)

            #expect(await store.lockWorkspace())
            await broker.setPriceOverride(338, for: try contract("TSLA", in: store))
            await store.stepSimulatedTick()
            #expect(store.alertEngineState.rules.first { $0.id == "a3" }?.sounds.count == 1)
            let locked = try #require(notifier.postedRequests.last)
            #expect(locked.id != alert.id)
            for text in [locked.title, locked.body] {
                #expect(!text.contains("TSLA") && !text.contains { "0"..."9" ~= $0 }, "\(text)")
                #expect(Support.isReadable(text))
            }

            try await store.changeSetting(.macOSNotifications(false))
            let count = notifier.postedRequests.count
            await store.setSimulatedConnection(up: false)
            #expect(notifier.postedRequests.count == count)
        }
    }

    @Test("A replayed moment shows only what had arrived by then, and Replay This Moment goes to the right day")
    func replayedNotifications() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            model.chooseCategory(.all)
            #expect(model.replayText == nil)
            await model.perform(.replayMoment, on: "n8")
            #expect(store.replayEngine.isReplaying)
            #expect(model.replayText == "Replaying Thu, Dec 3, 3:12 PM ET: notifications up to that moment.")
            #expect(model.entries.map(\.id) == ["n8", "n10"])

            // 11:45 PM on Thursday belongs to Friday's trading day.
            #expect(store.returnToLive())
            await model.perform(.replayMoment, on: "n9")
            #expect(store.replayEngine.moment.tradeDayOffset == 0)
            #expect(model.entries.map(\.id) == ["n9", "n8", "n10"])
            #expect(store.returnToLive())
            #expect(model.entries.count == 10)
        }
    }

    // MARK: - Alerts Tab

    @Test("The Alerts tab lists every alert with its state, and switches, edits, and deletes with Undo")
    func alertsTab() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            model.showAlerts(on: "NVDA")
            #expect(model.tab == .alerts)
            #expect(model.alertSymbolChip == "NVDA only")
            #expect(model.alertRows.map(\.sentence) == ["NVDA rises above 190.00"])
            model.showEveryAlert()
            #expect(model.alertRows.map(\.id) == ["a1", "a2", "a3"])
            #expect(model.alertCountText == "3")
            #expect(model.alertRows[0].stateText == "3.1% above the market \u{00B7} Only Once")

            await model.perform(.setOn(false), onAlert: "a1")
            #expect(model.alertRows[0].stateText == "Off \u{00B7} Only Once")
            #expect(!model.alertRows[0].isOn)
            #expect(model.alertRows[0].switchTooltip == "Turn this alert back on")
            #expect(await store.performUndo())
            #expect(model.alertRows[0].isOn)

            await model.perform(.delete, onAlert: "a2")
            #expect(model.alertRows.map(\.id) == ["a1", "a3"])
            #expect(store.undoSnapshot.note(for: .alerts)?.text == "Alert deleted: AAPL falls below 215.00.")
            #expect(await store.performUndo())
            #expect(model.alertRows.map(\.id) == ["a1", "a2", "a3"])

            await model.perform(.edit, onAlert: "a3")
            #expect(store.overlays.sheet?.id == "alertwin")
            #expect(!model.isPopoverOpen, "the window takes the place of the popover")
            store.closeSheet("alertwin")
            await model.perform(.showChart, onAlert: "a3")
            #expect(store.navigation.activeSymbol == "TSLA")

            for id in ["a1", "a2", "a3"] { await model.perform(.delete, onAlert: id) }
            #expect(model.alertRows.isEmpty)
            #expect(Support.isReadable(model.alertsEmptyText))
        }
    }

    @Test("Do Not Disturb is silent for an hour or until 9:00 AM, keeps the record, and ends by itself")
    func doNotDisturb() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let sounds = SilentSoundOutput()
        try await Support.withStore(clock: clock, broker: broker, effects: .silent(sound: sounds)) { store in
            let model = NotificationsViewModel(store: store)
            #expect(model.quietText == nil)
            #expect(!model.bell.isQuiet)
            model.beQuietForOneHour()
            #expect(model.quietText == "Quiet until 2:52 PM")
            #expect(model.bell.isQuiet)

            await broker.setPriceOverride(191, for: try contract("NVDA", in: store))
            await store.stepSimulatedTick()
            #expect(store.alertEngineState.rules.first { $0.id == "a1" }?.sounds.count == 1)
            #expect(model.entries.first?.item.title == "NVDA rises above 190.00")
            #expect(sounds.playedCues.isEmpty)

            clock.advance(by: .seconds(3_601))
            #expect(model.quietText == nil)
            #expect(!model.bell.isQuiet)
            model.beQuietUntilNine()
            #expect(model.quietText == "Quiet until 9:00 AM")
            model.endQuiet()
            #expect(model.quietText == nil)
        }
    }

    @Test("Position risks come from the positions held, open where they can be dealt with, and read in every language")
    func positionRisks() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            let assigned = try #require(model.riskRows.first { $0.id == "as-TSLA-P340" })
            #expect(assigned.title == "TSLA Dec 18 340 P may be assigned")
            #expect(assigned.text == "Short 2 \u{00B7} 2.0% out of the money \u{00B7} delta \u{2212}0.38")
            #expect(assigned.isUrgent)
            #expect(assigned.opensOptionChain)
            let share = try #require(model.riskRows.first { $0.id == "cc-NVDA" })
            #expect(share.openTitle == "Show NVDA Chart")

            await model.openRisk(assigned.id)
            #expect(store.navigation.tradeSubView == .optionChain)
            #expect(model.riskRows.first { $0.id == assigned.id }?.isSelected == true)
            await model.showRiskInPortfolio(share.id)
            #expect(store.navigation.page == .portfolio)
            #expect(store.selection == .position(id: "NVDA"))

            for language in Support.translations {
                try await store.changeSetting(.language(language))
                for (row, risk) in zip(model.riskRows, store.positionRisks()) {
                    Support.expectTranslated(row.title, from: risk.title, language)
                    Support.expectTranslated(row.text, from: risk.text, language)
                }
            }
        }
    }

    // MARK: Helpers for the texts of the engine

    private static func key(for line: String, in keys: [String]) -> String? {
        keys.first { EngineText.englishTemplate($0).slots(in: line) != nil }
    }

    /// The same alert at the other moments of its life: sounded, waiting, quiet, off, and ended.
    private static func lives(of rule: AlertRule, at now: Date) -> [AlertRule] {
        func sound(_ minutesAgo: Int, _ value: Double? = 185.02, silenced: Bool = false) -> AlertSoundRecord {
            let moment = now.addingTimeInterval(Double(-60 * minutesAgo))
            return AlertSoundRecord(
                timestamp: moment,
                tradeDate: .canonicalMockToday,
                minuteOfDayET: EasternWallTime(date: moment).minuteOfDay,
                value: value,
                formattedValue: value.map { KeelFormat.decimal($0, decimals: 2) } ?? "",
                wasSilenced: silenced ? true : nil
            )
        }
        let every = rule.copying(repeatRule: .everyTime)
        return [
            rule,
            rule.copying(isArmed: false),
            rule.copying(isEnabled: false, offReason: .some(.turnedItselfOff), sounds: [sound(3)]),
            rule.copying(isEnabled: false, offReason: .some(.turnedItselfOff), sounds: [sound(3, nil)]),
            rule.copying(isEnabled: false, offReason: .some(.turnedItselfOff), sounds: [sound(3, silenced: true)]),
            rule.copying(isEnabled: false, offReason: .some(.turnedItselfOff), sounds: [sound(3, nil, silenced: true)]),
            rule.copying(isEnabled: false, offReason: .some(.turnedOffByUser)),
            rule.copying(isEnabled: false, offReason: .some(.contractExpired(expiryLabel: "Dec 18"))),
            rule.copying(isEnabled: false, offReason: .some(.positionClosed)),
            rule.copying(notAgainTodayTradeDate: .some(.canonicalMockToday)),
            rule.copying(missedWhileClosedSummary: .some(rule.summaryText)),
            rule.copying(repeatRule: .onceADay, sounds: [sound(3)]),
            rule.copying(repeatRule: .onceADay, sounds: [sound(3, silenced: true)]),
            every.copying(isArmed: false, sounds: [sound(3)]),
            every.copying(isArmed: false, sounds: [sound(3, silenced: true)]),
            every.copying(isArmed: false, sounds: [sound(30), sound(3)]),
            every.copying(isArmed: false, sounds: [sound(30, silenced: true), sound(3, silenced: true)]),
            every.copying(isArmed: false, sounds: [sound(30), sound(3, silenced: true)]),
            every.copying(sounds: [sound(3)]),
            every.copying(sounds: [sound(3, silenced: true)]),
            every.copying(sounds: [sound(30), sound(3)]),
            every.copying(sounds: [sound(30, silenced: true), sound(3, silenced: true)]),
            every.copying(sounds: [sound(30), sound(3, silenced: true)]),
            every.copying(sounds: [sound(30)]),
            every.copying(sounds: [sound(30, silenced: true)]),
            every.copying(sounds: [sound(40), sound(30)]),
            every.copying(sounds: [sound(40, silenced: true), sound(30, silenced: true)]),
            every.copying(sounds: [sound(40), sound(30, silenced: true)])
        ]
    }

    /// The market of the store as the alert engine sees it, with some of it changed.
    private func snapshot(
        of store: KeelStore,
        at now: Date? = nil,
        isConnected: Bool = true,
        isAppInForeground: Bool = true,
        isLocked: Bool = false,
        hasNews: Bool = true,
        headlines: [AlertHeadlineEvent] = [],
        unwatched: Set<String> = [],
        hasPositions: Bool = true,
        hasOrders: Bool = true,
        _ change: (Quote) -> Quote = { $0 }
    ) -> AlertMarketSnapshot {
        var stocks: [String: Quote] = [:]
        for symbol in ["NVDA", "TSLA"] {
            stocks[symbol] = store.equityOrIndexContract(forSymbol: symbol).flatMap { store.liveQuote(for: $0) }.map(change)
        }
        return AlertMarketSnapshot(
            timestamp: now ?? store.clock.now,
            isConnected: isConnected,
            isLocked: isLocked,
            isAppInForeground: isAppInForeground,
            quotesBySymbol: stocks,
            quotesByContractId: store.liveQuotesByContractId.mapValues(change),
            positionsById: hasPositions ? Dictionary(uniqueKeysWithValues: store.livePositions.map { ($0.id, $0) }) : [:],
            workingOrders: hasOrders ? store.liveOpenOrders : [],
            account: store.liveAccount,
            barsBySeries: store.liveBarsBySeries.merging(Self.fiveMinuteBars(at: store.clock.now)) { live, _ in live },
            usualSlotVolumeBySymbolAndMinute: ["NVDA": Dictionary(uniqueKeysWithValues: (0..<1_440).map { ($0, 1_000) })],
            headlines: headlines,
            unwatchedAlertIdsNoLine: unwatched,
            hasNewsProviders: hasNews,
            arePositionsKnown: true,
            areOrdersKnown: true
        )
    }

    private static func fiveMinuteBars(at now: Date) -> [AlertBarSeriesKey: [Bar]] {
        let bar = Bar(timestamp: now, open: 184, high: 185, low: 183, close: 184, volume: 9_000)
        return [AlertBarSeriesKey(symbol: "NVDA", interval: .minute5): [bar]]
    }

    /// The quote after a move, with volume and sizes to match.
    private static func quote(_ old: Quote, times factor: Double = 1, feed: MarketDataFeedKind = .live) -> Quote {
        let moved = factor != 1
        let last = old.last.map { $0 * factor }
        return Quote(
            symbol: old.symbol,
            last: last,
            bid: old.bid.map { $0 * factor },
            ask: old.ask.map { $0 * factor },
            bidSize: moved ? 90_000 : old.bidSize,
            askSize: moved ? 90_000 : old.askSize,
            open: old.open,
            high: [old.high, last].compactMap(\.self).max(),
            low: [old.low, last].compactMap(\.self).min(),
            previousClose: old.previousClose,
            vwap: old.vwap,
            volume: old.volume.map { moved ? $0 * 3 : $0 },
            averageVolume: old.averageVolume,
            optionImpliedVolatility: old.optionImpliedVolatility.map { $0 * factor },
            greeks: old.greeks,
            isHalted: moved,
            feedKind: feed
        )
    }

    private static func fieldTexts(_ sentence: [AlertSentencePart]) -> [String: String] {
        var texts: [String: String] = [:]
        for part in sentence {
            switch part {
            case .text: continue
            case .number(let field): texts[field.id.rawValue] = field.text
            case .picker(let field): texts[field.id.rawValue] = field.selectedId
            }
        }
        return texts
    }

    /// The numbers of a sentence without the 1 of "1 hour", which some languages write as a word.
    private static func numbers(in text: String) -> [String] {
        text.matches(of: /[0-9][0-9,.]*[0-9]|[0-9]/).map { String($0.output) }.filter { $0 != "1" }.sorted()
    }

    @Test("A30: one bar, one fill and one day are not told in the plural")
    func oneIsSingular() async throws {
        let clock = TestClock()
        try await Support.withStore(clock: clock, broker: SimulatedBroker(clock: clock)) { store in
            let known = Set(store.notificationEntries.map(\.id))
            await store.setSimulatedConnection(up: false)
            clock.advance(by: .seconds(42))
            await store.setSimulatedConnection(up: true)
            let recovery = try #require(store.lastOutageRecovery)
            let model = NotificationsViewModel(store: store)
            model.chooseCategory(.all)
            let entry = try #require(store.notificationEntries.first { !known.contains($0.id) && $0.item.timestamp == recovery.restoredAt })
            await model.select(entry.id)
            let bars = recovery.backfilledBarsCount
            let fills = recovery.missedFillsCount
            let told = try #require(model.reader(width: 1_000)?.timeline.last?.text)
            #expect(bars == 1 && fills == 0)
            #expect(told == "Caught up 1 bar", "What did not come is not told (A99).")
        }
        for language in [Localizer.english] + Support.translations.map({ Localizer(choice: $0) }) {
            let engine = EngineText(localizer: language, now: clock.now)
            #expect(engine.value("1 day") == (language.language == .english ? "1 day" : "1 \u{5929}"))
            let sentence = engine.alertSentence("TSLA 11 DEC 26 400 P: 1 day before it expires", kinds: [.daysBeforeExpiry])
            #expect(language.language == .english || !sentence.contains("before"))
        }
    }
}
