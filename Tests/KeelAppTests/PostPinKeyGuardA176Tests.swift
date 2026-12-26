import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

/// A176: After an unlock by PIN, keys do nothing until the hand has rested for 0.3 s, and never longer than 1 s after
/// the unlock. Held keys from before or during the window do nothing until released. Command-Q alone still quits.
@Suite("KeelApp A176 — Post-PIN Key Guard")
@MainActor
struct PostPinKeyGuardA176Tests {

    // MARK: - Helpers

    /// Captures real AppKit `terminate:` calls triggered by `Command-Q` through `mainMenu.performKeyEquivalent`
    /// without ever quitting the test process.
    @MainActor
    private final class QuitCountingDelegate: NSObject, NSApplicationDelegate {
        var quitCount = 0

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            quitCount += 1
            return .terminateCancel
        }
    }

    private func withQuitSpy<T>(_ body: @MainActor (QuitCountingDelegate) async throws -> T) async throws -> T {
        OffscreenRenderer.prepareHeadlessApplication()
        let previous = NSApp.delegate
        let spy = QuitCountingDelegate()
        NSApp.delegate = spy
        defer { NSApp.delegate = previous }
        return try await body(spy)
    }

    /// Creates a real key `NSEvent` targeted at `window` with an explicit timestamp (defaults to `user.clock.uptime`).
    private func makeKeyEvent(
        _ type: NSEvent.EventType,
        key: Key,
        modifiers: NSEvent.ModifierFlags = [],
        in window: NSWindow,
        at timestamp: TimeInterval,
        isRepeat: Bool = false
    ) -> NSEvent {
        let flags = modifiers.union(Self.ownModifiers(of: key))
        let isShifted = flags.contains(.shift)
        let chars = Self.characters(of: key, isShifted: isShifted)
        guard let event = NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: flags,
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: chars,
            isARepeat: isRepeat,
            keyCode: key.code
        ) else {
            fatalError("Failed to create key event for \(key)")
        }
        return event
    }

    private static func ownModifiers(of key: Key) -> NSEvent.ModifierFlags {
        switch key.code {
        case 123, 124, 125, 126: return [.function, .numericPad]
        case 76: return .numericPad
        case 115, 116, 117, 119, 121: return .function
        default: return []
        }
    }

    private static func characters(of key: Key, isShifted: Bool) -> String {
        switch key.code {
        case 36: return "\r"
        case 76: return "\u{3}"
        case 53: return "\u{1B}"
        case 49: return " "
        case 48: return isShifted ? "\u{19}" : "\t"
        case 51: return "\u{7F}"
        case 117: return UnicodeScalar(NSDeleteFunctionKey).map(String.init) ?? ""
        case 126: return UnicodeScalar(NSUpArrowFunctionKey).map(String.init) ?? ""
        case 125: return UnicodeScalar(NSDownArrowFunctionKey).map(String.init) ?? ""
        case 123: return UnicodeScalar(NSLeftArrowFunctionKey).map(String.init) ?? ""
        case 124: return UnicodeScalar(NSRightArrowFunctionKey).map(String.init) ?? ""
        default:
            let base = key.description
            return isShifted ? base.uppercased() : base
        }
    }

    /// Opens Keel with the test clock injected as the guard's event clock so explicit `clock.uptime` timestamps
    /// use the exact same reckoning as production `ProcessInfo.processInfo.systemUptime`.
    private func opensGuardedKeel(
        log: LogWriter? = nil,
        _ work: @MainActor (AppUser) async throws -> Void
    ) async throws {
        try await AppUser.opensKeel(log: log) { user in
            user.store.postPinKeyGuard.eventClockNow = { [clock = user.clock] in clock.uptime }
            try await work(user)
        }
    }

    /// Sends a real key down (and optionally key up) through the real window (`performKeyEquivalent` + `mainMenu`
    /// for shortcuts, and `sendEvent` as AppKit delivers events) at an explicit timestamp.
    /// Never sends `.keyUp` when `.command` is held, matching macOS (`NSApplication` consumes keyUp under Command).
    private func deliverKey(
        _ key: Key,
        modifiers: NSEvent.ModifierFlags = [],
        to window: NSWindow,
        menu: NSMenu,
        at timestamp: TimeInterval,
        isRepeat: Bool = false,
        release: Bool = true
    ) async {
        let down = makeKeyEvent(.keyDown, key: key, modifiers: modifiers, in: window, at: timestamp, isRepeat: isRepeat)
        let isShortcut = !down.modifierFlags.isDisjoint(with: [.command, .control])
        await withCheckedContinuation { continuation in
            EventDelivery.onRunLoop {
                let taken = isShortcut && (window.performKeyEquivalent(with: down) || menu.performKeyEquivalent(with: down))
                if !taken {
                    window.sendEvent(down)
                }
                continuation.resume()
            }
        }
        if release && !modifiers.contains(.command) {
            let up = makeKeyEvent(.keyUp, key: key, modifiers: modifiers, in: window, at: timestamp)
            await withCheckedContinuation { continuation in
                EventDelivery.onRunLoop {
                    window.sendEvent(up)
                    continuation.resume()
                }
            }
        }
    }

    /// Sends a bare `.keyUp` through `window.sendEvent`.
    private func releaseKey(
        _ key: Key,
        modifiers: NSEvent.ModifierFlags = [],
        in window: NSWindow,
        at timestamp: TimeInterval
    ) async {
        let up = makeKeyEvent(.keyUp, key: key, modifiers: modifiers, in: window, at: timestamp)
        await withCheckedContinuation { continuation in
            EventDelivery.onRunLoop {
                window.sendEvent(up)
                continuation.resume()
            }
        }
    }

    /// Types the 6-character PIN `"123456"` through `window.sendEvent` at `user.clock.uptime`, waiting for unlock.
    private func unlockWithPIN(user: AppUser, releaseLastKey: Bool = true) async {
        let digits: [Key] = ["1", "2", "3", "4", "5", "6"]
        for (idx, digit) in digits.enumerated() {
            let isLast = idx == digits.count - 1
            await deliverKey(
                digit,
                to: user.window,
                menu: user.menuController.mainMenu,
                at: user.clock.uptime,
                release: !isLast || releaseLastKey
            )
            if !isLast {
                await user.settle()
            }
        }
        #expect(await user.waits { !user.store.isLocked })
        await user.settle()
    }

    /// Locks Keel via `store.lockWorkspace()` and waits for the lock cover.
    private func lockKeel(_ user: AppUser) async {
        _ = await user.store.lockWorkspace()
        #expect(await user.waits { user.store.isLocked })
        await user.settle()
    }

    /// Opens both a popped-out `ChartsWindow` (`semis`) and `Settings` (`AuxiliaryWindow`) behind the lock.
    private func openChartAndSettingsBehindLock(
        _ user: AppUser
    ) async throws -> (chartWindow: ChartsWindow, settingsWindow: AuxiliaryWindow) {
        user.controller.chartsPageViewController.isMainWindowShown = true
        #expect(await user.store.popOutChartsSet(id: "semis"))
        await user.settle()
        let chartWindow = try #require(
            user.controller.chartsPageViewController.popOutWindows["semis"]?.window as? ChartsWindow
        )
        user.store.openSettings(pane: .general)
        let settingsWindow = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
        await user.settle()
        return (chartWindow, settingsWindow)
    }

    // MARK: - 1. Swallowed keys right after 6th PIN char on every page + auxiliary/chart/peek windows

    @Test("Right after PIN unlock on every page with chart & Settings open behind lock, all keys except Command-Q do nothing",
          arguments: [WorkspacePageId.portfolio, .trade, .charts, .history, .notifications])
    func swallowedKeysOnEveryPageAfterPINUnlock(page: WorkspacePageId) async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            let (chartWin, settingsWin) = try await openChartAndSettingsBehindLock(user)
            await user.store.navigate(to: page)
            await user.settle()
            if page == .portfolio {
                try await user.click(.row("AAPL", in: PortfolioTableView.self))
            } else if page == .trade {
                try await user.click(.row("AAPL", in: ListPaneView.self))
            }
            await user.settle()

            let pageBefore = user.store.navigation.page
            let symbolBefore = user.store.navigation.activeSymbol
            let selectionBefore = user.store.selection
            let sidebarBefore = user.store.settings.showSidebar

            await lockKeel(user)
            await unlockWithPIN(user: user)

            let activityBefore = user.controller.lockScreenCoverView.recordedActivityCount
            let tUnlock = user.clock.uptime

            let swallowedBatch: [(Key, NSEvent.ModifierFlags)] = [
                ("7", []), ("b", []), ("s", []), ("a", []),
                (.return, []), (.escape, []), (.space, []),
                (.up, []), (.down, []), (.left, []), (.right, []), (.tab, []),
                ("1", .command), ("2", .command), ("w", .command), (",", .command), ("l", .command),
                ("s", [.control, .command]), (.tab, .control), (.left, .option)
            ]
            for (index, item) in swallowedBatch.enumerated() {
                // Space presses by 10 ms so the whole burst stays well inside the 0.3 s rest / 1 s cap.
                let t = tUnlock + Double(index) * 0.01
                await deliverKey(item.0, modifiers: item.1, to: user.window, menu: user.menuController.mainMenu, at: t)
            }
            await user.settle()

            #expect(user.store.navigation.page == pageBefore, "page changed on \(page)")
            #expect(user.store.navigation.activeSymbol == symbolBefore, "symbol changed on \(page)")
            #expect(user.store.selection == selectionBefore, "selection changed on \(page)")
            #expect(user.store.settings.showSidebar == sidebarBefore, "Control-Command-S toggled sidebar on \(page)")
            #expect(user.draft == nil, "order window opened on \(page)")
            #expect(!user.sees(.kind(OrderFormView.self)), "order form appeared on \(page)")
            #expect(!user.store.overlays.isPeekOpen, "Peek opened on \(page)")
            #expect(!user.store.isLocked, "Command-L re-locked on \(page)")
            #expect(user.store.overlays.popover == nil, "popover opened on \(page)")
            #expect(user.store.overlays.sheet == nil, "sheet opened on \(page)")
            #expect(user.store.auxiliaryWindow("settings") != nil, "Settings closed on \(page)")
            #expect(user.controller.chartsPageViewController.popOutWindows["semis"]?.window === chartWin, "chart window closed on \(page)")
            #expect(user.controller.lockScreenCoverView.recordedActivityCount == activityBefore, "swallowed keys counted as activity on \(page)")

            // Also verify the shared guard protects Settings (AuxiliaryWindow) and ChartsWindow directly.
            let tOther = tUnlock + 0.25
            await deliverKey("b", to: chartWin, menu: user.menuController.mainMenu, at: tOther)
            await deliverKey("w", modifiers: .command, to: chartWin, menu: user.menuController.mainMenu, at: tOther + 0.01)
            await deliverKey(.escape, to: settingsWin, menu: user.menuController.mainMenu, at: tOther + 0.02)
            await deliverKey("w", modifiers: .command, to: settingsWin, menu: user.menuController.mainMenu, at: tOther + 0.03)
            await user.settle()

            #expect(user.draft == nil, "B in ChartsWindow opened order window")
            #expect(user.store.auxiliaryWindow("settings") != nil, "Esc/Cmd-W closed Settings window")
            #expect(user.controller.chartsPageViewController.popOutWindows["semis"] != nil, "Cmd-W closed ChartsWindow")
            #expect(user.controller.lockScreenCoverView.recordedActivityCount == activityBefore)
        }
    }

    @Test("Swallowed keys never type into an already focused text field in the main window or Settings")
    func swallowedKeysNeverTypeIntoFocusedField() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            // Focus an editable text field inside the Order Window sheet before locking.
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("10")
            #expect(user.keyboardOwner.isEditingText)
            #expect(user.keyboardOwner.text == "10")

            await lockKeel(user)
            await unlockWithPIN(user: user)

            let tUnlock = user.clock.uptime
            for (idx, key) in ([Key("9"), "8", "b", .return, .escape, .tab, .delete] as [Key]).enumerated() {
                await deliverKey(key, to: user.window, menu: user.menuController.mainMenu, at: tUnlock + Double(idx) * 0.02)
            }
            await user.settle()

            #expect(user.sees(.kind(OrderFormView.self)), "Escape must not close the Order Window during guard")
            #expect(user.draft?.quantity == 10, "Swallowed digits must not alter quantity field")
            if user.keyboardOwner.isEditingText {
                #expect(user.keyboardOwner.text == "10", "Swallowed keys must not type into focused text field")
            }

            // Also verify a focused text field inside Settings (AuxiliaryWindow) gets no text during the guard.
            user.store.openSettings(pane: .trading)
            let settingsWin = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.turns(to: settingsWin)
            let field = try #require(
                user.sight.views(of: NSTextField.self)
                    .compactMap { $0 as? NSTextField }
                    .first(where: { $0.isEditable && !$0.isHidden })
            )
            #expect(settingsWin.makeFirstResponder(field))
            let beforeText = field.stringValue

            await user.turns(to: try #require(user.controller.window))
            await lockKeel(user)
            await unlockWithPIN(user: user)
            await user.turns(to: settingsWin)
            #expect(settingsWin.makeFirstResponder(field))

            let tSettings = user.clock.uptime
            await deliverKey("7", to: settingsWin, menu: user.menuController.mainMenu, at: tSettings + 0.05)
            await deliverKey("9", to: settingsWin, menu: user.menuController.mainMenu, at: tSettings + 0.10)
            await user.settle()
            let currentText = field.currentEditor()?.string ?? field.stringValue
            #expect(currentText == beforeText, "Swallowed keys must not type into Settings text field")
        }
    }

    @Test("Shared guard also swallows keys routed to a floating PeekFloatingPanel")
    func sharedGuardCoversPeekFloatingPanel() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            user.store.floatPeek(to: PeekPanelPoint(x: 260, y: 180))
            await user.settle()
            let panel = user.controller.peekContainerController.ensureFloatingPanel(inHostWindow: user.window)

            @MainActor final class RouteCounter { var count = 0 }
            let counter = RouteCounter()
            panel.onRouteKeyDown = { _ in
                MainActor.assumeIsolated {
                    counter.count += 1
                    return true
                }
            }
            defer { panel.onRouteKeyDown = nil }

            await lockKeel(user)
            await unlockWithPIN(user: user)

            let t0 = user.clock.uptime
            let activityBefore = user.controller.lockScreenCoverView.recordedActivityCount
            await deliverKey("b", to: panel, menu: user.menuController.mainMenu, at: t0 + 0.05)
            await deliverKey(.escape, to: panel, menu: user.menuController.mainMenu, at: t0 + 0.10)
            await deliverKey("1", modifiers: .command, to: panel, menu: user.menuController.mainMenu, at: t0 + 0.15)
            await user.settle()

            #expect(counter.count == 0, "PeekFloatingPanel must swallow keys during post-PIN guard")
            #expect(user.store.overlays.isPeekOpen)
            #expect(user.controller.lockScreenCoverView.recordedActivityCount == activityBefore)

            // After 0.31 s rest from the last swallowed key (0.15 + 0.31 = 0.46), panel routes keys again.
            user.clock.advance(by: .milliseconds(460))
            await deliverKey("b", to: panel, menu: user.menuController.mainMenu, at: t0 + 0.46)
            await user.settle()
            #expect(counter.count == 1, "PeekFloatingPanel must accept keys after 0.3 s rest")
        }
    }

    // MARK: - 2. Keys pressed WHILE PIN is still being checked (queued in store.keyAnswers)

    @Test("Keys pressed during async PIN verification (queued in keyAnswers) are dropped by their own event time")
    func keysQueuedDuringAsyncPINCheckAreDropped() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            let (chartWin, _) = try await openChartAndSettingsBehindLock(user)
            await lockKeel(user)

            // Enter the first 5 PIN characters and settle.
            for ch in [Key("1"), "2", "3", "4", "5"] {
                await deliverKey(ch, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
                await user.settle()
            }
            #expect(user.store.isLocked)

            // Send the 6th PIN character AND immediately queue extra keys + shortcuts in the same run-loop turn
            // while the async PIN verification is still running (`store.keyAnswers.isAnswering == true`).
            let t0 = user.clock.uptime
            let queuedKeys: [(Key, NSEvent.ModifierFlags, TimeInterval)] = [
                ("7", [], t0 + 0.01),
                ("b", [], t0 + 0.02),
                ("s", [], t0 + 0.03),
                (.return, [], t0 + 0.04),
                (.escape, [], t0 + 0.05),
                (.space, [], t0 + 0.06),
                (.down, [], t0 + 0.07),
                (.tab, [], t0 + 0.08),
                ("2", .command, t0 + 0.09),
                ("w", .command, t0 + 0.10),
                (",", .command, t0 + 0.11),
                ("l", .command, t0 + 0.12),
            ]

            await withCheckedContinuation { continuation in
                EventDelivery.onRunLoop { [window = user.window, menu = user.menuController.mainMenu] in
                    let sixth = self.makeKeyEvent(.keyDown, key: "6", in: window, at: t0)
                    window.sendEvent(sixth)
                    #expect(user.store.keyAnswers.isAnswering, "6th PIN key must trigger async check in keyAnswers")
                    #expect(user.store.isLocked, "unlock has not completed synchronously")

                    for (key, mods, ts) in queuedKeys {
                        let ev = self.makeKeyEvent(.keyDown, key: key, modifiers: mods, in: window, at: ts)
                        let isCmd = !ev.modifierFlags.isDisjoint(with: [.command, .control])
                        let taken = isCmd && (window.performKeyEquivalent(with: ev) || menu.performKeyEquivalent(with: ev))
                        if !taken {
                            window.sendEvent(ev)
                        }
                    }
                    continuation.resume()
                }
            }

            #expect(await user.waits { !user.store.isLocked })
            await user.settle()

            #expect(user.store.navigation.page == .portfolio)
            #expect(user.store.selection == .position(id: "AAPL"))
            #expect(user.draft == nil)
            #expect(!user.store.overlays.isPeekOpen)
            #expect(!user.store.isLocked)
            #expect(user.store.auxiliaryWindow("settings") != nil)
            #expect(user.controller.chartsPageViewController.popOutWindows["semis"]?.window === chartWin)
        }
    }

    // MARK: - 3. Command-Q works immediately (and during async PIN check) without quitting

    @Test("Command-Q right after PIN unlock and during PIN check quits through injected delegate without quitting")
    func commandQWorksDuringPostPinGuard() async throws {
        try await withQuitSpy { spy in
            try await opensGuardedKeel { user in
                user.marketMoves = false
                await user.store.setHoldPrices(true)

                // A. Right after PIN unlock (within 0.3 s)
                await lockKeel(user)
                await unlockWithPIN(user: user)
                let t0 = user.clock.uptime

                // Shift-Command-Q, Option-Command-Q, Control-Command-Q and Command-2 must be swallowed; Command-Q alone works.
                await deliverKey("q", modifiers: [.command, .shift], to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.02)
                await deliverKey("q", modifiers: [.command, .option], to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.04)
                await deliverKey("q", modifiers: [.command, .control], to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.05)
                await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.055)
                await user.settle()
                #expect(spy.quitCount == 0, "Modified Command-Q variants must not quit during guard")
                #expect(user.store.navigation.page == .portfolio, "Other shortcuts must stay swallowed alongside Command-Q")

                await deliverKey("q", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.06)
                await user.settle()
                #expect(spy.quitCount == 1, "Command-Q must quit during post-PIN guard")

                // B. Command-Q from AuxiliaryWindow (Settings) and ChartsWindow during post-PIN guard also works.
                let (chartWin, settingsWin) = try await openChartAndSettingsBehindLock(user)
                await lockKeel(user)
                await unlockWithPIN(user: user)
                await deliverKey("q", modifiers: .command, to: settingsWin, menu: user.menuController.mainMenu, at: user.clock.uptime + 0.05)
                await deliverKey("q", modifiers: .command, to: chartWin, menu: user.menuController.mainMenu, at: user.clock.uptime + 0.08)
                await user.settle()
                #expect(spy.quitCount == 3, "Command-Q from Settings and ChartsWindow must quit during post-PIN guard")

                // C. Command-Q queued while the 6th PIN character is still being checked also works.
                await lockKeel(user)
                for ch in [Key("1"), "2", "3", "4", "5"] {
                    await deliverKey(ch, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
                    await user.settle()
                }
                let tCheck = user.clock.uptime
                await withCheckedContinuation { continuation in
                    EventDelivery.onRunLoop { [window = user.window, menu = user.menuController.mainMenu] in
                        window.sendEvent(self.makeKeyEvent(.keyDown, key: "6", in: window, at: tCheck))
                        let cmdQ = self.makeKeyEvent(.keyDown, key: "q", modifiers: .command, in: window, at: tCheck + 0.02)
                        let taken = window.performKeyEquivalent(with: cmdQ) || menu.performKeyEquivalent(with: cmdQ)
                        if !taken { window.sendEvent(cmdQ) }
                        continuation.resume()
                    }
                }
                #expect(await user.waits { !user.store.isLocked })
                await user.settle()
                #expect(spy.quitCount == 4, "Command-Q queued during async PIN check must quit")
            }
        }
    }

    // MARK: - 4. Timing: 0.29 s no, 0.31 s yes; 1 s cap; event time vs processing time

    @Test("Rest threshold: 0.29 s is swallowed and extends rest; 0.31 s works immediately")
    func restThreshold029No031Yes() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            // Case 1: 0.29 s after unlock -> swallowed; then 0.29 s later (0.58 s) -> still swallowed;
            // then 0.31 s later (0.89 s) -> works!
            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            user.clock.advance(by: .milliseconds(290))
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.29)
            await user.settle()
            #expect(user.draft == nil, "0.29 s after unlock must still be swallowed")

            user.clock.advance(by: .milliseconds(290))
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.58)
            await user.settle()
            #expect(user.draft == nil, "0.29 s after last swallowed key must still be swallowed")

            user.clock.advance(by: .milliseconds(310))
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.89)
            await user.settle()
            #expect(user.draft?.contract.symbol == "AAPL", "0.31 s after last swallowed key must work")

            // Case 2: fresh unlock, no swallowed key, 0.31 s rest -> works on very first press!
            await user.press(.escape)
            await user.settle()
            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t1 = user.clock.uptime

            user.clock.advance(by: .milliseconds(310))
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t1 + 0.31)
            await user.settle()
            #expect(user.store.navigation.page == .trade, "0.31 s after unlock with no extra keys must work at once")
        }
    }

    @Test("Continuous typing without pause: swallowed up to 1 s, then works at 1.00 s")
    func continuousTypingEndsAtOneSecondCap() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            // Type every 0.15 s so the hand never rests 0.3 s: 0.15, 0.30, 0.45, 0.60, 0.75, 0.90, 0.99.
            for ms in [150, 300, 450, 600, 750, 900, 990] {
                let target = t0 + Double(ms) / 1_000.0
                let delta = target - user.clock.uptime
                if delta > 0 { user.clock.advance(seconds: delta) }
                await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: target)
                await user.settle()
                #expect(user.draft == nil, "Key at \(ms) ms without pause must be swallowed")
            }

            // At 1.00 s after unlock, the next new press works even though the previous key was only 10 ms ago.
            user.clock.advance(by: .milliseconds(10))
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 1.00)
            await user.settle()
            #expect(user.draft?.contract.symbol == "AAPL", "At 1.00 s after unlock the next new press must work")
        }
    }

    @Test("Rest counts by event timestamp, not by when Keel gets to process the event")
    func restCountsByEventTimestampNotProcessingTime() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            // Simulate Keel being stalled until t0 + 0.50 s before receiving a burst of two keys:
            // key 1 occurred at t0 + 0.10 s (must be swallowed, setting lastSwallowedAt = t0 + 0.10, NOT t0 + 0.50);
            // key 2 occurred at t0 + 0.41 s (0.31 s after key 1 -> must work!).
            user.clock.advance(by: .milliseconds(500))
            await deliverKey("s", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.10)
            await user.settle()
            #expect(user.draft == nil, "Delayed key whose event timestamp is 0.10 s after unlock must still be swallowed")

            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.41)
            await user.settle()
            #expect(user.draft?.side == .buy, "Key with event timestamp 0.31 s after swallowed key must work")
        }
    }

    // MARK: - 5. Held keys from before unlock and during guard (past 1 s, repeats do not extend rest)

    @Test("Key held from before unlock does nothing for 3 s, its repeats do not extend rest, and works after release")
    func keyHeldFromBeforeUnlockForThreeSeconds() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)

            // Press 'b' down BEFORE unlock and keep holding it (no keyUp); clear the typed PIN cell with Delete
            // while 'b' stays physically held down so typing "123456" unlocks with 'b' still held.
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime, release: false)
            await user.settle()
            await deliverKey(.delete, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            await user.settle()

            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            // Repeats of 'b' during [0..0.25 s] are swallowed and must NOT count as new presses extending rest.
            for ms in [100, 200, 250] {
                let target = t0 + Double(ms) / 1_000.0
                user.clock.advance(seconds: target - user.clock.uptime)
                await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: target, isRepeat: true, release: false)
                await user.settle()
                #expect(user.draft == nil)
            }

            // At 0.31 s, a DIFFERENT key ('2' with Command) works because repeats of 'b' did not extend rest.
            user.clock.advance(seconds: (t0 + 0.31) - user.clock.uptime)
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.31)
            await user.settle()
            #expect(user.store.navigation.page == .trade, "Repeats of a held key must not extend the 0.3 s rest for other keys")

            // Meanwhile 'b' stays held past 1 s and up to 3.0 s: its repeats STILL do nothing!
            for ms in [500, 1_000, 2_000, 3_000] {
                let target = t0 + Double(ms) / 1_000.0
                user.clock.advance(seconds: target - user.clock.uptime)
                await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: target, isRepeat: true, release: false)
                await user.settle()
                #expect(user.draft == nil, "Held key from before unlock must do nothing at \(ms) ms")
            }

            // Let go of 'b', then press 'b' freshly -> works!
            user.clock.advance(by: .milliseconds(50))
            await releaseKey("b", in: user.window, at: t0 + 3.05)
            await user.settle()

            user.clock.advance(by: .milliseconds(50))
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 3.10)
            await user.settle()
            #expect(user.draft?.side == .buy, "After releasing the held key, a new press must work")
        }
    }

    @Test("Key pressed during guard window and held past 1 s does nothing until released, then works")
    func keyPressedDuringGuardAndHeldPastOneSecond() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            // Press 's' down at 0.10 s (swallowed) and hold it without releasing.
            user.clock.advance(by: .milliseconds(100))
            await deliverKey("s", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.10, isRepeat: false, release: false)
            await user.settle()
            #expect(user.draft == nil)

            // Repeats at 0.5 s, 1.5 s, 2.5 s still do nothing.
            for ms in [500, 1_500, 2_500] {
                let target = t0 + Double(ms) / 1_000.0
                user.clock.advance(seconds: target - user.clock.uptime)
                await deliverKey("s", to: user.window, menu: user.menuController.mainMenu, at: target, isRepeat: true, release: false)
                await user.settle()
                #expect(user.draft == nil, "Key held from during guard must do nothing at \(ms) ms")
            }

            // Release and press again -> works!
            await releaseKey("s", in: user.window, at: t0 + 2.55)
            await deliverKey("s", to: user.window, menu: user.menuController.mainMenu, at: t0 + 2.60)
            await user.settle()
            #expect(user.draft?.side == .sell)
        }
    }

    // MARK: - 6. Mouse clicks, scroll, and menu chosen with pointer work at once and do not end the guard

    @Test("Click, scroll, and pointer menu work immediately after PIN unlock and do not end the guard for keys")
    func pointerWorksAtOnceAndDoesNotEndGuard() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            // Immediately click a different row -> works at once!
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            #expect(user.store.selection == .position(id: "NVDA"), "Click right after unlock must work at once")

            // Scroll works at once!
            try await user.scroll(over: .row("NVDA", in: PortfolioTableView.self), down: 40)

            // Choosing a menu item with the pointer works at once!
            try await user.chooses("View", "Trade")
            #expect(user.store.navigation.page == .trade, "Menu chosen with pointer right after unlock must work at once")

            // Yet keys within 0.3 s are STILL guarded (pointer actions did NOT end the guard!).
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.15)
            await user.settle()
            #expect(user.draft == nil, "Click/scroll/menu must not end the post-PIN key guard")

            // After 0.31 s rest from the swallowed key (0.15 + 0.31 = 0.46), keys work.
            user.clock.advance(seconds: (t0 + 0.46) - user.clock.uptime)
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.46)
            await user.settle()
            #expect(user.draft?.side == .buy)
        }
    }

    // MARK: - 7. Touch ID, Lock again within the window, and Logging / No Timer / No Sound

    @Test("Touch ID unlock: the very first key works at once without delay")
    func touchIDUnlockFirstKeyWorksAtOnce() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)
            let bio = try #require(user.store.effects.biometricAuth as? MockBiometricAuth)
            bio.setAvailable(true)
            bio.setDefaultResult(.authenticated)
            #expect(await user.store.unlockWithTouchID())
            await user.settle()

            // Immediately (t + 0.00 s) press 'b' -> opens Buy AAPL at once!
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            await user.settle()
            #expect(user.draft?.contract.symbol == "AAPL" && user.draft?.side == .buy, "Touch ID unlock must not arm the key guard")
        }
    }

    @Test("Locking again within the guard window lets the lock screen take the first PIN character immediately")
    func relockWithinGuardWindowDoesNotLoseFirstPinChar() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            // Swallow one key right after unlock, then lock again within the 0.3 s window (e.g. clicking Lock).
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.05)
            await user.settle()
            #expect(user.draft == nil)

            await lockKeel(user)

            // Immediately press the first digit of the PIN at t0 + 0.08 s -> must NOT be lost!
            await deliverKey("1", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.08)
            await user.settle()
            #expect(user.store.lockState?.typedPinCount == 1, "First PIN character after re-locking must not be lost")

            // Completing the remaining 5 digits unlocks cleanly.
            for (i, ch) in ([Key("2"), "3", "4", "5", "6"] as [Key]).enumerated() {
                await deliverKey(ch, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.10 + Double(i) * 0.01)
                await user.settle()
            }
            #expect(await user.waits { !user.store.isLocked })
        }
    }

    @Test("Log reports dropped key count once without leaking which keys, no timer is added, and no sound plays")
    func logReportsCountOnceNeverWhichKeysAndNoTimerNoSound() async throws {
        let logDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a176-log")
        defer { try? FileManager.default.removeItem(at: logDir) }
        let writer = LogWriter(rootDirectory: logDir, limits: LogLimits(longestWait: .seconds(60)))

        try await opensGuardedKeel(log: writer) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let sounds = try #require(user.store.effects.sound as? SilentSoundOutput)
            // Baseline sleepers right after a Touch ID unlock (which does not arm the guard).
            await lockKeel(user)
            let bio = try #require(user.store.effects.biometricAuth as? MockBiometricAuth)
            bio.setAvailable(true)
            bio.setDefaultResult(.authenticated)
            #expect(await user.store.unlockWithTouchID())
            await user.settle()
            let sleepersAfterTouchID = user.clock.pendingSleeperCount

            await lockKeel(user)
            await unlockWithPIN(user: user)

            let sleepersAfterPIN = user.clock.pendingSleeperCount
            #expect(sleepersAfterPIN <= sleepersAfterTouchID, "Post-PIN guard must not register any running timer")
            #expect(!user.clock.hasSleeper(dueIn: .milliseconds(300)), "Post-PIN guard must not register a 0.3 s timer")
            #expect(!user.clock.hasSleeper(dueIn: .seconds(1)), "Post-PIN guard must not register a 1.0 s timer")

            let soundCountAfterUnlock = sounds.playCount
            let t0 = user.clock.uptime

            // Drop 3 distinct keys (none of whose names may appear in the log!).
            await deliverKey("z", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.05)
            await deliverKey("x", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.10)
            await deliverKey("9", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.15)
            await user.settle()

            #expect(sounds.playCount == soundCountAfterUnlock, "Swallowed keys must not play any sound")

            // Rest 0.31 s -> next key ends the guard and writes the single summary log line.
            user.clock.advance(seconds: (t0 + 0.46) - user.clock.uptime)
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.46)
            await user.settle()
            #expect(user.store.navigation.page == .trade)
        }

        writer.writeWhatWaits()
        writer.end(why: "test")
        let reader = LogReader(rootDirectory: logDir)
        let lines = reader.lines(run: writer.run)

        let droppedLines = lines.filter { $0.kind == .app && $0.event == "unlock-keys-dropped" }
        #expect(droppedLines.count == 1, "Log must report dropped keys exactly once: \(droppedLines)")
        #expect(droppedLines.first?["count"]?.integer == 3, "Dropped key count must be 3")

        // Ensure none of the dropped keys ("z", "x", "cmd+9") leaked into any press or app log line.
        let keyPressLines = lines.filter { $0.kind == .press && $0["key"] != nil }
        let loggedKeys = keyPressLines.compactMap { $0["key"]?.text }
        #expect(!loggedKeys.contains("z") && !loggedKeys.contains("x") && !loggedKeys.contains("cmd+9"),
                "Dropped key names must never appear in the log: \(loggedKeys)")
    }

    @Test("Holding the 6th PIN character itself across unlock blocks its repeats into a focused field until released")
    func holdingSixthPinKeyAcrossUnlockBlocksRepeatsUntilReleased() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.press("a", .command)
            await user.type("10")
            #expect(user.keyboardOwner.text == "10")

            await lockKeel(user)
            await unlockWithPIN(user: user, releaseLastKey: false)
            let t0 = user.clock.uptime

            // Holding '6' past 1 s and up to 2.5 s must not type '6' into the quantity field.
            for ms in [100, 500, 1_500, 2_500] {
                let target = t0 + Double(ms) / 1_000.0
                user.clock.advance(seconds: target - user.clock.uptime)
                await deliverKey("6", to: user.window, menu: user.menuController.mainMenu, at: target, isRepeat: true, release: false)
                await user.settle()
                #expect(user.draft?.quantity == 10, "Held 6th PIN key must not type at \(ms) ms")
            }

            // Releasing '6' and pressing '6' again works.
            await releaseKey("6", in: user.window, at: t0 + 2.55)
            await deliverKey("6", to: user.window, menu: user.menuController.mainMenu, at: t0 + 2.60)
            await user.settle()
            #expect(user.keyboardOwner.text?.contains("6") == true, "Released 6th PIN key must type on next fresh press")
        }
    }

    @Test("Wrong PIN, lockout, and Forgot PIN -> Reset Keel behave as today; Reset Keel does not arm post-PIN guard")
    func wrongPinLockoutAndForgotPinReset() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            await lockKeel(user)
            // Five wrong PINs trigger 30 s lockout as today.
            for attempt in 1...5 {
                for ch in [Key("0"), "0", "0", "0", "0", "0"] {
                    await deliverKey(ch, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
                    await user.settle()
                }
                #expect(user.store.isLocked, "Attempt \(attempt) must stay locked")
            }
            #expect((user.store.lockState?.remainingLockoutSeconds ?? 0) >= 30, "Five wrong PINs must trigger lockout")

            // Forgot PIN? -> Reset Keel? works during lockout and ends in an unlocked reset workspace without arming guard.
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees(.kind(ResetKeelDialog.self)))
            await user.type("RESET")
            try await user.click("Reset Keel")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()

            // Immediately (t + 0.00 s) pressing Command-2 switches to Trade because Reset Keel is not a PIN unlock.
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            await user.settle()
            #expect(user.store.navigation.page == .trade, "Reset Keel unlock must not arm the post-PIN key guard")
        }
    }

    // MARK: - 8. Round 2: Command shortcuts without keyUp, lost keyUp on held letters, and immediate heldReturn cancellation

    @Test("Command-L locks again five times in a row after PIN unlock with no Command keyUp; same for Command-comma and Command-1; shortcuts swallowed at 0.1 s work at 0.45 s")
    func commandShortcutsWorkAfterUnlockWithoutKeyUp() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            // 1. Lock with Command-L (no keyUp, matching macOS), unlock by PIN, wait 0.31 s: Command-L locks again,
            // five consecutive cycles.
            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()

            for cycle in 1...5 {
                await unlockWithPIN(user: user)
                let tUnlock = user.clock.uptime
                user.clock.advance(by: .milliseconds(310))
                await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tUnlock + 0.31)
                #expect(await user.waits { user.store.isLocked }, "Command-L must lock again on cycle \(cycle)")
                await user.settle()
            }
            await unlockWithPIN(user: user)
            user.clock.advance(by: .milliseconds(310))

            // 2. Command-comma used BEFORE lock (no keyUp), then lock with Command-L, unlock by PIN, wait 0.31 s:
            // Command-comma opens Settings at once.
            await deliverKey(",", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            let initialSettings = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            initialSettings.close()
            await user.settle()
            #expect(user.store.auxiliaryWindow("settings") == nil)

            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            await unlockWithPIN(user: user)
            let tComma = user.clock.uptime
            user.clock.advance(by: .milliseconds(310))
            await deliverKey(",", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tComma + 0.31)
            #expect(await user.opensWindow("settings") != nil, "Command-comma must open Settings after 0.31 s")

            // 3. Command-1 used BEFORE lock (no keyUp), switch to Trade, lock with Command-L, unlock by PIN, wait 0.31 s:
            // Command-1 returns to Portfolio at once.
            await deliverKey("1", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            await user.settle()
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            await user.settle()
            #expect(user.store.navigation.page == .trade)

            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            await unlockWithPIN(user: user)
            let tOne = user.clock.uptime
            user.clock.advance(by: .milliseconds(310))
            await deliverKey("1", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tOne + 0.31)
            await user.settle()
            #expect(user.store.navigation.page == .portfolio, "Command-1 must switch back to Portfolio after 0.31 s")

            // 4. Shortcuts swallowed at 0.10 s (no keyUp) work at 0.45 s (0.35 s rest): Command-2, Command-comma, Command-L.
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()
            #expect(user.store.auxiliaryWindow("settings") == nil)
            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            await unlockWithPIN(user: user)
            let tSwallow1 = user.clock.uptime
            user.clock.advance(by: .milliseconds(100))
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tSwallow1 + 0.10)
            await user.settle()
            #expect(user.store.navigation.page == .portfolio, "Command-2 at 0.10 s must be swallowed")
            user.clock.advance(by: .milliseconds(350))
            await deliverKey("2", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tSwallow1 + 0.45)
            await user.settle()
            #expect(user.store.navigation.page == .trade, "Command-2 swallowed at 0.10 s must work at 0.45 s")

            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            await unlockWithPIN(user: user)
            let tSwallow2 = user.clock.uptime
            user.clock.advance(by: .milliseconds(100))
            await deliverKey(",", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tSwallow2 + 0.10)
            await user.settle()
            #expect(user.store.auxiliaryWindow("settings") == nil, "Command-comma at 0.10 s must be swallowed")
            user.clock.advance(by: .milliseconds(350))
            await deliverKey(",", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tSwallow2 + 0.45)
            #expect(await user.opensWindow("settings") != nil, "Command-comma swallowed at 0.10 s must work at 0.45 s")

            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            await unlockWithPIN(user: user)
            let tSwallow3 = user.clock.uptime
            user.clock.advance(by: .milliseconds(100))
            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tSwallow3 + 0.10)
            await user.settle()
            #expect(!user.store.isLocked, "Command-L at 0.10 s must be swallowed")
            user.clock.advance(by: .milliseconds(350))
            await deliverKey("l", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: tSwallow3 + 0.45)
            #expect(await user.waits { user.store.isLocked }, "Command-L swallowed at 0.10 s must lock at 0.45 s")
        }
    }

    @Test("Letter held from before unlock with repeats for 3 s does nothing, and its next new press works even when keyUp was lost")
    func heldLetterWorksAfterLostKeyUp() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.click(.row("AAPL", in: PortfolioTableView.self))

            await lockKeel(user)
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime, release: false)
            await user.settle()
            await deliverKey(.delete, to: user.window, menu: user.menuController.mainMenu, at: user.clock.uptime)
            await user.settle()

            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime

            for ms in [100, 500, 1_500, 3_000] {
                let target = t0 + Double(ms) / 1_000.0
                user.clock.advance(seconds: target - user.clock.uptime)
                await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: target, isRepeat: true, release: false)
                await user.settle()
                #expect(user.draft == nil, "Held 'b' repeat at \(ms) ms must do nothing")
            }

            // Do NOT send keyUp (simulates keyUp lost to window close or app switch):
            // a fresh non-repeat press at 3.10 s proves it was released and works at once.
            user.clock.advance(by: .milliseconds(100))
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 3.10, isRepeat: false, release: true)
            await user.settle()
            #expect(user.draft?.side == .buy && user.draft?.contract.symbol == "AAPL",
                    "New non-repeat press after lost keyUp must work at once")
        }
    }

    @Test("Held Return ends immediately on non-swallowed keyDown in all four windows while keyAnswers is busy, and swallowed keys do not end it")
    func heldReturnEndsImmediatelyOnNonSwallowedKeyDownInAllFourWindows() async throws {
        try await opensGuardedKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            user.store.floatPeek(to: PeekPanelPoint(x: 260, y: 180))
            await user.settle()
            let peekPanel = user.controller.peekContainerController.ensureFloatingPanel(inHostWindow: user.window)
            let (chartWin, settingsWin) = try await openChartAndSettingsBehindLock(user)

            let windows: [(name: String, window: NSWindow)] = [
                ("KeyRoutingWindow", user.window),
                ("AuxiliaryWindow", settingsWin),
                ("ChartsWindow", chartWin),
                ("PeekFloatingPanel", peekPanel),
            ]

            for (name, targetWindow) in windows {
                // Verify both plain keyDown (sendEvent) and Command shortcut (performKeyEquivalent).
                for isShortcut in [false, true] {
                    @MainActor final class Gate {
                        var release: CheckedContinuation<Void, Never>?
                        var isOpen = false
                        var executed = 0

                        func wait() async {
                            guard !isOpen else { return }
                            await withCheckedContinuation { cont in
                                if isOpen {
                                    cont.resume()
                                } else {
                                    release = cont
                                }
                            }
                        }

                        func open() {
                            isOpen = true
                            let cont = release
                            release = nil
                            cont?.resume()
                        }
                    }
                    let gate = Gate()

                    // Block store.keyAnswers so any queued press waits for this task to finish.
                    let blocker = user.store.keyAnswers.answer {
                        await gate.wait()
                    }
                    #expect(user.store.keyAnswers.isAnswering)

                    user.store.heldReturn.hold(
                        in: .palette,
                        clock: user.clock,
                        stands: { true },
                        answer: { .ready },
                        take: { gate.executed += 1 }
                    )
                    #expect(user.store.heldReturn.isHeld(in: .palette))

                    let ev = makeKeyEvent(
                        .keyDown,
                        key: isShortcut ? "1" : "m",
                        modifiers: isShortcut ? .command : [],
                        in: targetWindow,
                        at: user.clock.uptime
                    )
                    if isShortcut {
                        _ = targetWindow.performKeyEquivalent(with: ev)
                    } else {
                        targetWindow.sendEvent(ev)
                    }

                    // MUST already have ended synchronously BEFORE keyAnswers finishes its busy task!
                    #expect(!user.store.heldReturn.isHeld(in: .palette),
                            "\(name) (\(isShortcut ? "shortcut" : "keyDown")) must end heldReturn immediately while keyAnswers is busy")
                    // Simulate IBKR's answer arriving in between: must NOT carry out the held Return.
                    user.store.heldReturn.look()
                    #expect(gate.executed == 0, "\(name) must not let IBKR answer execute ended heldReturn")

                    if !isShortcut {
                        targetWindow.sendEvent(makeKeyEvent(.keyUp, key: "m", in: targetWindow, at: user.clock.uptime))
                    }
                    gate.open()
                    await blocker.value
                    await user.settle()
                    #expect(gate.executed == 0)
                }
            }

            // Conversely, a swallowed key right after PIN unlock must NOT end a held Return.
            await lockKeel(user)
            await unlockWithPIN(user: user)
            let t0 = user.clock.uptime
            user.store.heldReturn.hold(
                in: .palette,
                clock: user.clock,
                stands: { true },
                answer: { .waiting },
                take: {}
            )
            await deliverKey("b", to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.05)
            await deliverKey("1", modifiers: .command, to: user.window, menu: user.menuController.mainMenu, at: t0 + 0.08)
            await user.settle()
            #expect(user.store.heldReturn.isHeld(in: .palette), "Swallowed keys must not end heldReturn")
            user.store.heldReturn.end()
        }
    }
}
