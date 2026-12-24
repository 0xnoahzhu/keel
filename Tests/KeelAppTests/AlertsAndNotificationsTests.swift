import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

/// The main window over the sample market, without a window on the screen.
@MainActor
private final class AlertsApp {
    enum Key {
        case left, right, up, down, `return`, escape, delete, tab, letter(String)

        var code: UInt16 {
            switch self {
            case .left: 123
            case .right: 124
            case .down: 125
            case .up: 126
            case .return: 36
            case .escape: 53
            case .delete: 51
            case .tab: 48
            case .letter: 0
            }
        }

        var characters: String {
            if case .letter(let text) = self { return text }
            return ""
        }
    }

    let store: KeelStore
    let window: MainWindowController

    init(store: KeelStore, size: CGSize) {
        self.store = store
        window = MainWindowController(store: store, createLiveWindow: false)
        window.workspaceRootView.frame = CGRect(origin: .zero, size: size)
        show()
    }

    var sheet: AlertWindowSheetController { window.alertWindowSheetController }
    var form: AlertFormView { sheet.bodyView.form }
    var popover: BellPopoverBodyView { window.bellPopoverController.bodyView }
    var page: NotificationsPageView { window.notificationsPageViewController.pageView }
    var model: NotificationsViewModel { window.alertsCoordinator.notifications }
    var menus: AlertsMenuPresenter { window.alertsCoordinator.menus }
    var keyboard: AlertsKeyboard { menus.keyboard }

    func show() {
        window.syncFromStore()
        window.workspaceRootView.layoutSubtreeIfNeeded()
    }

    func event(_ key: Key, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: key.characters,
            charactersIgnoringModifiers: key.characters,
            isARepeat: false,
            keyCode: key.code
        ))
    }

    /// Sends a key the way the window does.
    @discardableResult
    func press(_ key: Key) async throws -> KeyDispatchOutcome {
        let outcome = try await window.handleAppKitKeyEvent(event(key))
        show()
        return outcome
    }

    /// A click starts a task: waits until it has done its work.
    func wait(until condition: () -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if condition() {
                show()
                return true
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }

    func openAlertWindow(_ argument: String?) async {
        store.openSheet("alertwin", argument: argument)
        await sheet.waitForHistory()
        show()
    }

    func openBell(_ tab: NotificationPopoverTab = .notifications) {
        let bell = window.toolbarController.bellButtonAnchor(in: window.workspaceRootView)
        model.chooseTab(tab)
        model.togglePopover(anchor: OverlayAnchorRect(
            x: Double(bell.minX), y: Double(bell.minY), width: Double(bell.width), height: Double(bell.height)
        ))
        show()
    }

    func rule(_ id: String) -> AlertRule? {
        store.alertEngineState.rules.first { $0.id == id }
    }
}

/// What a trade consists of. Nothing in these surfaces may change it.
private struct Trades: Equatable {
    let orders: [Order]
    let completed: [CompletedOrder]
    let fills: [OrderExecution]

    @MainActor
    init(_ store: KeelStore) {
        orders = store.liveOpenOrders
        completed = store.liveCompletedOrders
        fills = store.liveExecutions
    }
}

@Suite("KeelApp A08 — New Alert window, bell popover and Notifications page")
@MainActor
struct AlertsAndNotificationsTests {
    private func withApp(
        size: CGSize = KeelMetrics.windowDefaultSize,
        _ body: @MainActor (AlertsApp) async throws -> Void
    ) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: TestClock(), effects: .silent(), seedCanonicalData: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let app = AlertsApp(store: store, size: size)
        do {
            try await body(app)
        } catch {
            await app.window.shutdown()
            await store.shutdown()
            throw error
        }
        await app.window.shutdown()
        await store.shutdown()
    }

    /// Types into a field as the keyboard does: the text changes, then the field tells its delegate.
    private func type(_ text: String, into input: NSTextField) {
        input.stringValue = text
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: input)
    }

    private func count(_ text: String?) -> Int? {
        text.flatMap { $0.split(separator: " ").first }.flatMap { Int($0) }
    }

    // MARK: New Alert Window

    @Test("The window is 1180 × 744 and shows every kind of its subject, each with its whole title")
    func windowShowsEveryKind() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            #expect(app.sheet.bodyView.frame.size == CGSize(width: 1_180, height: 744))
            #expect(app.sheet.bodyView.titleLabel.text == "New Alert")
            #expect(app.form.grid.rows.map(\.title) == ["Price", "Today", "Fast Move", "Volume", "Indicators", "Events"])

            await app.openAlertWindow("pos:NVDA")
            let kinds = app.form.grid.rows.flatMap(\.cells).flatMap(\.self)
            #expect(kinds.count == 33)
            #expect(app.form.grid.rows.first?.title == "My Position")
            var frames: [CGRect] = []
            for kind in kinds {
                let button = try #require(app.form.grid.buttonView(kind.id))
                #expect(button.frame.width >= button.fittingWidth.rounded(.down), "\(kind.title) is cut off")
                #expect(app.form.grid.bounds.contains(button.frame))
                #expect(!frames.contains { $0.intersects(button.frame) }, "\(kind.title) covers another button")
                frames.append(button.frame)
            }
        }
    }

    @Test("Arrow keys walk the kinds and the groups, 1 2 3 choose the repeat rule, and the dots are counted again")
    func gridKeysAndRecounting() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            let model = try #require(app.sheet.viewModel)
            let chart = app.sheet.bodyView.previewColumn.chart
            #expect(app.form.grid.buttonView(.risesAbove)?.item?.isSelected == true)
            #expect(chart.series?.level == 190)

            #expect(try await app.press(.right).wasHandled)
            #expect(model.kind == .fallsBelow)
            #expect(app.form.grid.buttonView(.fallsBelow)?.item?.isSelected == true)
            #expect(app.form.grid.buttonView(.risesAbove)?.item?.isSelected == false)
            #expect(chart.series?.level == 180)

            // The candles went below 180 on several days: the rule decides which of those moments sound.
            var filled: [Int] = []
            var moments: [Int] = []
            for (index, digit) in ["1", "2", "3"].enumerated() {
                try await app.press(.letter(digit))
                #expect(app.form.repeatRules.buttons.map { $0.item?.isSelected } == (0..<3).map { $0 == index })
                let marks = try #require(chart.series?.marks)
                filled.append(marks.count { $0.isFilled })
                moments.append(marks.count)
            }
            let counts = app.form.repeatRules.buttons.map { count($0.item?.countText) }
            #expect(counts[0] == 1 && filled[0] == 1)
            #expect(filled[1] == counts[1])
            #expect(filled[0] < filled[1] && filled[1] < filled[2])
            #expect(Set(moments).count == 1, "The rule changes which moments sound, not the moments")
            #expect(app.sheet.bodyView.previewColumn.countLabel.text.contains("\(counts[2] ?? 0) times"))

            try await app.press(.down)
            #expect(app.form.grid.rows[1].cells.joined().contains { $0.id == model.kind })
            try await app.press(.up)
            #expect(app.form.grid.rows[0].cells.joined().contains { $0.id == model.kind })
        }
    }

    @Test("Typing and stepping a number moves the level at once; an unreadable number stays marked and is not saved")
    func typingAndStepping() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            let chart = app.sheet.bodyView.previewColumn.chart
            let field = try #require(app.form.sentence.fieldToken(.value))
            #expect(field.input.stringValue == "190.00")

            type("184", into: field.input)
            #expect(chart.series?.level == 184)
            #expect(chart.series?.marks.contains { $0.isFilled } == true)
            #expect(count(app.form.repeatRules.buttons[2].item?.countText) ?? 0 > 0)

            field.upButton.onPress?(false)
            #expect((chart.series?.level ?? 0) > 184)
            #expect(Double(field.input.stringValue) == chart.series?.level)
            let stepped = chart.series?.level

            let rules = app.store.alertEngineState.rules
            type("18x", into: field.input)
            #expect(field.token?.isValid == false)
            #expect(chart.series?.level == stepped)
            #expect(try await app.press(.return).wasHandled)
            #expect(app.store.overlays.sheet?.id == "alertwin")
            #expect(app.store.alertEngineState.rules == rules)

            type("186.5", into: field.input)
            try await app.press(.return)
            #expect(app.store.overlays.sheet == nil)
            #expect(app.sheet.viewModel == nil)
            #expect(app.store.alertEngineState.rules.count == rules.count + 1)
            #expect(app.store.alertEngineState.rules.last?.chartLevelPrice == 186.5)
        }
    }

    @Test("Ranges, averages and indicators bring their band, their line or their own pane")
    func previewOfOtherKinds() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            let column = app.sheet.bodyView.previewColumn
            let height = column.chart.frame.height

            app.form.grid.buttonView(.entersRange)?.press()
            app.show()
            let low = try #require(column.chart.series?.rangeLow)
            let high = try #require(column.chart.series?.rangeHigh)
            #expect(low < high)
            #expect(app.form.sentence.fieldToken(.low) != nil && app.form.sentence.fieldToken(.high) != nil)
            #expect(app.form.sentence.fieldToken(.value) == nil)

            app.form.grid.buttonView(.movingAverage)?.press()
            app.show()
            #expect(column.chart.series?.overlay.isEmpty == false)
            #expect(column.chart.series?.pane == nil)
            app.form.sentence.picker(.direction)?.onPress?(.zero)
            app.show()
            #expect(app.menus.openTitles.count == 2 && app.menus.checkedTitles.count == 1)
            let other = try #require(app.menus.openTitles.first { !app.menus.checkedTitles.contains($0) })
            #expect(app.menus.choose(other))
            app.show()
            #expect(!app.menus.isOpen)
            #expect(app.form.sentence.picker(.direction)?.title == other)

            app.form.grid.buttonView(.rsi)?.press()
            app.show()
            #expect(column.chart.series?.pane?.referenceLevels == [70])
            #expect(column.chart.frame.height > height)
            #expect(column.legend.frame.maxY <= column.bounds.maxY)

            app.form.grid.buttonView(.newHeadline)?.press()
            app.show()
            #expect(!column.chart.isHidden && column.legend.isHidden)
            #expect(column.chart.series?.marks.isEmpty == true)
            #expect(app.form.repeatRules.buttons.allSatisfy { $0.item?.countText == nil })

            app.store.openAlertWindow(.account)
            app.show()
            #expect(column.chart.isHidden && column.legend.isHidden)
            #expect(!column.placeholderLabel.text.isEmpty)
        }
    }

    @Test("The window understands a symbol, the id of an option contract, positions, an alert to edit, and refuses an index")
    func openingArguments() async throws {
        try await withApp { app in
            let option = try #require(app.store.livePositions.first { $0.contract.kind == .option })
            let requests: [(String?, AlertWindowRequest)] = [
                ("AAPL", .symbol("AAPL")),
                (nil, .symbol(app.store.effectiveTradeSymbol)),
                (option.contract.id, .option(contractId: option.contract.id)),
                ("opt:\(option.id)", .option(contractId: option.contract.id)),
                ("pos:NVDA", .position(id: "NVDA"))
            ]
            for (argument, request) in requests {
                #expect(AlertWindowSheetController.request(for: argument, store: app.store) == request)
                await app.openAlertWindow(argument)
                #expect(app.sheet.viewModel != nil)
                #expect(app.sheet.bodyView.titleLabel.text == "New Alert")
            }
            #expect(app.form.grid.rows.first?.title == "My Position")
            await app.openAlertWindow(option.contract.id)
            #expect(app.form.grid.rows.first?.title == "Option")
            #expect(app.sheet.bodyView.subjectButton.title.hasPrefix("TSLA"))

            app.store.openAlertWindow(.edit(ruleId: "a1"))
            await app.sheet.waitForHistory()
            app.show()
            #expect(app.sheet.bodyView.titleLabel.text == "Edit Alert")
            #expect(app.sheet.bodyView.saveButton.title == "Save Alert")

            await app.openAlertWindow("SPX")
            #expect(app.sheet.viewModel == nil)
            #expect(app.sheet.bodyView.refusalLabel.text == app.store.phraseBook.indexNoAlerts)
            #expect(app.sheet.bodyView.saveButton.isHidden)
            try await app.press(.escape)
            #expect(app.store.overlays.sheet == nil)

            await app.openAlertWindow("pos:GONE")
            #expect(app.store.overlays.sheet == nil)
        }
    }

    @Test("The subject menu changes what the window is about, and Hours and Note are saved with the alert")
    func subjectHoursAndNote() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            app.sheet.bodyView.subjectButton.onPress?(.zero)
            app.show()
            #expect(app.menus.checkedTitles == ["NVDA"])
            // Keys belong to the menu while it is open.
            #expect(app.sheet.viewModel?.kind == .risesAbove)
            try await app.press(.right)
            #expect(app.sheet.viewModel?.kind == .risesAbove)
            #expect(app.menus.choose("My Account"))
            #expect(await app.wait { app.sheet.bodyView.subjectButton.title == "My Account" })
            #expect(app.form.grid.rows.first?.title == "Account")
            #expect(app.sheet.bodyView.previewColumn.chart.isHidden)

            await app.openAlertWindow("NVDA")
            app.form.hoursButton.onPress?(.zero)
            app.show()
            let hours = try #require(app.menus.openTitles.first { !app.menus.checkedTitles.contains($0) })
            #expect(app.menus.choose(hours))
            let chosen = try #require(app.sheet.viewModel?.hours)
            #expect(chosen != .preMarketToAfterHours)
            app.form.noteField.onTextChanged?("Take-profit line")
            await app.sheet.save()
            let saved = try #require(app.store.alertEngineState.rules.last)
            #expect(saved.hours == chosen && saved.note == "Take-profit line")
            #expect(saved.repeatRule == .onlyOnce)
        }
    }

    @Test("A small window scrolls the form and keeps the chart, its words and the buttons whole")
    func smallWindow() async throws {
        try await withApp(size: CGSize(width: 960, height: 600)) { app in
            await app.openAlertWindow("pos:NVDA")
            let body = app.sheet.bodyView
            let column = body.previewColumn
            #expect(app.form.frame.height > (app.form.enclosingScrollView?.contentSize.height ?? .infinity))
            #expect(column.chart.frame.height >= 120)
            #expect(column.legend.frame.maxY <= column.bounds.height)
            #expect(body.saveButton.frame.maxX <= body.bounds.maxX && body.saveButton.frame.maxY <= body.bounds.maxY)
            #expect(!body.footerLabel.isTruncated)
        }
    }

    @Test("An open menu keeps its keys, Escape closes only the menu, and Return on a button that has the keyboard is the button's")
    func keysOfMenusAndButtons() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            #expect(try !app.menus.hasKey(app.event(.return)))
            app.form.hoursButton.onPress?(.zero)
            app.show()
            #expect(app.menus.isOpen)
            #expect(try app.menus.hasKey(app.event(.return)))
            #expect(try app.menus.hasKey(app.event(.down)))
            #expect(try !app.menus.hasKey(app.event(.escape)))
            #expect(try !app.menus.hasKey(app.event(.letter("l"), modifiers: .command)))
            try await app.press(.escape)
            #expect(!app.menus.isOpen)
            #expect(app.store.overlays.sheet?.id == "alertwin")

            let count = app.store.alertEngineState.rules.count
            app.keyboard.give(to: app.sheet.bodyView.cancelButton)
            try await app.press(.return)
            #expect(app.store.overlays.sheet?.id == "alertwin" && app.store.alertEngineState.rules.count == count)
            app.sheet.bodyView.reclaimKeys()

            #expect(AlertsCoordinator.isControlOfAlerts(app.sheet.bodyView.cancelButton))
            #expect(!AlertsCoordinator.isControlOfAlerts(app.sheet.bodyView))
            #expect(!AlertsCoordinator.isControlOfAlerts(KeelButton(title: "Elsewhere")))
            try await app.press(.escape)
            #expect(app.store.overlays.sheet == nil)
        }
    }

    @Test("A double click on Add Alert adds one alert")
    func addsOnce() async throws {
        try await withApp { app in
            await app.openAlertWindow("NVDA")
            let before = app.store.alertEngineState.rules.count
            let clicks = (0..<2).map { _ in Task { await app.sheet.save() } }
            for click in clicks {
                await click.value
            }
            app.show()
            #expect(app.store.alertEngineState.rules.count == before + 1)
            #expect(app.store.overlays.sheet == nil)
        }
    }

    // MARK: Launch

    @Test("The alerts' view model runs from the start of the app: an alert on an indicator gets its bars without the bell being opened")
    func alertsAreFedFromLaunch() async throws {
        try await withApp { app in
            await app.openAlertWindow("AMD")
            app.form.grid.buttonView(.rsi)?.press()
            await app.sheet.save()
            #expect(app.store.overlays.popover == nil)
            #expect(app.store.navigation.page != .notifications)
            #expect(await app.wait { !app.store.needsAlertBarChange })
            #expect(app.store.liveBarsBySeries.keys.contains { $0.symbol == "AMD" })
        }
    }

    // MARK: Bell

    @Test("Edit in the bell opens the same alert, keeps its id, and the bell shows the new level")
    func editRoundTrip() async throws {
        try await withApp { app in
            app.openBell(.alerts)
            let row = try #require(app.popover.alertsTab.alertRows.first)
            #expect(row.sentenceLabel.text == "NVDA rises above 190.00")
            row.editButton.onAction?()
            #expect(await app.wait { app.store.overlays.sheet?.id == "alertwin" })
            #expect(app.store.overlays.popover == nil)
            await app.sheet.waitForHistory()
            app.show()
            #expect(app.sheet.bodyView.titleLabel.text == "Edit Alert")

            let field = try #require(app.form.sentence.fieldToken(.value))
            #expect(field.input.stringValue == "190.00")
            type("195", into: field.input)
            try await app.press(.letter("2"))
            await app.sheet.save()
            #expect(app.rule("a1")?.chartLevelPrice == 195)
            #expect(app.rule("a1")?.repeatRule == .onceADay)
            #expect(app.store.alertEngineState.rules.count == 3)

            app.openBell(.alerts)
            #expect(app.popover.alertsTab.alertRows.first?.sentenceLabel.text == "NVDA rises above 195.00")
        }
    }

    @Test("Deleting an alert leaves a note with Undo in its place and touches neither orders nor fills")
    func deleteAlertAndUndo() async throws {
        try await withApp { app in
            let trades = Trades(app.store)
            #expect(!trades.orders.isEmpty && !trades.fills.isEmpty)
            app.openBell(.alerts)
            let tab = app.popover.alertsTab
            tab.alertRows.first?.deleteButton.onAction?()
            #expect(await app.wait { tab.alertRows.count == 2 && tab.note.bar != nil })
            #expect(app.store.alertEngineState.rules.map(\.id) == ["a2", "a3"])
            #expect(tab.note.bar?.model.text == "Alert deleted: NVDA rises above 190.00.")

            tab.note.bar?.onUndo?()
            #expect(await app.wait { tab.alertRows.count == 3 && tab.note.bar == nil })
            #expect(app.store.alertEngineState.rules.map(\.id) == ["a1", "a2", "a3"])
            #expect(Trades(app.store) == trades)
        }
    }

    @Test("The switch pauses an alert and its pencil and trash stay; quiet time puts a slash on the bell")
    func switchAndQuiet() async throws {
        try await withApp { app in
            app.openBell(.alerts)
            let tab = app.popover.alertsTab
            let row = try #require(tab.alertRows.first)
            row.onSwitch.onToggle?(false)
            #expect(await app.wait { row.row?.isOn == false })
            #expect(app.rule("a1")?.isEnabled == false)
            #expect(row.stateLabel.text.hasPrefix("Off"))
            #expect(!row.editButton.isHidden && !row.deleteButton.isHidden)
            row.onSwitch.onToggle?(true)
            #expect(await app.wait { row.row?.isOn == true })
            #expect(app.rule("a1")?.isEnabled == true)

            #expect(tab.statusLabel.isHidden || tab.statusLabel.text.isEmpty)
            tab.quietButton.onPress?(.zero)
            app.show()
            let quiet = try #require(app.menus.openTitles.first { !app.menus.checkedTitles.contains($0) })
            #expect(app.menus.choose(quiet))
            #expect(await app.wait { !tab.statusLabel.text.isEmpty })
            #expect(app.model.bell.isQuiet)
        }
    }

    @Test("Move Level: Escape leaves only the field, Return moves the alert")
    func moveLevel() async throws {
        try await withApp { app in
            app.openBell(.alerts)
            app.model.beginMovingLevel(of: "a1")
            app.show()
            let row = try #require(app.popover.alertsTab.alertRows.first)
            #expect(!row.levelField.isHidden)
            let editing = { (key: ShortcutKey) in KeyInputEvent(key: key, isEditingText: true) }
            #expect(await app.window.alertsCoordinator.handleKey(editing(.escape)) != nil)
            #expect(app.model.levelEditor == nil && app.store.overlays.popover != nil)

            app.model.beginMovingLevel(of: "a1")
            app.model.typeLevel("19x")
            app.show()
            #expect(!row.saveLevelButton.isEnabled)
            app.model.typeLevel("197.5")
            #expect(await app.window.alertsCoordinator.handleKey(editing(.return)) != nil)
            app.show()
            #expect(app.rule("a1")?.chartLevelPrice == 197.5)
            #expect(row.levelField.isHidden)
        }
    }

    @Test("Escape leaves the level's field even when a click took the keyboard away, and a closed popover forgets the level")
    func levelWithoutTheKeyboard() async throws {
        try await withApp { app in
            app.openBell(.alerts)
            app.model.beginMovingLevel(of: "a1")
            app.show()
            let row = try #require(app.popover.alertsTab.alertRows.first)
            app.popover.reclaimKeys()
            try await app.press(.escape)
            #expect(row.levelField.isHidden)
            #expect(app.model.isPopoverOpen)

            app.model.beginMovingLevel(of: "a1")
            app.show()
            app.window.bellPopoverController.popoverView.onCancel?()
            app.show()
            #expect(!app.model.isPopoverOpen)
            #expect(app.model.levelEditor == nil)
            #expect(app.rule("a1")?.chartLevelPrice == 190)

            // Without its field on the screen, Escape belongs to the page behind.
            app.openBell(.alerts)
            #expect(row.levelField.isHidden)
            try await app.press(.escape)
            #expect(!app.model.isPopoverOpen)
        }
    }

    @Test("A click leaves the keyboard with the popover, and a field that goes away gives it back")
    func keyboardOfThePopover() async throws {
        try await withApp { app in
            app.openBell(.alerts)
            #expect(await app.wait { app.keyboard.owner === app.popover })

            // The row stands for the next alert as soon as its own is deleted: its trash must not keep the keyboard.
            let row = try #require(app.popover.alertsTab.alertRows.first)
            let next = try #require(app.popover.alertsTab.alertRows.dropFirst().first?.row?.id)
            app.keyboard.give(to: row.deleteButton)
            row.deleteButton.onAction?()
            #expect(app.keyboard.owner === app.popover)
            #expect(await app.wait { row.row?.id == next })

            app.model.beginMovingLevel(of: next)
            app.show()
            #expect(app.keyboard.owner?.isDescendant(of: row.levelField) == true)
            try await app.press(.escape)
            #expect(app.keyboard.owner === app.popover)

            #expect(await app.wait { app.popover.alertsTab.note.bar != nil })
            let undo = try #require(app.popover.alertsTab.note.bar)
            app.keyboard.give(to: undo)
            undo.onUndo?()
            #expect(app.keyboard.owner === app.popover)
            #expect(await app.wait { row.row?.id != next })

            app.store.closePopover()
            app.show()
            #expect(app.keyboard.owner === app.window.workspaceRootView)
        }
    }

    @Test("PRF-alerts-14: the line with Undo is in sight when the last alert of a long list is deleted")
    func undoInALongList() async throws {
        try await withApp { app in
            for index in 0..<30 {
                try await app.store.addOrReplaceAlertRule(try AlertRule(
                    id: "long-\(index)", subject: .symbol(try Contract.stock("NVDA")), condition: .priceAbove(300 + Double(index)), createdAt: app.store.clock.now
                ))
            }
            app.openBell(.alerts)
            app.show()
            let (popover, tab) = (app.popover, app.popover.alertsTab)
            #expect(popover.alertsScroll.documentView.map { $0.bounds.height > popover.alertsScroll.bounds.height } == true, "The list is longer than its place.")
            let last = try #require(tab.alertRows.last { !$0.isHidden && $0.row != nil })
            last.scrollToVisible(last.bounds)
            last.deleteButton.onAction?()
            #expect(await app.wait { tab.note.bar != nil })
            app.show()
            let bar = try #require(tab.note.bar)
            #expect(bar.visibleRect.height >= bar.bounds.height - 0.5 && !bar.isHiddenOrHasHiddenAncestor, "\(bar.visibleRect)")
            #expect(tab.note.frame.maxY <= popover.alertsScroll.frame.minY + 0.5 || tab.note.frame.minY >= popover.alertsScroll.frame.maxY - 0.5)
        }
    }

    @Test("The New Alert window gives the keyboard back to the page it was opened from, and the page to the app")
    func keyboardOfWindowAndPage() async throws {
        try await withApp { app in
            await app.store.navigate(to: .notifications)
            app.show()
            #expect(await app.wait { app.keyboard.owner === app.page })

            await app.openAlertWindow("NVDA")
            #expect(await app.wait { app.keyboard.owner === app.sheet.bodyView })
            #expect(app.form.focusNote())
            #expect(app.keyboard.owner?.isDescendant(of: app.form.noteField) == true)
            try await app.press(.escape)
            #expect(app.store.overlays.sheet == nil)
            #expect(app.keyboard.owner === app.page)

            // Something else that has taken the keyboard in the meantime keeps it.
            await app.openAlertWindow("NVDA")
            #expect(await app.wait { app.keyboard.owner === app.sheet.bodyView })
            let other = app.window.sidebarViewController.view
            app.keyboard.give(to: other)
            app.store.closeSheet("alertwin")
            app.show()
            #expect(app.keyboard.owner === other)

            app.page.reclaimKeys()
            await app.store.navigate(to: .portfolio)
            app.show()
            #expect(app.keyboard.owner === app.window.workspaceRootView)
        }
    }

    @Test("Mark All Read stands beside the chips, and below them in a language that needs the room")
    func chipsLine() async throws {
        try await withApp { app in
            app.openBell()
            let mark = app.popover.markAllButton
            #expect(app.popover.chips.allSatisfy { $0.frame.midY == mark.frame.midY })
            for language in AppLanguageChoice.allCases {
                try await app.store.setLanguage(language)
                app.show()
                let controls: [NSView] = app.popover.chips + [mark]
                for (index, control) in controls.enumerated() {
                    #expect(app.popover.bounds.contains(control.frame), "\(language)")
                    #expect(controls[(index + 1)...].allSatisfy { !$0.frame.intersects(control.frame) }, "\(language)")
                }
                #expect(!app.popover.tabs.frame.intersects(app.popover.settingsButton.frame), "\(language)")
                #expect(mark.frame.maxY <= app.popover.listScroll.frame.minY, "\(language)")
            }
        }
    }

    @Test("The chips filter the list, Mark All Read clears the badge, and a row's time replays its moment")
    func popoverList() async throws {
        try await withApp { app in
            app.openBell()
            let all = app.popover.list.groups.flatMap(\.rows)
            #expect(app.popover.chips.map(\.title) == ["All", "Unread", "Trading", "Connection"])
            app.popover.chips[1].onSelect?()
            app.show()
            let unread = app.popover.list.groups.flatMap(\.rows)
            #expect(unread.count == 3 && all.count > unread.count)
            #expect(unread.allSatisfy { $0.isUnread })

            app.popover.markAllButton.trigger()
            #expect(await app.wait { app.popover.list.groups.isEmpty })
            #expect(app.store.notificationBadge.unreadCount == 0)
            #expect(app.popover.list.emptyLabel.text == "Everything is read.")
            #expect(!app.popover.markAllButton.isEnabled)

            app.popover.chips[0].onSelect?()
            app.show()
            let fill = try #require(all.first { $0.kind == .fill })
            app.popover.list.rowView(fill.id)?.timeLink.onPress?()
            #expect(await app.wait { app.store.replayEngine.isReplaying })
            #expect(app.store.navigation.page != .notifications || app.store.overlays.popover == nil)
        }
    }

    @Test("Down and Return in the popover open what the row is about; See All opens the page")
    func popoverKeys() async throws {
        try await withApp { app in
            app.openBell()
            try await app.press(.down)
            let first = try #require(app.popover.list.groups.first?.rows.first?.id)
            #expect(app.model.selectedId == first)
            #expect(app.popover.list.rowView(first)?.row.isSelected == true)
            try await app.press(.down)
            #expect(app.model.selectedId != first)
            try await app.press(.up)
            #expect(app.model.selectedId == first)
            try await app.press(.escape)
            #expect(app.store.overlays.popover == nil)

            app.openBell()
            app.popover.seeAllButton.trigger()
            #expect(await app.wait { app.store.navigation.page == .notifications })
            #expect(app.store.overlays.popover == nil)
        }
    }

    // MARK: Page

    @Test("The page opens on Needs Action; Return fixes the rejected order; I've Handled It takes it off, with Undo")
    func needsAction() async throws {
        try await withApp { app in
            let trades = Trades(app.store)
            await app.store.navigate(to: .notifications)
            app.show()
            #expect(app.page.categories.rows.first?.item?.isSelected == true)
            #expect(app.page.categories.rows.first?.item?.countText == "2")
            #expect(app.page.reader.reader?.needsAction == true)

            let rows = app.page.list.groups.flatMap(\.rows)
            let rejected = try #require(rows.first { $0.kind == .reject })
            while app.model.shownId != rejected.id {
                let before = app.model.shownId
                try await app.press(.down)
                try #require(app.model.shownId != before)
            }
            #expect(app.page.reader.titleLabel.text.hasPrefix("Order rejected"))
            #expect(app.page.reader.actionButtons.map(\.title) == ["Fix and Send Again…", "I’ve Handled It"])

            try await app.press(.return)
            #expect(app.store.overlays.sheet?.id == "orderWindow")
            #expect(app.store.effectiveTradeSymbol == "AAPL")
            app.store.closeSheet("orderWindow")
            await app.store.navigate(to: .notifications)
            await app.model.select(rejected.id)
            app.show()

            app.page.reader.actionButtons.last?.trigger()
            // The store takes the entry off first and offers Undo a moment later.
            #expect(await app.wait { app.page.categories.rows.first?.item?.countText == "1" && app.page.note.bar != nil })
            #expect(app.page.list.rowView(rejected.id) == nil)
            #expect(await app.wait { app.page.note.bar != nil })
            app.page.note.bar?.onUndo?()
            #expect(await app.wait { app.page.categories.rows.first?.item?.countText == "2" })
            #expect(app.page.list.rowView(rejected.id) != nil)
            #expect(Trades(app.store) == trades)
        }
    }

    @Test("U marks read or unread, Delete deletes with one note on the page, and the trade stays")
    func pageKeys() async throws {
        try await withApp { app in
            let trades = Trades(app.store)
            await app.store.navigate(to: .notifications)
            app.model.chooseCategory(.all)
            app.show()
            let ids = app.page.list.groups.flatMap(\.rows).map(\.id)
            let shown = try #require(app.model.shownId)
            let wasUnread = app.page.list.rowView(shown)?.row.isUnread
            try await app.press(.letter("u"))
            #expect(app.page.list.rowView(shown)?.row.isUnread != wasUnread)

            try await app.press(.delete)
            #expect(app.page.list.groups.flatMap(\.rows).map(\.id) == ids.filter { $0 != shown })
            #expect(app.page.note.bar != nil)
            // The page shows the note itself: the strip above the pages has none.
            #expect(app.window.bannerAndNoteBarView.frame.height == 0 || app.window.bannerAndNoteBarView.isHidden)
            #expect(Trades(app.store) == trades)
            app.page.note.bar?.onUndo?()
            #expect(await app.wait { app.page.list.groups.flatMap(\.rows).map(\.id) == ids })
        }
    }

    @Test("Categories filter the list, an empty one offers Show All, and an alert shows the stock on its day")
    func categoriesAndSparkline() async throws {
        try await withApp { app in
            await app.store.navigate(to: .notifications)
            app.show()
            let price = try #require(app.page.categories.rows.first { $0.item?.title == "Price Alerts" })
            price.press()
            app.show()
            let rows = app.page.list.groups.flatMap(\.rows)
            #expect(rows.count == 2 && rows.allSatisfy { $0.kind == .priceAlert })
            #expect(await app.wait { app.page.reader.sparkline.sparkline != nil })
            #expect(!app.page.reader.sparkline.isHidden)
            #expect(app.page.reader.sparkline.sparkline?.caption == "NVDA that day · alert at 183.00")
            #expect(app.page.reader.sparkline.frame.width == NotificationReaderView.contentWidth(forWidth: app.page.readerScroll.frame.width))

            for row in rows { await app.model.delete(row.id) }
            app.show()
            #expect(app.page.list.groups.isEmpty)
            #expect(!app.page.list.showAllButton.isHidden)
            app.page.list.showAllButton.trigger()
            app.show()
            #expect(app.model.category == .all)
            #expect(app.page.list.groups.count > 1)
        }
    }

    @Test("Below 900 points the categories become a pop-up above the list")
    func narrowPage() async throws {
        try await withApp(size: CGSize(width: 1_080, height: 700)) { app in
            await app.store.navigate(to: .notifications)
            app.show()
            #expect(app.page.bounds.width < 900)
            #expect(app.page.categories.enclosingScrollView?.isHidden == true)
            #expect(!app.page.categoryButton.isHidden)
            app.page.categoryButton.onPress?(.zero)
            app.show()
            #expect(app.menus.openTitles.count == app.page.categories.rows.count)
            let fills = try #require(app.menus.openTitles.first { $0.hasPrefix("Fills") })
            #expect(app.menus.choose(fills))
            app.show()
            #expect(app.page.categoryButton.title == "Fills")
            #expect(app.page.list.groups.flatMap(\.rows).allSatisfy { $0.kind == .fill })

            // The longest name of a category leaves the gap before Mark All Read as well.
            for language in AppLanguageChoice.allCases {
                try await app.store.setLanguage(language)
                app.show()
                let longest = try #require(app.page.categories.rows.compactMap(\.item).max { $0.title.count < $1.title.count })
                app.model.chooseCategory(longest.id)
                app.show()
                let button = app.page.categoryButton.frame.insetBy(dx: -5, dy: 0)
                #expect(!button.intersects(app.page.markAllButton.frame), "\(language)")
            }
        }
    }

    @Test("The menu of a row does what its buttons do")
    func rowMenu() async throws {
        try await withApp { app in
            await app.store.navigate(to: .notifications)
            app.show()
            let row = try #require(app.page.list.groups.first?.rows.first)
            app.page.list.rowView(row.id)?.onOpenMenu?(CGPoint(x: 40, y: 20))
            app.show()
            #expect(app.menus.openTitles.contains("I’ve Handled It"))
            #expect(app.menus.openTitles.last == "Delete Notification")
            #expect(app.page.list.rowView(row.id)?.isMenuTarget == true)
            #expect(app.menus.choose("Delete Notification"))
            #expect(await app.wait { app.page.list.rowView(row.id) == nil })
            #expect(!app.menus.isOpen)
        }
    }
}
