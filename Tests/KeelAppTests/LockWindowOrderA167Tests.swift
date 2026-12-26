import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A167: verifies that locking and unlocking Keel preserves the z-order of chart windows,
/// auxiliary windows (`Settings`, `Keyboard Shortcuts`, `About`), and floating `Peek` without
/// changing keyboard focus or pulling windows in front of another application.
@Suite("A167: After the Lock a Window Lies Where It Lay", .serialized)
@MainActor
struct LockWindowOrderA167Tests {
    /// Faithful in-memory model of macOS WindowServer z-order for real `NSWindow` instances,
    /// keeping the physical display untouched (`RULES.md` Rule 15).
    @MainActor
    final class VirtualWindowServer {
        enum Call: Equatable {
            case readOrder
            case orderOut(Int)
            case orderFront(Int)
            case makeKeyAndOrderFront(Int)
            case orderAbove(Int, relativeTo: Int)
            case orderBelow(Int, relativeTo: Int)
            case deminiaturize(Int)
            case setFrame(Int, CGRect)
            case attachChild(parent: Int, child: Int)
            case detachChild(parent: Int, child: Int)
            case flushContent(Int)
        }

        private var nextNumber = 100
        private var numbersByWindow: [ObjectIdentifier: Int] = [:]
        private var windowsByNumber: [Int: NSWindow] = [:]
        /// Global front-to-back stacks per window level rawValue (includes optional foreign-app window numbers).
        private var stackByLevel: [Int: [Int]] = [:]
        private var foreignNumbers: Set<Int> = []
        private var miniaturized: Set<Int> = []
        private var inactiveSpace: Set<Int> = []
        private var fullScreen: Set<Int> = []
        private var childToParent: [Int: Int] = [:]

        var isAppActive = true
        var keyWindowNumber: Int?
        var visibleScreens: [NSRect] = [NSRect(x: 0, y: 0, width: 1440, height: 900)]
        var homeScreen: NSRect = NSRect(x: 0, y: 0, width: 1440, height: 900)
        private(set) var calls: [Call] = []

        func number(for window: NSWindow) -> Int {
            let key = ObjectIdentifier(window)
            if let existing = numbersByWindow[key] { return existing }
            let assigned = nextNumber
            nextNumber += 1
            numbersByWindow[key] = assigned
            windowsByNumber[assigned] = window
            return assigned
        }

        /// Adds a simulated window of another application at the very front of the given level.
        @discardableResult
        func addForeignWindow(level: NSWindow.Level = .normal) -> Int {
            let num = nextNumber
            nextNumber += 1
            foreignNumbers.insert(num)
            var stack = stackByLevel[level.rawValue] ?? []
            stack.insert(num, at: 0)
            stackByLevel[level.rawValue] = stack
            return num
        }

        func clearCalls() { calls.removeAll() }

        private func level(of number: Int) -> Int {
            windowsByNumber[number]?.level.rawValue ?? NSWindow.Level.normal.rawValue
        }

        private func removeFromAllStacks(_ num: Int) {
            for key in Array(stackByLevel.keys) {
                stackByLevel[key]?.removeAll { $0 == num }
            }
        }

        func isVisible(_ window: NSWindow) -> Bool {
            let num = number(for: window)
            if miniaturized.contains(num) { return false }
            return stackByLevel.values.contains { $0.contains(num) }
        }

        func showAtFront(_ window: NSWindow, makeKey: Bool = false) {
            let num = number(for: window)
            miniaturized.remove(num)
            removeFromAllStacks(num)
            let lvl = level(of: num)
            var stack = stackByLevel[lvl] ?? []
            stack.insert(num, at: 0)
            stackByLevel[lvl] = stack
            if makeKey { keyWindowNumber = num }
        }

        func place(_ window: NSWindow, below anchor: NSWindow) {
            let num = number(for: window)
            let anchorNum = number(for: anchor)
            miniaturized.remove(num)
            removeFromAllStacks(num)
            let lvl = level(of: num)
            var stack = stackByLevel[lvl] ?? []
            if let idx = stack.firstIndex(of: anchorNum) {
                stack.insert(num, at: idx + 1)
            } else {
                stack.append(num)
            }
            stackByLevel[lvl] = stack
        }

        func place(_ window: NSWindow, above anchor: NSWindow) {
            let num = number(for: window)
            let anchorNum = number(for: anchor)
            miniaturized.remove(num)
            removeFromAllStacks(num)
            let lvl = level(of: num)
            var stack = stackByLevel[lvl] ?? []
            if let idx = stack.firstIndex(of: anchorNum) {
                stack.insert(num, at: idx)
            } else {
                stack.insert(num, at: 0)
            }
            stackByLevel[lvl] = stack
        }

        /// Moves a window into the stack matching its current `NSWindow.level` (e.g. after toggling `Keep on Top`).
        func syncLevel(_ window: NSWindow) {
            guard isVisible(window) else { return }
            let num = number(for: window)
            removeFromAllStacks(num)
            let lvl = level(of: num)
            var stack = stackByLevel[lvl] ?? []
            stack.insert(num, at: 0)
            stackByLevel[lvl] = stack
        }

        func miniaturize(_ window: NSWindow) {
            let num = number(for: window)
            removeFromAllStacks(num)
            miniaturized.insert(num)
        }

        func isMiniaturized(_ window: NSWindow) -> Bool {
            miniaturized.contains(number(for: window))
        }

        func setOnActiveSpace(_ window: NSWindow, _ onActive: Bool) {
            let num = number(for: window)
            if onActive { inactiveSpace.remove(num) } else { inactiveSpace.insert(num) }
        }

        func setFullScreen(_ window: NSWindow, _ isFS: Bool) {
            let num = number(for: window)
            if isFS { fullScreen.insert(num) } else { fullScreen.remove(num) }
        }

        /// Returns all visible windows (foreign + Keel) in front-to-back order across levels (highest level first).
        func globalStackNumbers() -> [Int] {
            let levels = stackByLevel.keys.sorted(by: >)
            return levels.flatMap { stackByLevel[$0] ?? [] }
        }

        /// Returns visible Keel windows in front-to-back order (matching `NSWindow.windowNumbers(options: .allSpaces)`).
        func keelOrderedNumbers() -> [Int] {
            globalStackNumbers().filter { !foreignNumbers.contains($0) }
        }

        /// Front-to-back order of the specified Keel windows that are currently visible.
        func order(of windows: [NSWindow]) -> [NSWindow] {
            let wanted = Set(windows.map { number(for: $0) })
            return keelOrderedNumbers().compactMap { wanted.contains($0) ? windowsByNumber[$0] : nil }
        }

        func isAttachedChild(_ child: NSWindow, of parent: NSWindow) -> Bool {
            childToParent[number(for: child)] == number(for: parent)
        }

        func install(into system: WindowOrderSystem) {
            system.canOrderWindows = { true }
            system.orderedWindowNumbers = { [weak self] in
                guard let self else { return [] }
                self.calls.append(.readOrder)
                return self.keelOrderedNumbers()
            }
            system.windowNumber = { [weak self] in self?.number(for: $0) ?? -1 }
            system.isVisible = { [weak self] in self?.isVisible($0) ?? false }
            system.isMiniaturized = { [weak self] in self?.isMiniaturized($0) ?? false }
            system.isOnActiveSpace = { [weak self] in
                guard let self else { return true }
                return !self.inactiveSpace.contains(self.number(for: $0))
            }
            system.isFullScreen = { [weak self] in
                guard let self else { return false }
                return self.fullScreen.contains(self.number(for: $0)) || $0.styleMask.contains(.fullScreen)
            }
            system.isKeyWindow = { [weak self] in
                guard let self else { return false }
                return self.keyWindowNumber == self.number(for: $0)
            }
            system.isAppActive = { [weak self] in self?.isAppActive ?? true }
            system.visibleScreenFrames = { [weak self] in self?.visibleScreens ?? [] }
            system.homeScreenFrame = { [weak self] _ in self?.homeScreen ?? NSRect(x: 0, y: 0, width: 1440, height: 900) }
            system.orderOut = { [weak self] win in
                guard let self else { return }
                let num = self.number(for: win)
                self.calls.append(.orderOut(num))
                self.removeFromAllStacks(num)
                // In AppKit, `orderOut` removes a miniaturized window from the Dock as well.
                self.miniaturized.remove(num)
            }
            system.orderFront = { [weak self] win in
                guard let self else { return }
                let num = self.number(for: win)
                self.calls.append(.orderFront(num))
                self.showAtFront(win, makeKey: false)
            }
            system.makeKeyAndOrderFront = { [weak self] win in
                guard let self else { return }
                let num = self.number(for: win)
                self.calls.append(.makeKeyAndOrderFront(num))
                self.showAtFront(win, makeKey: true)
            }
            system.order = { [weak self] win, mode, anchorNum in
                guard let self else { return }
                let num = self.number(for: win)
                switch mode {
                case .above:
                    self.calls.append(.orderAbove(num, relativeTo: anchorNum))
                    self.miniaturized.remove(num)
                    self.removeFromAllStacks(num)
                    let lvl = self.level(of: num)
                    var stack = self.stackByLevel[lvl] ?? []
                    if anchorNum > 0, let idx = stack.firstIndex(of: anchorNum) {
                        stack.insert(num, at: idx)
                    } else {
                        stack.insert(num, at: 0)
                    }
                    self.stackByLevel[lvl] = stack
                case .below:
                    self.calls.append(.orderBelow(num, relativeTo: anchorNum))
                    self.miniaturized.remove(num)
                    self.removeFromAllStacks(num)
                    let lvl = self.level(of: num)
                    var stack = self.stackByLevel[lvl] ?? []
                    if anchorNum > 0, let idx = stack.firstIndex(of: anchorNum) {
                        stack.insert(num, at: idx + 1)
                    } else {
                        stack.append(num)
                    }
                    self.stackByLevel[lvl] = stack
                case .out:
                    self.calls.append(.orderOut(num))
                    self.removeFromAllStacks(num)
                    self.miniaturized.remove(num)
                @unknown default:
                    break
                }
            }
            system.deminiaturize = { [weak self] win in
                guard let self else { return }
                let num = self.number(for: win)
                self.calls.append(.deminiaturize(num))
                self.miniaturized.remove(num)
            }
            system.setFrame = { [weak self] win, rect in
                guard let self else { return }
                let num = self.number(for: win)
                self.calls.append(.setFrame(num, rect))
                win.setFrame(rect, display: false)
            }
            system.attachChildWindow = { [weak self] parent, child in
                guard let self else { return }
                let pNum = self.number(for: parent)
                let cNum = self.number(for: child)
                self.calls.append(.attachChild(parent: pNum, child: cNum))
                self.childToParent[cNum] = pNum
                if self.isVisible(parent), (self.isAppActive || !child.hidesOnDeactivate) {
                    self.removeFromAllStacks(cNum)
                    let lvl = self.level(of: cNum)
                    var stack = self.stackByLevel[lvl] ?? []
                    stack.insert(cNum, at: 0)
                    self.stackByLevel[lvl] = stack
                }
            }
            system.detachChildWindow = { [weak self] parent, child in
                guard let self else { return }
                let pNum = self.number(for: parent)
                let cNum = self.number(for: child)
                self.calls.append(.detachChild(parent: pNum, child: cNum))
                self.childToParent.removeValue(forKey: cNum)
            }
            system.childWindowParent = { [weak self] child in
                guard let self, let pNum = self.childToParent[self.number(for: child)] else { return nil }
                return self.windowsByNumber[pNum]
            }
            system.applicationIconImage = { NSApplication.shared.applicationIconImage }
            system.flushWindowContent = { [weak self] win in
                guard let self else { return }
                self.calls.append(.flushContent(self.number(for: win)))
            }
        }
    }

    // MARK: - 1. Reported Case & Behind / In Front Through Real Windows

    @Test("Reported bug: chart window behind main stays behind after lock/unlock, keyboard stays on main, hidden from Window menu while locked")
    func chartBehindMainStaysBehindAfterLock() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            await user.press("3", .command)
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let chart = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            #expect(server.order(of: [main, chart]) == [chart, main], "newly opened chart window comes to front")

            // Click main window so it lies in front of the chart window and holds keyboard focus.
            server.showAtFront(main, makeKey: true)
            user.controller.auxiliaryWindows?.becameKey(main)
            await user.settle()
            #expect(server.order(of: [main, chart]) == [main, chart])

            // Command-L locks: order is read once BEFORE the first orderOut; chart disappears from screen and Window menu.
            server.clearCalls()
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(!server.isVisible(chart), "chart window must not be seen while locked")
            let readIndices = server.calls.enumerated().compactMap { $0.element == .readOrder ? $0.offset : nil }
            let outIndices = server.calls.enumerated().compactMap {
                if case .orderOut = $0.element { return $0.offset }
                return nil
            }
            #expect(readIndices.count == 1, "order must be read once on lock: \(server.calls)")
            #expect(outIndices.allSatisfy { $0 > (readIndices.first ?? Int.max) }, "read must happen before first orderOut")

            user.menuController.rebuildMainMenu()
            let lockedWindowMenuTitles = user.menuController.mainMenu.items
                .first(where: { $0.submenu?.title == "Window" || $0.title == "Window" })?
                .submenu?.items.map(\.title) ?? []
            #expect(!lockedWindowMenuTitles.contains { $0.contains("Semis") })

            // PIN unlocks: chart window returns BEHIND main; keyboard stays on main; never becomes key or calls orderFront.
            server.clearCalls()
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 chartBehindMain")
            #expect(server.isVisible(chart))
            #expect(server.order(of: [main, chart]) == [main, chart])
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(!server.calls.contains {
                if case .orderFront = $0 { return true }
                if case .makeKeyAndOrderFront = $0 { return true }
                return false
            })
            #expect(user.controller.lockWindowCoordinator.savedSnapshot == nil, "in-memory snapshot cleared after unlock")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Chart window in front of main stays in front after lock/unlock without taking keyboard from main")
    func chartInFrontOfMainStaysInFrontAfterLock() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let chart = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            #expect(server.order(of: [main, chart]) == [chart, main])

            // Lock: main receives the lock screen and keyboard; chart disappears.
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            server.keyWindowNumber = server.number(for: main)
            await user.settle()
            #expect(!server.isVisible(chart))

            // Unlock: chart returns IN FRONT of main, while keyboard stays on main (nothing becomes key by being brought back).
            server.clearCalls()
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 chartInFrontOfMain")
            #expect(server.order(of: [main, chart]) == [chart, main])
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(!server.calls.contains {
                if case .makeKeyAndOrderFront = $0 { return true }
                return false
            })
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 2. Two and More Chart Windows + Interleaved Auxiliary Windows

    @Test("Multiple chart windows and auxiliary windows keep their exact order above and below main")
    func multipleChartAndAuxiliaryWindowsKeepOrder() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            #expect(await user.store.popOutChartsSet(id: "etfs"))
            user.store.openAuxiliaryWindow("settings")
            user.store.openAuxiliaryWindow("settings.shortcuts")
            await user.settle()

            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            let etfs = try #require(user.controller.chartsPageViewController.popOutWindows["etfs"]?.window)
            let settings = try #require(await user.opensWindow("settings"))
            let shortcuts = try #require(await user.opensWindow("settings.shortcuts"))

            // Arrange front-to-back: [settings, semis, main, mine, shortcuts, etfs]
            // (Notice: without simulating click callbacks, proving WindowServer order at lock moment counts!)
            server.showAtFront(main, makeKey: true)
            server.place(semis, above: main)
            server.place(settings, above: semis)
            server.place(mine, below: main)
            server.place(shortcuts, below: mine)
            server.place(etfs, below: shortcuts)

            let expected = [settings, semis, main, mine, shortcuts, etfs]
            #expect(server.order(of: expected) == expected)

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            for win in [settings, semis, mine, shortcuts, etfs] {
                #expect(!server.isVisible(win))
            }

            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 multipleKeepOrder")
            #expect(server.order(of: expected) == expected)
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 3. Keep on Top

    @Test("Keep on Top chart windows stay above all others and preserve order among themselves after lock/unlock")
    func keepOnTopStaysAboveAllOthers() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            #expect(await user.store.popOutChartsSet(id: "etfs"))
            await user.settle()

            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            let etfs = try #require(user.controller.chartsPageViewController.popOutWindows["etfs"]?.window)

            user.store.toggleChartsPopOutKeepOnTop(setId: "semis")
            user.store.toggleChartsPopOutKeepOnTop(setId: "mine")
            await user.settle()
            #expect(semis.level == .floating && mine.level == .floating && etfs.level == .normal)

            // Sync virtual server levels: floating [semis, mine] above normal [main, etfs].
            server.syncLevel(mine)
            server.syncLevel(semis)
            server.place(etfs, below: main)
            server.keyWindowNumber = server.number(for: main)
            #expect(server.order(of: [semis, mine, main, etfs]) == [semis, mine, main, etfs])

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(!server.isVisible(semis) && !server.isVisible(mine) && !server.isVisible(etfs))

            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 keepOnTop")
            #expect(server.order(of: [semis, mine, main, etfs]) == [semis, mine, main, etfs])
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 4. Opening a Chart Window or Choosing Its Tab Again Still Brings It to Front

    @Test("Opening a new chart window or choosing an open set again brings it to the front and makes it key")
    func openAndRechoosePopOutBringsToFront() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            // Open chart window -> comes to front and key.
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            #expect(server.order(of: [main, semis]) == [semis, main])
            #expect(server.keyWindowNumber == server.number(for: semis))

            // Put main in front, lock and unlock -> semis stays behind main.
            server.showAtFront(main, makeKey: true)
            user.controller.auxiliaryWindows?.becameKey(main)
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            #expect(server.order(of: [main, semis]) == [main, semis])

            // Choose the already-open chart set again (Bring Window to Front / Pop Out) -> comes to front and key!
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            #expect(server.order(of: [main, semis]) == [semis, main])
            #expect(server.keyWindowNumber == server.number(for: semis))

            // Even if minimized, choosing it again deminiaturizes and brings it to front.
            server.miniaturize(semis)
            #expect(server.isMiniaturized(semis))
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            #expect(!server.isMiniaturized(semis))
            #expect(server.order(of: [main, semis]) == [semis, main])
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 5. Another Application Stays in Front on Auto-Lock and Unlock

    @Test("Auto-lock while working in another app and later unlock never moves any Keel window above that app")
    func anotherApplicationStaysInFront() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            user.store.openAuxiliaryWindow("settings")
            await user.settle()

            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            let settings = try #require(await user.opensWindow("settings"))

            // Keel stack: [semis, main, mine, settings]. Then another application moves in front of all of Keel.
            server.showAtFront(main, makeKey: true)
            server.place(semis, above: main)
            server.place(mine, below: main)
            server.place(settings, below: mine)
            let foreign = server.addForeignWindow(level: .normal)
            server.isAppActive = false
            server.keyWindowNumber = nil

            let expectedBefore = [foreign, server.number(for: semis), server.number(for: main),
                                  server.number(for: mine), server.number(for: settings)]
            #expect(server.globalStackNumbers() == expectedBefore)

            // Keel locks by itself while the person works in the other app.
            server.clearCalls()
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(server.globalStackNumbers().first == foreign)
            #expect(!server.isVisible(semis) && !server.isVisible(mine) && !server.isVisible(settings))
            #expect(server.keyWindowNumber == nil)
            #expect(!server.calls.contains {
                if case .orderFront = $0 { return true }
                if case .makeKeyAndOrderFront = $0 { return true }
                return false
            })

            // Unlock later while the other app is still above Keel: every Keel window returns strictly BELOW foreign!
            server.clearCalls()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 anotherApp")
            #expect(server.globalStackNumbers() == expectedBefore)
            #expect(server.keyWindowNumber == nil)
            #expect(!server.calls.contains {
                if case .orderFront = $0 { return true }
                if case .makeKeyAndOrderFront = $0 { return true }
                return false
            })
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 6. Edge Cases: Closed, Opened Anew, Deleted Set, Display Taken Away, Minimized, Other Space, Full Screen, Once Per Lock

    @Test("Window closed or set deleted while locked is not reopened and does not disturb surviving windows")
    func closedAndDeletedWhileLocked() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            // Create a custom set so we can delete it while locked.
            let custom = try await user.store.watchlistStore.createList(name: "TempSet")
            await user.store.refreshT16UndoAndWatchlists()
            await user.settle()
            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            #expect(await user.store.popOutChartsSet(id: custom.id))
            await user.settle()

            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            let customWin = try #require(user.controller.chartsPageViewController.popOutWindows[custom.id]?.window)

            // Stack: [semis, main, customWin, mine]
            server.showAtFront(main, makeKey: true)
            server.place(semis, above: main)
            server.place(customWin, below: main)
            server.place(mine, below: customWin)

            #expect(await user.store.lockWorkspace())
            await user.settle()

            // Close `semis` and delete `TempSet` while locked.
            user.store.closeChartsPopOutWindow(setId: "semis")
            _ = try await user.store.watchlistStore.deleteList(id: custom.id)
            await user.store.refreshT16UndoAndWatchlists()
            await user.settle()

            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 closedAndDeleted")
            #expect(user.controller.chartsPageViewController.popOutWindows["semis"] == nil)
            #expect(user.controller.chartsPageViewController.popOutWindows[custom.id] == nil)
            #expect(!server.isVisible(semis) && !server.isVisible(customWin))
            #expect(server.order(of: [main, mine]) == [main, mine])
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Window opened anew while locked stays invisible until unlock and opens behind main, never in front")
    func openedAnewWhileLocked() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            server.showAtFront(main, makeKey: true)
            server.place(semis, below: main)

            #expect(await user.store.lockWorkspace())
            await user.settle()

            // Open a new chart window while locked: must NEVER appear on screen while locked.
            #expect(await user.store.popOutChartsSet(id: "etfs"))
            await user.settle()
            let etfs = try #require(user.controller.chartsPageViewController.popOutWindows["etfs"]?.window)
            #expect(!server.isVisible(etfs), "window opened while locked must not be seen even for one frame")

            // Unlock: both semis and the newly opened etfs lie BEHIND main (nothing jumps in front of main).
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 openedAnewWhileLocked")
            #expect(server.isVisible(etfs))
            #expect(server.order(of: [main, semis, etfs]) == [main, semis, etfs])
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Display taken away while locked clamps window back onto remaining display and preserves behind-main z-order")
    func displayRemovedWhileLocked() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            let display1 = NSRect(x: 0, y: 0, width: 1440, height: 900)
            let display2 = NSRect(x: 1440, y: 0, width: 1440, height: 900)
            server.visibleScreens = [display1, display2]
            server.homeScreen = display1
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            // Place chart window on display2 and behind main.
            semis.setFrame(NSRect(x: 1600, y: 200, width: 640, height: 460), display: false)
            server.showAtFront(main, makeKey: true)
            server.place(semis, below: main)

            #expect(await user.store.lockWorkspace())
            await user.settle()

            // External display2 is unplugged while locked.
            server.visibleScreens = [display1]

            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(display1.contains(semis.frame), "window must move onto remaining display: \(semis.frame)")
            #expect(server.order(of: [main, semis]) == [main, semis], "clamping must not bring window in front of main")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Window minimized before lock stays minimized on lock and unlock without opening or calling orderOut")
    func minimizedBeforeLockStaysMinimized() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            await user.settle()
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)

            server.showAtFront(main, makeKey: true)
            server.place(mine, below: main)
            server.miniaturize(semis)
            let semisNum = server.number(for: semis)

            server.clearCalls()
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(server.isMiniaturized(semis), "minimized window must stay minimized on lock")
            #expect(!server.calls.contains(.orderOut(semisNum)), "lock must not call orderOut on a minimized window")
            #expect(!server.isVisible(mine))

            server.clearCalls()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(server.isMiniaturized(semis), "minimized window must stay minimized after unlock")
            #expect(!server.isVisible(semis), "minimized window must not open after unlock")
            #expect(server.order(of: [main, mine]) == [main, mine])
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Window on another Space or in full screen is hidden while locked and never comes in front of main on unlock")
    func otherSpaceAndFullScreenNeverJumpInFront() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            await user.settle()
            let otherSpaceWin = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let fullScreenWin = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            let fsOriginalFrame = NSRect(x: 3000, y: 0, width: 1440, height: 900)
            fullScreenWin.setFrame(fsOriginalFrame, display: false)

            // Even if WindowServer lists off-Space / full-screen windows ahead of main in `.allSpaces`,
            // neither lay in front of main on main's Space.
            server.showAtFront(main, makeKey: true)
            server.place(otherSpaceWin, above: main)
            server.place(fullScreenWin, above: otherSpaceWin)
            server.setOnActiveSpace(otherSpaceWin, false)
            server.setFullScreen(fullScreenWin, true)

            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(!server.isVisible(otherSpaceWin) && !server.isVisible(fullScreenWin))

            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(server.order(of: [main, otherSpaceWin, fullScreenWin]).first === main,
                    "neither off-Space nor full-screen window may jump in front of main on unlock")
            #expect(fullScreenWin.frame == fsOriginalFrame, "full-screen window frame must not be clamped")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("showPopOutWindow runs often after unlock: bringing back happens once per lock and respects later clicks")
    func bringingBackHappensOncePerLock() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            server.showAtFront(main, makeKey: true)
            server.place(semis, below: main)

            // Lock #1 -> Unlock #1: semis restored behind main once.
            #expect(await user.store.lockWorkspace())
            await user.settle()
            // Multiple store updates while locked must not overwrite the pre-lock snapshot.
            user.controller.chartsPageViewController.syncFromStore()
            user.controller.syncFromStore()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(server.order(of: [main, semis]) == [main, semis])
            #expect(user.controller.lockWindowCoordinator.restoreCount == 1)

            // Now the user clicks semis to bring it in front of main, and quotes arrive repeatedly (calling showPopOutWindow).
            server.showAtFront(semis, makeKey: true)
            server.clearCalls()
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            for step in 1...4 {
                let px = 190.0 + Double(step)
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                user.controller.chartsPageViewController.syncFromStore()
                await user.settle()
            }
            #expect(server.order(of: [main, semis]) == [semis, main], "repeated syncs must not push semis back behind main")
            #expect(server.calls.isEmpty, "no ordering calls may happen outside a lock/unlock transition: \(server.calls)")
            #expect(user.controller.lockWindowCoordinator.restoreCount == 1)

            // Lock #2 -> Unlock #2: now semis was in front of main and stays in front of main!
            #expect(await user.store.lockWorkspace())
            server.keyWindowNumber = server.number(for: main)
            await user.settle()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(server.order(of: [main, semis]) == [semis, main])
            #expect(user.controller.lockWindowCoordinator.restoreCount == 2)
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 7. Other Windows: AuxiliaryWindowHost (Settings, Shortcuts, About) & Floating Peek

    @Test("Auxiliary window (Settings) behind or in front of main keeps its place after lock/unlock without taking keyboard")
    func settingsKeepsPlaceAfterLock() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)

            user.store.openAuxiliaryWindow("settings")
            let settings = try #require(await user.opensWindow("settings"))
            await user.settle()
            #expect(server.order(of: [main, settings]) == [settings, main])

            // 1. Settings behind main -> stays behind main after lock/unlock.
            server.showAtFront(main, makeKey: true)
            user.controller.auxiliaryWindows?.becameKey(main)
            await user.settle()
            #expect(server.order(of: [main, settings]) == [main, settings])

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(!server.isVisible(settings))

            server.clearCalls()
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 settingsBehind")
            #expect(server.order(of: [main, settings]) == [main, settings])
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(!server.calls.contains {
                if case .orderFront = $0 { return true }
                if case .makeKeyAndOrderFront = $0 { return true }
                return false
            })

            // 2. Settings in front of main -> stays in front of main after lock/unlock, does NOT steal keyboard,
            // and pressing Command-, afterwards focuses Settings again cleanly.
            server.showAtFront(settings, makeKey: true)
            user.controller.auxiliaryWindows?.becameKey(settings)
            await user.settle()
            #expect(server.order(of: [main, settings]) == [settings, main])

            try await Task.sleep(for: .milliseconds(350))
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            server.keyWindowNumber = server.number(for: main)
            await user.settle()
            #expect(!server.isVisible(settings))

            server.clearCalls()
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 settingsInFront")
            #expect(server.order(of: [main, settings]) == [settings, main])
            #expect(server.keyWindowNumber == server.number(for: main))
            #expect(user.store.overlays.auxiliaryWindow == nil, "store agrees that main owns keyboard")
            #expect(user.store.auxiliaryWindow("settings") != nil, "Settings remains open")

            // Command-, focuses Settings again.
            user.store.openSettings()
            await user.settle()
            #expect(server.keyWindowNumber == server.number(for: settings))

            // 3. Open Settings search popover (`SettingsPopoverWindow`) -> lock dismisses it cleanly.
            user.controller.settingsWindowController.opensPopoversInWindows(true)
            user.controller.settingsWindowController.viewModel.stripSearch.open()
            await user.settle()
            #expect(user.controller.settingsWindowController.viewModel.stripSearch.isOpen)
            try await Task.sleep(for: .milliseconds(350))
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(!user.controller.settingsWindowController.viewModel.stripSearch.isOpen)
            #expect(user.controller.settingsWindowController.searchPopoverWindow == nil)
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Floating Peek panel detaches on lock, reattaches above main on unlock without calling orderFront or clobbering Keep on Top")
    func floatingPeekDetachesAndReattachesWithoutOrderFront() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            // Open Keep on Top chart window + floating Peek.
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            user.store.toggleChartsPopOutKeepOnTop(setId: "semis")
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            server.syncLevel(semis)

            user.store.setSelection(.position(id: "NVDA"))
            user.store.openPeek()
            user.store.floatPeek(to: PeekPanelPoint(x: 420, y: 140))
            await user.settle()
            user.controller.peekContainerController.syncLiveFloatingWindowIfApplicable(hostWindow: main)
            let panel = try #require(user.controller.peekContainerController.floatingPanel)
            #expect(server.isAttachedChild(panel, of: main))
            #expect(server.isVisible(panel))
            // Keep on Top chart window lies above floating Peek.
            server.syncLevel(semis)
            #expect(server.order(of: [semis, panel, main]) == [semis, panel, main])

            // Subsequent layout passes must NOT call orderFront(panel) and clobber semis!
            server.clearCalls()
            user.controller.peekContainerController.syncLiveFloatingWindowIfApplicable(hostWindow: main)
            #expect(server.calls.isEmpty, "already-attached floating Peek must not reorder on layout: \(server.calls)")
            #expect(server.order(of: [semis, panel, main]) == [semis, panel, main])

            // Lock: both floating Peek and semis disappear immediately.
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(!server.isAttachedChild(panel, of: main))
            #expect(!server.isVisible(panel))
            #expect(!server.isVisible(semis))

            // Unlock: Peek reattaches as child of main without orderFront, and Keep on Top stays above Peek.
            server.clearCalls()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 floatingPeek")
            #expect(server.isAttachedChild(panel, of: main))
            #expect(server.isVisible(panel))
            #expect(server.order(of: [semis, panel, main]) == [semis, panel, main])
            #expect(!server.calls.contains(.orderFront(server.number(for: panel))),
                    "floating Peek must attach via addChildWindow without calling orderFront")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - 8. Pure Decision Unit Tests (`LockWindowOrderPlan`)

    @Test("LockWindowOrderPlan pure decisions cover all ordering, level, Space, full-screen, minimized, and screen-clamp cases")
    func pureDecisionPlannerCoversAllCases() {
        func rec(_ id: String, visible: Bool = true, min: Bool = false, activeSpace: Bool = true, fs: Bool = false, floating: Bool = false) -> LockWindowRecord<String> {
            LockWindowRecord(id: id, isVisible: visible, isMiniaturized: min, isOnActiveSpace: activeSpace, isFullScreen: fs, isFloating: floating)
        }

        // 1. Mixed floating, above-main, below-main, minimized, hidden, off-Space, full-screen.
        let main = rec("main")
        let capture = LockWindowOrderPlan.captureOnLock(
            orderedFrontToBack: ["f1", "f2", "otherSpace", "fullScreen", "a1", "a2", "main", "b1", "b2"],
            main: main,
            windows: [
                rec("f1", floating: true),
                rec("f2", floating: true),
                rec("otherSpace", activeSpace: false),
                rec("fullScreen", fs: true),
                rec("a1"),
                rec("a2"),
                rec("b1"),
                rec("b2"),
                rec("minimized", visible: false, min: true),
                rec("alreadyHidden", visible: false)
            ]
        )
        #expect(capture.snapshot.floating == ["f1", "f2"])
        #expect(capture.snapshot.aboveMain == ["a1", "a2"])
        #expect(capture.snapshot.belowMain == ["b1", "b2", "otherSpace", "fullScreen"])
        #expect(!capture.toHide.contains("minimized"))
        #expect(!capture.toHide.contains("alreadyHidden"))
        #expect(Set(capture.toHide) == Set(["f1", "f2", "otherSpace", "fullScreen", "a1", "a2", "b1", "b2"]))

        // 2. Restore with a2 closed, b1 deleted, newWin opened while locked.
        let actions = LockWindowOrderPlan.restoreActions(
            snapshot: capture.snapshot,
            eligible: [
                UnlockWindowRecord(id: "f1", isFloating: true, isFullScreen: false),
                UnlockWindowRecord(id: "f2", isFloating: true, isFullScreen: false),
                UnlockWindowRecord(id: "a1", isFloating: false, isFullScreen: false),
                UnlockWindowRecord(id: "b2", isFloating: false, isFullScreen: false),
                UnlockWindowRecord(id: "otherSpace", isFloating: false, isFullScreen: false),
                UnlockWindowRecord(id: "fullScreen", isFloating: false, isFullScreen: true),
                UnlockWindowRecord(id: "newWin", isFloating: false, isFullScreen: false)
            ],
            mainId: "main",
            mainIsVisible: true
        )
        #expect(actions == [
            .orderBelow("newWin", relativeTo: "main"),
            .orderBelow("fullScreen", relativeTo: "main"),
            .orderBelow("otherSpace", relativeTo: "main"),
            .orderBelow("b2", relativeTo: "main"),
            .orderAbove("a1", relativeTo: "main"),
            .orderFrontFloating("f1"),
            .orderBelowFloating("f2", relativeTo: "f1")
        ])

        // 3. Main window in full screen: no normal window may be classified above main.
        let fsMainCapture = LockWindowOrderPlan.captureOnLock(
            orderedFrontToBack: ["c1", "main"],
            main: rec("main", fs: true),
            windows: [rec("c1")]
        )
        #expect(fsMainCapture.snapshot.aboveMain.isEmpty)
        #expect(fsMainCapture.snapshot.belowMain == ["c1"])

        // 4. Both main and chart on the same inactive Space (e.g. auto-lock while user works on another Space).
        let inactiveSpaceCapture = LockWindowOrderPlan.captureOnLock(
            orderedFrontToBack: ["c1", "main", "c2"],
            main: rec("main", activeSpace: false),
            windows: [rec("c1", activeSpace: false), rec("c2", activeSpace: false)]
        )
        #expect(inactiveSpaceCapture.snapshot.aboveMain == ["c1"])
        #expect(inactiveSpaceCapture.snapshot.belowMain == ["c2"])

        // 5. Screen placement detection when display is removed vs kept.
        let d1 = NSRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(LockWindowOrderPlan.needsScreenPlacement(frame: NSRect(x: 1600, y: 100, width: 640, height: 460), visibleFrames: [d1]))
        #expect(!LockWindowOrderPlan.needsScreenPlacement(frame: NSRect(x: 1200, y: 100, width: 640, height: 460), visibleFrames: [d1]))
        #expect(!LockWindowOrderPlan.needsScreenPlacement(frame: NSRect(x: 1600, y: 100, width: 640, height: 460), visibleFrames: []))
    }

    // MARK: - 9. Round 2: Minimized Windows Hide Content and Dock Tile While Locked

    @Test("Round 2 (a): minimized chart and Settings windows hide content and redact Dock tile on lock, restore both and update content on unlock while staying minimized")
    func minimizedWindowHidesContentAndDockTileOnLock() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            user.store.openAuxiliaryWindow("settings")
            await user.settle()
            let semisCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let semis = try #require(semisCtrl.window)
            let settings = try #require(await user.opensWindow("settings"))
            let nvdaTile = try #require(user.controller.chartsPageViewController.popOutPanes["semis"]?.gridView.tileView(of: "NVDA"))
            let originalSemisTitle = semis.title
            let originalSettingsTitle = settings.title

            // Switch to Portfolio so main page is not Charts, then miniaturize both windows.
            await user.press("1", .command)
            await user.settle()
            server.showAtFront(main, makeKey: true)
            server.miniaturize(semis)
            semisCtrl.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: semis))
            server.miniaturize(settings)
            await user.settle()

            let priceBeforeLock = nvdaTile.content.tile.lastText

            // Lock: content hidden, Dock image set to app icon, Dock title set to "Keel", both stay minimized.
            server.clearCalls()
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(server.isMiniaturized(semis) && server.isMiniaturized(settings))
            #expect(semis.contentView?.isHidden == true, "minimized chart content must be hidden on lock")
            #expect(settings.contentView?.isHidden == true, "minimized Settings content must be hidden on lock")
            #expect(semis.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(settings.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(semis.miniwindowTitle == "Keel")
            #expect(settings.miniwindowTitle == "Keel")
            #expect(server.calls.contains(.flushContent(server.number(for: semis))),
                    "minimized chart backing store must be flushed at lock time")
            #expect(server.calls.contains(.flushContent(server.number(for: settings))),
                    "minimized Settings backing store must be flushed at lock time")

            // Quotes while locked must not draw into hidden minimized chart content or flush it again.
            server.clearCalls()
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let targetPrice = (user.store.quote(for: nvda)?.last ?? 185.0) + 3.25
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: targetPrice, bid: targetPrice - 0.01, ask: targetPrice + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            await user.settle()
            #expect(nvdaTile.content.tile.lastText == priceBeforeLock, "quotes must not rebuild hidden chart content while locked")
            #expect(server.calls.isEmpty, "quotes while locked must not touch window content: \(server.calls)")

            // Unlock: content unhidden and up to date, Dock tile restored, both STILL minimized and not opened.
            server.clearCalls()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 minimizedUnlock")
            #expect(server.isMiniaturized(semis) && !server.isVisible(semis))
            #expect(server.isMiniaturized(settings) && !server.isVisible(settings))
            #expect(semis.contentView?.isHidden == false)
            #expect(settings.contentView?.isHidden == false)
            #expect(semis.miniwindowImage == nil)
            #expect(settings.miniwindowImage == nil)
            #expect(semis.miniwindowTitle == originalSemisTitle)
            #expect(settings.miniwindowTitle == originalSettingsTitle)
            #expect(nvdaTile.content.tile.lastText == KeelFormat.price(targetPrice),
                    "minimized chart content must be filled up to date on unlock")
            #expect(server.calls.filter { $0 == .flushContent(server.number(for: semis)) }.count == 1)

            // Subsequent quotes after unlock while STILL minimized must not redraw into the minimized chart.
            let laterPrice = targetPrice + 2.50
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: laterPrice, bid: laterPrice - 0.01, ask: laterPrice + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            await user.settle()
            #expect(nvdaTile.content.tile.lastText == KeelFormat.price(targetPrice),
                    "after the one-time unlock refresh, a still-minimized chart must not rebuild on quotes")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 2 (b): minimized chart and Settings windows opened from Dock while locked keep content hidden the whole time, are taken away, and return behind main on unlock")
    func minimizedWindowOpenedFromDockWhileLockedReturnsBehindMain() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            user.store.openAuxiliaryWindow("settings")
            user.store.openAuxiliaryWindow("settings.shortcuts")
            user.store.openAuxiliaryWindow("settings.about")
            await user.settle()
            let semisCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let semis = try #require(semisCtrl.window)
            let settings = try #require(await user.opensWindow("settings"))
            let shortcuts = try #require(await user.opensWindow("settings.shortcuts"))
            let about = try #require(await user.opensWindow("settings.about"))
            let auxHost = try #require(user.controller.auxiliaryWindows)

            server.showAtFront(main, makeKey: true)
            server.miniaturize(semis)
            semisCtrl.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: semis))
            for aux in [settings, shortcuts, about] {
                server.miniaturize(aux)
                auxHost.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: aux))
            }
            await user.settle()

            #expect(await user.store.lockWorkspace())
            await user.settle()
            // Content is hidden already before any deminiaturize motion begins.
            for win in [semis, settings, shortcuts, about] {
                #expect(win.contentView?.isHidden == true)
                #expect(win.miniwindowImage === NSApplication.shared.applicationIconImage)
                #expect(win.miniwindowTitle == "Keel")
            }

            // User clicks each Dock tile while Keel is locked: deminiaturize safety + didDeminiaturize keep content hidden and take it away.
            semis.deminiaturize(nil)
            server.showAtFront(semis, makeKey: false)
            #expect(semis.contentView?.isHidden == true, "chart content must stay hidden during deminiaturize")
            semisCtrl.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: semis))
            await user.settle()
            #expect(semis.contentView?.isHidden == true)
            #expect(!server.isVisible(semis), "deminiaturized chart window must be taken away while locked")

            for aux in [settings, shortcuts, about] {
                aux.deminiaturize(nil)
                server.showAtFront(aux, makeKey: false)
                #expect(aux.contentView?.isHidden == true, "\(aux.title) content must stay hidden during deminiaturize")
                auxHost.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: aux))
                await user.settle()
                #expect(aux.contentView?.isHidden == true)
                #expect(!server.isVisible(aux), "deminiaturized \(aux.title) window must be taken away while locked")
            }

            // Unlock: all return BEHIND main with content visible and Dock tiles restored.
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 dockOpenedUnlock")
            for win in [semis, settings, shortcuts, about] {
                #expect(server.isVisible(win))
                #expect(win.contentView?.isHidden == false)
                #expect(win.miniwindowImage == nil)
                #expect(win.miniwindowTitle == win.title)
            }
            #expect(server.order(of: [main, semis, settings, shortcuts, about]).first === main,
                    "windows opened from Dock while locked must return behind main on unlock")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 2 point 3: no content stays hidden across new-while-locked, deleted-while-locked, repeated minimize/open during one lock, and consecutive locks")
    func noContentStaysHiddenAcrossEdgeCases() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            let custom = try await user.store.watchlistStore.createList(name: "LockedDeleteSet")
            await user.store.refreshT16UndoAndWatchlists()
            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: custom.id))
            user.store.openAuxiliaryWindow("settings")
            await user.settle()

            let semisCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let semis = try #require(semisCtrl.window)
            let settings = try #require(await user.opensWindow("settings"))
            let auxHost = try #require(user.controller.auxiliaryWindows)

            server.showAtFront(main, makeKey: true)
            server.miniaturize(semis)
            semisCtrl.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: semis))
            server.miniaturize(settings)
            await user.settle()

            // Lock #1:
            #expect(await user.store.lockWorkspace())
            await user.settle()

            // (1) Window made new while locked -> content hidden while locked, never shown.
            #expect(await user.store.popOutChartsSet(id: "etfs"))
            await user.settle()
            let etfs = try #require(user.controller.chartsPageViewController.popOutWindows["etfs"]?.window)
            #expect(etfs.contentView?.isHidden == true)
            #expect(etfs.miniwindowTitle == "Keel")
            #expect(!server.isVisible(etfs))

            // (2) Set deleted while locked -> window closed cleanly.
            _ = try await user.store.watchlistStore.deleteList(id: custom.id)
            await user.store.refreshT16UndoAndWatchlists()
            await user.settle()
            #expect(user.controller.chartsPageViewController.popOutWindows[custom.id] == nil)

            // (3) Minimize / deminiaturize several times during ONE lock (chart AND Settings).
            for _ in 0..<3 {
                server.showAtFront(semis, makeKey: false)
                semisCtrl.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: semis))
                #expect(semis.contentView?.isHidden == true && !server.isVisible(semis))
                server.miniaturize(semis)
                semisCtrl.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: semis))
                #expect(semis.contentView?.isHidden == true && semis.miniwindowTitle == "Keel")

                server.showAtFront(settings, makeKey: false)
                auxHost.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: settings))
                #expect(settings.contentView?.isHidden == true && !server.isVisible(settings))
                server.miniaturize(settings)
                auxHost.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: settings))
                #expect(settings.contentView?.isHidden == true && settings.miniwindowTitle == "Keel")
            }
            // End Lock #1 with one final deminiaturize on semis (so it returns behind main) and settings still minimized.
            server.showAtFront(semis, makeKey: false)
            semisCtrl.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: semis))
            await user.settle()

            // Unlock #1: ALL windows have visible content and restored Dock titles/images!
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 edgeCasesUnlock1")
            #expect(semis.contentView?.isHidden == false && semis.miniwindowImage == nil && semis.miniwindowTitle == semis.title)
            #expect(etfs.contentView?.isHidden == false && etfs.miniwindowImage == nil && etfs.miniwindowTitle == etfs.title)
            #expect(settings.contentView?.isHidden == false && settings.miniwindowImage == nil && settings.miniwindowTitle == settings.title)
            #expect(server.order(of: [main, semis, etfs]).first === main)
            #expect(server.isMiniaturized(settings) && !server.isVisible(settings))

            // (4) Two locks after one another: Lock #2 -> Unlock #2.
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(semis.contentView?.isHidden == true && etfs.contentView?.isHidden == true && settings.contentView?.isHidden == true)
            #expect(semis.miniwindowTitle == "Keel" && etfs.miniwindowTitle == "Keel" && settings.miniwindowTitle == "Keel")

            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 edgeCasesUnlock2")
            #expect(semis.contentView?.isHidden == false && etfs.contentView?.isHidden == false && settings.contentView?.isHidden == false)
            #expect(semis.miniwindowImage == nil && etfs.miniwindowImage == nil && settings.miniwindowImage == nil)
            #expect(semis.miniwindowTitle == semis.title && etfs.miniwindowTitle == etfs.title && settings.miniwindowTitle == settings.title)
            #expect(server.order(of: [main, semis, etfs]).first === main)
            #expect(server.isMiniaturized(settings) && !server.isVisible(settings))
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 2 point 3: lock at the start of the app hides saved chart windows while locked and reveals them behind main on unlock")
    func lockAtStartOfAppRevealsContentCleanly() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a167-launch-lock")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secrets = InMemorySecretStore()
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: folder),
            secretStore: secrets,
            biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")

        // First session: unlock, pop out "semis", and quit cleanly so layout.json remembers it.
        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(!user.store.isLocked)
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
        }

        // Second session: starts LOCKED with saved chart window "semis".
        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let server = VirtualWindowServer()
            server.install(into: user.controller.windowOrder)

            let main = user.window
            server.showAtFront(main, makeKey: true)
            #expect(user.store.isLocked, "app must start locked when PIN is set")
            user.controller.chartsPageViewController.isMainWindowShown = true
            await user.settle()

            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            #expect(!server.isVisible(semis), "saved chart window must not appear while locked at launch")
            #expect(semis.contentView?.isHidden == true, "content must be hidden while locked at launch")
            #expect(semis.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(semis.miniwindowTitle == "Keel")

            // Unlock: content is visible, Dock tile restored, window stands behind main.
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            MainWindowMinimizedLockA173Tests.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "A167 launchLockUnlock")
            #expect(server.isVisible(semis))
            #expect(server.order(of: [main, semis]) == [main, semis])
            #expect(semis.contentView?.isHidden == false)
            #expect(semis.miniwindowImage == nil)
            #expect(semis.miniwindowTitle == semis.title)
            #expect(AppUserStage.screenIsEmpty)
        }
    }
}
