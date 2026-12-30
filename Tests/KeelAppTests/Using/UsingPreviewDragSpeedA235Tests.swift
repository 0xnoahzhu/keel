import AppKit
import Darwin
import Foundation
import ObjectiveC
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A235: verifies that the first title-bar drag of the Peek preview panel is as smooth as every
/// later drag without slowing down opening, keeps the docked card inside the main window, restores it
/// cleanly on press/cancel without dragging, keeps floating previews updating while the main window is
/// covered, and preserves all preview behaviors.
@Suite("Using the app: A235 preview first drag speed", .serialized)
@MainActor
struct UsingPreviewDragSpeedA235Tests {

    private struct StepTiming {
        let label: String
        let sendMs: Double
        let layoutMs: Double
        let displayMs: Double
        let flushMs: Double
        let totalMs: Double
        let cpuMs: Double
        let vmBuilds: Int
        let observerFires: Int
        let glassLayouts: Int
        let glassMoves: Int
        let glassDraws: Int
        let createdPanel: Bool
        let reparentedCard: Bool
    }

    private struct DragMeasurement {
        let name: String
        let steps: [StepTiming]
        let startOrigin: CGPoint
        let endOrigin: CGPoint
        let endedFloating: Bool

        var downStep: StepTiming {
            steps.first(where: { $0.label == "down" })!
        }

        var upStep: StepTiming {
            steps.first(where: { $0.label == "up" })!
        }

        var moveSteps: [StepTiming] {
            steps.filter { $0.label.hasPrefix("move-") }
        }

        var slowestMove: StepTiming {
            moveSteps.max(by: { $0.totalMs < $1.totalMs })!
        }

        var slowestMoveCPU: StepTiming {
            moveSteps.max(by: { $0.cpuMs < $1.cpuMs })!
        }

        var medianMoveMs: Double {
            let sorted = moveSteps.map(\.totalMs).sorted()
            guard !sorted.isEmpty else { return 0 }
            return sorted[sorted.count / 2]
        }

        var totalMs: Double {
            steps.reduce(0) { $0 + $1.totalMs }
        }

        var moveObserverFires: Int {
            moveSteps.reduce(0) { $0 + $1.observerFires }
        }

        var moveVMBuilds: Int {
            moveSteps.reduce(0) { $0 + $1.vmBuilds }
        }

        var moveGlassDraws: Int {
            moveSteps.reduce(0) { $0 + $1.glassDraws }
        }

        var moveReparentCount: Int {
            moveSteps.filter(\.reparentedCard).count
        }
    }

    private static var overriddenScreenMouse: CGPoint?

    private static func withOverriddenMouseLocation<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        let sel = #selector(getter: NSEvent.mouseLocation)
        guard let meta = object_getClass(NSEvent.self),
              let method = class_getInstanceMethod(meta, sel) else {
            return try await body()
        }
        let previousIMP = method_getImplementation(method)
        typealias Fn = @convention(c) (AnyObject, Selector) -> NSPoint
        let previousFn = unsafeBitCast(previousIMP, to: Fn.self)
        let block: @convention(block) (AnyObject) -> NSPoint = { obj in
            if Thread.isMainThread, let pt = MainActor.assumeIsolated({ Self.overriddenScreenMouse }) {
                return pt
            }
            return previousFn(obj, sel)
        }
        let replacementIMP = imp_implementationWithBlock(block)
        method_setImplementation(method, replacementIMP)
        defer {
            overriddenScreenMouse = nil
            method_setImplementation(method, previousIMP)
            imp_removeBlock(replacementIMP)
        }
        return try await body()
    }

    private static func ms(since start: ContinuousClock.Instant) -> Double {
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count / 2]
    }

    private static func allGlassBodies(in root: NSView) -> [KeelGlassBody] {
        var result: [KeelGlassBody] = []
        func walk(_ view: NSView) {
            if let body = view as? KeelGlassBody {
                result.append(body)
            }
            for child in view.subviews {
                walk(child)
            }
        }
        walk(root)
        return result
    }

    private static func isWindowOnScreen(_ window: NSWindow) -> Bool {
        (NSWindow.windowNumbers(options: []) ?? []).contains { $0.intValue == window.windowNumber }
    }

    /// Configures `WindowOrderSystem` on `user.controller` so `PeekFloatingPanel` attaches and detaches
    /// using real `addChildWindow` / `removeChildWindow` off-screen without ever ordering any window onto screen (Rule 15).
    private static func enableOffscreenLiveFloatingPanel(on user: AppUser) {
        let order = user.controller.windowOrder
        order.canOrderWindows = { true }
        order.attachChildWindow = { parent, child in
            child.alphaValue = 0
            child.ignoresMouseEvents = true
            let wasParentVisible = parent.isVisible
            AppUserStage.takeOffStage(parent)
            parent.addChildWindow(child, ordered: .above)
            AppUserStage.putOnStage(child)
            if wasParentVisible {
                AppUserStage.putOnStage(parent)
            }
        }
        order.detachChildWindow = { parent, child in
            parent.removeChildWindow(child)
            AppUserStage.takeOffStage(child)
        }
        order.orderOut = { win in
            AppUserStage.takeOffStage(win)
        }
        order.childWindowParent = { $0.parent }
    }

    private static func titleBarPoint(in peek: PeekContainerController) -> (window: NSWindow, localInWindow: CGPoint, screen: CGPoint)? {
        let header = peek.headerAndTabsView
        guard let targetWindow = header.window else { return nil }
        header.layoutSubtreeIfNeeded()
        // Pick a clear title-bar point away from the close button (left) and Open button (right).
        let localInHeader = CGPoint(x: header.bounds.width * 0.45, y: PeekHeaderAndTabsView.titleBarHeight * 0.5)
        let localInWindow = header.convert(localInHeader, to: nil)
        let screen = targetWindow.convertPoint(toScreen: localInWindow)
        return (targetWindow, localInWindow, screen)
    }

    private static func sendMouseEvent(
        type: NSEvent.EventType,
        in targetWindow: NSWindow,
        screenPoint: CGPoint,
        clickCount: Int = 1,
        eventNumber: inout Int
    ) throws {
        overriddenScreenMouse = screenPoint
        let winPt = targetWindow.convertPoint(fromScreen: screenPoint)
        eventNumber += 1
        let isDown = type == .leftMouseDown || type == .leftMouseDragged
        let event = try #require(NSEvent.mouseEvent(
            with: type,
            location: winPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: targetWindow.windowNumber,
            context: nil,
            eventNumber: eventNumber,
            clickCount: clickCount,
            pressure: isDown ? 1 : 0
        ))
        targetWindow.sendEvent(event)
    }

    private static func runTimedDrag(
        name: String,
        user: AppUser,
        moves: Int = 30,
        stepDX: CGFloat = -4,
        stepDY: CGFloat = 2
    ) throws -> DragMeasurement {
        let peek = user.controller.peekContainerController
        let store = user.store
        let bodies = allGlassBodies(in: peek.cardView)
        var eventNumber = 5000
        var observerCount = 0
        let obsToken = store.addObserver(isVisible: { true }) {
            observerCount += 1
        }
        defer { store.removeObserver(obsToken) }

        let startInfo = try #require(titleBarPoint(in: peek), "Peek title bar must be in a window before drag \(name)")
        let targetWindow = startInfo.window
        let startScreen = startInfo.screen
        let startOrigin = peek.view.frame.origin

        var steps: [StepTiming] = []
        steps.reserveCapacity(moves + 2)

        func measureStep(label: String, eventType: NSEvent.EventType, screenPoint: CGPoint, clickCount: Int) throws {
            overriddenScreenMouse = screenPoint
            let winPt = targetWindow.convertPoint(fromScreen: screenPoint)
            eventNumber += 1
            let isDown = eventType == .leftMouseDown || eventType == .leftMouseDragged
            let event = try #require(NSEvent.mouseEvent(
                with: eventType,
                location: winPt,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: targetWindow.windowNumber,
                context: nil,
                eventNumber: eventNumber,
                clickCount: clickCount,
                pressure: isDown ? 1 : 0
            ))

            let vmBefore = store.viewModelBuildCount
            let obsBefore = observerCount
            let panelBefore = peek.floatingPanel
            let superBefore = peek.cardView.superview
            for b in bodies { b.resetActivityCounters() }

            let t0 = ContinuousClock.now
            let c0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            targetWindow.sendEvent(event)
            let t1 = ContinuousClock.now

            user.window.layoutIfNeeded()
            peek.floatingPanel?.layoutIfNeeded()
            let t2 = ContinuousClock.now

            user.window.displayIfNeeded()
            peek.floatingPanel?.displayIfNeeded()
            let t3 = ContinuousClock.now

            CATransaction.flush()
            let t4 = ContinuousClock.now
            let c1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)

            let sendMs = Double((t1 - t0).components.seconds) * 1000.0 + Double((t1 - t0).components.attoseconds) / 1e15
            let layoutMs = Double((t2 - t1).components.seconds) * 1000.0 + Double((t2 - t1).components.attoseconds) / 1e15
            let displayMs = Double((t3 - t2).components.seconds) * 1000.0 + Double((t3 - t2).components.attoseconds) / 1e15
            let flushMs = Double((t4 - t3).components.seconds) * 1000.0 + Double((t4 - t3).components.attoseconds) / 1e15
            let totalMs = Double((t4 - t0).components.seconds) * 1000.0 + Double((t4 - t0).components.attoseconds) / 1e15
            let cpuMs = Double(c1 &- c0) / 1_000_000.0

            steps.append(StepTiming(
                label: label,
                sendMs: sendMs,
                layoutMs: layoutMs,
                displayMs: displayMs,
                flushMs: flushMs,
                totalMs: totalMs,
                cpuMs: cpuMs,
                vmBuilds: store.viewModelBuildCount - vmBefore,
                observerFires: observerCount - obsBefore,
                glassLayouts: bodies.reduce(0) { $0 + $1.layoutCount },
                glassMoves: bodies.reduce(0) { $0 + $1.moveCount },
                glassDraws: bodies.reduce(0) { $0 + $1.drawCount },
                createdPanel: panelBefore == nil && peek.floatingPanel != nil,
                reparentedCard: superBefore !== peek.cardView.superview
            ))
        }

        // Mouse down
        try measureStep(label: "down", eventType: .leftMouseDown, screenPoint: startScreen, clickCount: 1)

        // 30 moves (screen Y grows upward, flipped workspace Y grows downward)
        var currentScreen = startScreen
        for i in 1...moves {
            currentScreen = CGPoint(x: currentScreen.x + stepDX, y: currentScreen.y - stepDY)
            try measureStep(label: "move-\(i)", eventType: .leftMouseDragged, screenPoint: currentScreen, clickCount: 1)
        }

        // Mouse up
        try measureStep(label: "up", eventType: .leftMouseUp, screenPoint: currentScreen, clickCount: 1)

        return DragMeasurement(
            name: name,
            steps: steps,
            startOrigin: startOrigin,
            endOrigin: peek.view.frame.origin,
            endedFloating: store.overlays.isPeekFloating
        )
    }

    private static func formatSummary(_ m: DragMeasurement) -> String {
        let down = m.downStep
        let slowestMove = m.slowestMove
        let slowestCPU = m.slowestMoveCPU
        let up = m.upStep
        return String(
            format: "[%@] down=%.2fms(cpu=%.2f send=%.2f lay=%.2f disp=%.2f fl=%.2f newP=%@ rep=%@ gD=%d) slowestMove=%@(%.2fms cpu=%.2f: send=%.2f lay=%.2f disp=%.2f fl=%.2f) maxMoveCPU=%@(%.2fms) medianMove=%.2fms up=%.2fms moveVM=%d moveObs=%d moveGD=%d moveRep=%d origin=(%.1f,%.1f)->(%.1f,%.1f)",
            m.name,
            down.totalMs, down.cpuMs, down.sendMs, down.layoutMs, down.displayMs, down.flushMs,
            down.createdPanel ? "Y" : "N", down.reparentedCard ? "Y" : "N", down.glassDraws,
            slowestMove.label, slowestMove.totalMs, slowestMove.cpuMs,
            slowestMove.sendMs, slowestMove.layoutMs, slowestMove.displayMs, slowestMove.flushMs,
            slowestCPU.label, slowestCPU.cpuMs,
            m.medianMoveMs, up.totalMs,
            m.moveVMBuilds, m.moveObserverFires, m.moveGlassDraws, m.moveReparentCount,
            m.startOrigin.x, m.startOrigin.y, m.endOrigin.x, m.endOrigin.y
        )
    }

    @Test("First title-bar drag after opening preview is as smooth as the second drag")
    func firstDragIsAsSmoothAsSecondDrag() async throws {
        GlassStage.prepare()
        let prevGlass = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevGlass }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            Self.enableOffscreenLiveFloatingPanel(on: user)

            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            user.window.layoutIfNeeded()
            user.window.displayIfNeeded()
            CATransaction.flush()

            var drag1SlowestMoveWalls: [Double] = []
            var drag2SlowestMoveWalls: [Double] = []
            var drag1SlowestMoveCPUs: [Double] = []
            var drag2SlowestMoveCPUs: [Double] = []
            var drag1MedianWalls: [Double] = []
            var drag2MedianWalls: [Double] = []
            var logLines: [String] = []

            let peek = user.controller.peekContainerController

            try await Self.withOverriddenMouseLocation {
                for trial in 1...3 {
                    let tOpen0 = ContinuousClock.now
                    user.store.openPeek()
                    user.window.layoutIfNeeded()
                    user.window.displayIfNeeded()
                    CATransaction.flush()
                    let openSyncMs = Self.ms(since: tOpen0)
                    await user.settle()
                    user.window.layoutIfNeeded()
                    user.window.displayIfNeeded()
                    CATransaction.flush()
                    logLines.append(String(format: "[trial-%d OPEN] sync=%.2fms", trial, openSyncMs))

                    // While docked, the preview card stays in the main window; the floating panel is only
                    // pre-created off-screen and not attached, with normal floating level/hidesOnDeactivate.
                    #expect(peek.viewModel.kind == .stockPosition)
                    #expect(peek.viewModel.isDocked)
                    #expect(!peek.isWindowOfItsOwn)
                    #expect(peek.cardView.window === user.window)
                    #expect(peek.floatingPanel != nil, "Floating panel window should be pre-created off-screen while idle")
                    #expect(peek.floatingPanel?.parent == nil, "Pre-created floating panel must stay unattached while docked")
                    #expect(peek.floatingPanel?.isVisible == false)
                    #expect(peek.floatingPanel?.level == .floating)
                    #expect(peek.floatingPanel?.hidesOnDeactivate == true)

                    let drag1 = try Self.runTimedDrag(name: "trial-\(trial)-drag1", user: user, moves: 30, stepDX: -4, stepDY: 2)
                    logLines.append(Self.formatSummary(drag1))
                    #expect(!drag1.downStep.createdPanel, "First press must reuse the pre-created floating panel")
                    #expect(drag1.downStep.reparentedCard, "Card moves into the floating panel on mouse-down before motion starts")
                    #expect(drag1.endedFloating)
                    #expect(peek.isWindowOfItsOwn)
                    #expect(peek.cardView.window === peek.floatingPanel)
                    #expect(peek.floatingPanel?.parent === user.window)
                    #expect(abs((drag1.endOrigin.x - drag1.startOrigin.x) - (-120.0)) <= 1.0,
                            "First drag must move all 30 steps without dropping: \(drag1.startOrigin) -> \(drag1.endOrigin)")
                    #expect(abs((drag1.endOrigin.y - drag1.startOrigin.y) - 60.0) <= 1.0,
                            "First drag must move all 30 vertical steps without dropping: \(drag1.startOrigin) -> \(drag1.endOrigin)")
                    #expect(drag1.moveVMBuilds == 0, "First drag moves must not rebuild view models")
                    #expect(drag1.moveObserverFires == 0, "First drag moves must not broadcast to unrelated pages")
                    #expect(drag1.moveGlassDraws == 0, "First drag moves must not redraw glass bodies")
                    #expect(drag1.moveReparentCount == 0, "First drag moves must not reparent the card mid-drag")
                    #expect(!Self.isWindowOnScreen(user.window))
                    if let fp = peek.floatingPanel {
                        #expect(!Self.isWindowOnScreen(fp))
                    }

                    let drag2 = try Self.runTimedDrag(name: "trial-\(trial)-drag2", user: user, moves: 30, stepDX: -4, stepDY: 2)
                    logLines.append(Self.formatSummary(drag2))
                    #expect(drag2.endedFloating)
                    #expect(abs((drag2.endOrigin.x - drag2.startOrigin.x) - (-120.0)) <= 1.0)
                    #expect(abs((drag2.endOrigin.y - drag2.startOrigin.y) - 60.0) <= 1.0)
                    #expect(drag2.moveVMBuilds == 0)
                    #expect(drag2.moveObserverFires == 0)
                    #expect(drag2.moveGlassDraws == 0)
                    #expect(drag2.moveReparentCount == 0)

                    drag1SlowestMoveWalls.append(drag1.slowestMove.totalMs)
                    drag2SlowestMoveWalls.append(drag2.slowestMove.totalMs)
                    drag1SlowestMoveCPUs.append(drag1.slowestMoveCPU.cpuMs)
                    drag2SlowestMoveCPUs.append(drag2.slowestMoveCPU.cpuMs)
                    drag1MedianWalls.append(drag1.medianMoveMs)
                    drag2MedianWalls.append(drag2.medianMoveMs)

                    // Close Peek completely before the next fresh-open trial (releasing `floatingPanel`).
                    user.store.closePeek()
                    await user.settle()
                    user.window.layoutIfNeeded()
                    #expect(peek.floatingPanel == nil, "Closing Peek must release floatingPanel")
                    #expect(peek.cardView.window === user.window)
                }
            }

            let d1SlowestMoveWall = Self.median(drag1SlowestMoveWalls)
            let d2SlowestMoveWall = Self.median(drag2SlowestMoveWalls)
            let d1SlowestMoveCPU = Self.median(drag1SlowestMoveCPUs)
            let d2SlowestMoveCPU = Self.median(drag2SlowestMoveCPUs)
            let d1MedianWall = Self.median(drag1MedianWalls)
            let d2MedianWall = Self.median(drag2MedianWalls)
            let report = logLines.joined(separator: "\n")
            if let path = ProcessInfo.processInfo.environment["KEEL_A235_LOG"], !path.isEmpty {
                try? report.write(toFile: path, atomically: true, encoding: .utf8)
            }

            // Machine-speed-independent comparison: slowest move CPU of first drag <= 2x second drag.
            #expect(
                d1SlowestMoveCPU <= d2SlowestMoveCPU * 2.0,
                "Median slowest-move CPU of first drag (\(String(format: "%.2f", d1SlowestMoveCPU)) ms) exceeded 2x second drag (\(String(format: "%.2f", d2SlowestMoveCPU)) ms):\n\(report)"
            )
            // Median wall-clock move time of first drag matches second drag within 2x.
            #expect(
                d1MedianWall <= d2MedianWall * 2.0,
                "Median move wall time of first drag (\(String(format: "%.2f", d1MedianWall)) ms) exceeded 2x second drag (\(String(format: "%.2f", d2MedianWall)) ms):\n\(report)"
            )
            // Wall-clock slowest move stays under one 60 Hz frame (16.67 ms) when second drag is under one frame.
            if d2SlowestMoveWall < 16.67 {
                #expect(
                    d1SlowestMoveWall < 16.67,
                    "Median slowest move wall time of first drag (\(String(format: "%.2f", d1SlowestMoveWall)) ms) exceeded one 60 Hz frame:\n\(report)"
                )
            }
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("In-window drag without floating panel also avoids per-move rebuilds and stays smooth")
    func inWindowDragAvoidsRebuildsAndBroadcasts() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            user.store.openPeek()
            await user.settle()
            user.window.layoutIfNeeded()
            user.window.displayIfNeeded()
            CATransaction.flush()

            try await Self.withOverriddenMouseLocation {
                let drag1 = try Self.runTimedDrag(name: "inwin-drag1", user: user, moves: 30, stepDX: -4, stepDY: 2)
                let drag2 = try Self.runTimedDrag(name: "inwin-drag2", user: user, moves: 30, stepDX: -4, stepDY: 2)

                #expect(drag1.endedFloating && drag2.endedFloating)
                #expect(abs((drag1.endOrigin.x - drag1.startOrigin.x) - (-120.0)) <= 1.0)
                #expect(abs((drag2.endOrigin.x - drag2.startOrigin.x) - (-120.0)) <= 1.0)
                #expect(drag1.moveVMBuilds == 0 && drag2.moveVMBuilds == 0)
                #expect(drag1.moveObserverFires == 0 && drag2.moveObserverFires == 0)
                #expect(drag1.slowestMoveCPU.cpuMs <= drag2.slowestMoveCPU.cpuMs * 2.0)
                #expect(drag1.medianMoveMs <= drag2.medianMoveMs * 2.0)
            }
        }
    }

    @Test("Docked title-bar click, sub-threshold press, double-click, and key-loss restore card to main window")
    func dockedTitleBarPressWithoutDragRestoresCardToMainWindow() async throws {
        GlassStage.prepare()
        let prevGlass = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevGlass }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            Self.enableOffscreenLiveFloatingPanel(on: user)

            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            user.store.openPeek()
            await user.settle()
            user.window.layoutIfNeeded()

            let peek = user.controller.peekContainerController
            let dockedFrame = peek.view.frame
            let expectedPanelScreenFrame = PeekFloatingPanel.screenFrame(
                forWorkspacePanelRect: CGRect(origin: dockedFrame.origin, size: CGSize(width: PeekContainerController.dockedWidth, height: peek.fittedPanelHeight)),
                inHostWindow: user.window
            )
            var eventNumber = 7000

            try await Self.withOverriddenMouseLocation {
                // 1. Plain click (0 pt movement): mouseDown holds card in floating panel at exact same place;
                // mouseUp restores card to main window immediately without floating.
                let clickInfo = try #require(Self.titleBarPoint(in: peek))
                #expect(clickInfo.window === user.window)
                try Self.sendMouseEvent(type: .leftMouseDown, in: user.window, screenPoint: clickInfo.screen, eventNumber: &eventNumber)
                #expect(peek.cardView.window === peek.floatingPanel)
                #expect(peek.floatingPanel?.parent === user.window)
                #expect(peek.floatingPanel?.frame == expectedPanelScreenFrame)

                try Self.sendMouseEvent(type: .leftMouseUp, in: user.window, screenPoint: clickInfo.screen, eventNumber: &eventNumber)
                #expect(peek.viewModel.isDocked)
                #expect(!peek.isWindowOfItsOwn)
                #expect(peek.cardView.window === user.window)
                #expect(peek.floatingPanel != nil)
                #expect(peek.floatingPanel?.parent == nil)
                #expect(peek.view.frame == dockedFrame)

                // 2. Sub-threshold drag (<= 3 pt): stays docked and restores card to main window on mouseUp.
                let subInfo = try #require(Self.titleBarPoint(in: peek))
                try Self.sendMouseEvent(type: .leftMouseDown, in: user.window, screenPoint: subInfo.screen, eventNumber: &eventNumber)
                #expect(peek.cardView.window === peek.floatingPanel)
                let movedSmall = CGPoint(x: subInfo.screen.x - 1.5, y: subInfo.screen.y - 1.0)
                try Self.sendMouseEvent(type: .leftMouseDragged, in: user.window, screenPoint: movedSmall, eventNumber: &eventNumber)
                #expect(!user.store.overlays.isPeekFloating)
                try Self.sendMouseEvent(type: .leftMouseUp, in: user.window, screenPoint: movedSmall, eventNumber: &eventNumber)
                #expect(peek.viewModel.isDocked)
                #expect(peek.cardView.window === user.window)
                #expect(peek.floatingPanel?.parent == nil)
                #expect(peek.view.frame == dockedFrame)

                // 3. Double-click on docked title bar keeps card in main window at the exact same place.
                let dblInfo = try #require(Self.titleBarPoint(in: peek))
                try Self.sendMouseEvent(type: .leftMouseDown, in: user.window, screenPoint: dblInfo.screen, clickCount: 1, eventNumber: &eventNumber)
                try Self.sendMouseEvent(type: .leftMouseUp, in: user.window, screenPoint: dblInfo.screen, clickCount: 1, eventNumber: &eventNumber)
                try Self.sendMouseEvent(type: .leftMouseDown, in: user.window, screenPoint: dblInfo.screen, clickCount: 2, eventNumber: &eventNumber)
                try Self.sendMouseEvent(type: .leftMouseUp, in: user.window, screenPoint: dblInfo.screen, clickCount: 2, eventNumber: &eventNumber)
                #expect(peek.viewModel.isDocked)
                #expect(peek.cardView.window === user.window)
                #expect(peek.floatingPanel?.parent == nil)
                #expect(peek.view.frame == dockedFrame)

                // 4. Key-loss during title-bar press cancels cleanly and restores card to main window.
                let cancelInfo = try #require(Self.titleBarPoint(in: peek))
                try Self.sendMouseEvent(type: .leftMouseDown, in: user.window, screenPoint: cancelInfo.screen, eventNumber: &eventNumber)
                #expect(peek.headerAndTabsView.isDraggingTitleBar)
                #expect(peek.cardView.window === peek.floatingPanel)
                user.window.resignKey()
                #expect(!peek.headerAndTabsView.isDraggingTitleBar)
                #expect(peek.cardView.window === user.window)
                #expect(peek.floatingPanel?.parent == nil)
                #expect(peek.view.frame == dockedFrame)
            }
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Floating preview keeps updating while main window is covered; docked preview rests")
    func floatingPreviewUpdatesWhileMainWindowIsCovered() async throws {
        GlassStage.prepare()
        let prevGlass = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevGlass }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            Self.enableOffscreenLiveFloatingPanel(on: user)

            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            user.store.openPeek()
            await user.settle()
            user.window.layoutIfNeeded()

            let peek = user.controller.peekContainerController
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))

            // 1. While docked (panel unattached) and main window covered, Peek receives at most the one-time
            // going-out-of-sight delivery and then rests on subsequent quote updates until the main window is seen again.
            #expect(peek.viewModel.isDocked)
            #expect(peek.floatingPanel?.parent == nil)
            user.store.setMainWindowSeen(false)
            user.broker.publishForTests([.quoteUpdated(contractId: nvda.id, quote: Quote(
                symbol: "NVDA", last: 199.25, previousClose: 178, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()
            let lastWhileCovered = peek.viewModel.head.quoteColumn?.lastText
            user.broker.publishForTests([.quoteUpdated(contractId: nvda.id, quote: Quote(
                symbol: "NVDA", last: 203.50, previousClose: 178, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()
            #expect(
                peek.viewModel.head.quoteColumn?.lastText == lastWhileCovered,
                "Docked preview must rest on subsequent quotes while main window is covered"
            )

            // Uncovering the main window catches the docked preview up immediately.
            user.store.setMainWindowSeen(true)
            await user.settle()
            #expect(peek.viewModel.head.quoteColumn?.lastText == "203.50")

            // 2. Float Peek into its attached floating panel, then cover the main window (e.g. behind Charts).
            try await Self.withOverriddenMouseLocation {
                let drag = try Self.runTimedDrag(name: "float-before-cover", user: user, moves: 10, stepDX: -4, stepDY: 2)
                #expect(drag.endedFloating)
            }
            #expect(peek.isWindowOfItsOwn)
            #expect(peek.floatingPanel?.parent === user.window)

            user.store.setMainWindowSeen(false)
            user.broker.publishForTests([.quoteUpdated(contractId: nvda.id, quote: Quote(
                symbol: "NVDA", last: 207.75, previousClose: 178, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()
            #expect(
                peek.viewModel.head.quoteColumn?.lastText == "207.75",
                "Attached floating preview must update on first quote while main window is covered"
            )
            // A second quote proves the floating panel stays continuously visible (not just a one-time delivery).
            user.broker.publishForTests([.quoteUpdated(contractId: nvda.id, quote: Quote(
                symbol: "NVDA", last: 211.50, previousClose: 178, feedKind: .live, lastTradeTimestamp: user.clock.now
            ))])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()
            #expect(
                peek.viewModel.head.quoteColumn?.lastText == "211.50",
                "Attached floating preview must keep updating continuously while main window is covered"
            )

            // 3. Locking while the main window is covered still takes the attached floating panel away.
            _ = await user.store.lockWorkspace()
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(peek.floatingPanel?.parent == nil)
            #expect(peek.cardView.window === user.window)
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("All preview behaviors remain intact with live floating panel: dock, drag back, close, lock, sheets, kinds, light/dark, Chinese, narrow, VoiceOver, immediate drag")
    func allPreviewBehaviorsPreserved() async throws {
        GlassStage.prepare()
        let prevGlass = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevGlass }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            Self.enableOffscreenLiveFloatingPanel(on: user)

            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()

            let peek = user.controller.peekContainerController
            // 1. Immediate drag before idle panel creation completes (fallback path creates panel on down and tracks all 30 moves).
            user.store.openPeek()
            user.window.layoutIfNeeded()
            try await Self.withOverriddenMouseLocation {
                let immediate = try Self.runTimedDrag(name: "immediate-before-idle", user: user, moves: 30, stepDX: -4, stepDY: 2)
                #expect(immediate.endedFloating)
                #expect(immediate.moveReparentCount == 0 && immediate.moveVMBuilds == 0)
                #expect(abs((immediate.endOrigin.x - immediate.startOrigin.x) - (-120.0)) <= 1.0)
                #expect(abs((immediate.endOrigin.y - immediate.startOrigin.y) - 60.0) <= 1.0)
                #expect(peek.cardView.window === peek.floatingPanel)
                #expect(peek.floatingPanel?.parent === user.window)
            }

            // 2. Double-click title bar docks home into main window; floating panel detaches.
            peek.headerAndTabsView.onDoubleClickTitleBar?()
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(peek.viewModel.isDocked)
            #expect(!peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === user.window)
            #expect(peek.floatingPanel?.parent == nil)
            #expect(peek.view.frame.minX == 866.0)

            // 3. Drag off again (docked -> floating), then drag back right.
            try await Self.withOverriddenMouseLocation {
                let out = try Self.runTimedDrag(name: "drag-out-after-dock", user: user, moves: 30, stepDX: -4, stepDY: 2)
                #expect(out.endedFloating && out.moveReparentCount == 0 && out.moveVMBuilds == 0)
                #expect(!out.downStep.createdPanel)
                #expect(peek.cardView.window === peek.floatingPanel)
                #expect(peek.floatingPanel?.parent === user.window)

                let back = try Self.runTimedDrag(name: "drag-back", user: user, moves: 15, stepDX: 4, stepDY: -2)
                #expect(back.endedFloating && back.moveVMBuilds == 0 && back.moveReparentCount == 0)
                #expect(abs((back.endOrigin.x - back.startOrigin.x) - 60.0) <= 1.0)
            }

            // 4. Sheet (Order Window), Popover (Command Palette), and Lock take cardView back into main window.
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            user.window.layoutIfNeeded()
            #expect(!peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === user.window)
            #expect(peek.floatingPanel?.parent == nil)
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))
            user.window.layoutIfNeeded()
            #expect(peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === peek.floatingPanel)

            await user.press("k", .command)
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(!peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === user.window)
            await user.press(.escape)
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === peek.floatingPanel)

            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            user.window.layoutIfNeeded()
            #expect(!peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === user.window)
            #expect(peek.floatingPanel?.parent == nil)
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === peek.floatingPanel)

            // 5. Light and dark appearance switch updates the floating panel appearance.
            for (name, expected) in [("Light", NSAppearance.Name.aqua), ("Dark", .darkAqua)] {
                try await user.chooses("View", "Appearance", name)
                await user.settle()
                user.window.layoutIfNeeded()
                #expect(peek.floatingPanel?.appearance?.name == expected)
            }

            // 6. VoiceOver accessibility label and close button stay intact inside floating panel.
            #expect(!(peek.cardView.accessibilityLabel() ?? "").isEmpty)
            #expect(peek.headerAndTabsView.closeButton.isAccessibilityElement())

            // 7. Round close button closes Peek and releases floatingPanel.
            peek.headerAndTabsView.onClose?()
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(!user.store.overlays.isPeekOpen)
            #expect(peek.floatingPanel == nil)

            // 8. Multiple preview kinds (option position, working order, symbol, index) open and drag cleanly.
            let kindsToCheck: [(label: String, select: @MainActor () async -> Void, expectedKind: PeekKind)] = [
                ("optionPosition", {
                    if let opt = user.store.effectivePositions.first(where: { $0.contract.kind == .option }) {
                        user.store.setSelection(.position(id: opt.id))
                    }
                }, .optionPosition),
                ("workingOrder", {
                    user.store.selectPortfolioTab(.orders)
                    if let ord = user.store.effectiveOpenOrders.first {
                        user.store.setSelection(.order(id: ord.id))
                    }
                }, .workingOrder),
                ("symbol", {
                    await user.store.navigate(to: .trade)
                    user.store.setSelection(.symbol("AAPL"))
                }, .symbol),
                ("index", {
                    user.store.setSelection(.index("SPX"))
                }, .index),
            ]
            try await Self.withOverriddenMouseLocation {
                for item in kindsToCheck {
                    await item.select()
                    await user.settle()
                    user.store.openPeek()
                    await user.settle()
                    user.window.layoutIfNeeded()
                    #expect(peek.viewModel.kind == item.expectedKind, "Expected \(item.expectedKind) for \(item.label)")
                    #expect(peek.cardView.window === user.window)
                    #expect(peek.floatingPanel?.parent == nil)
                    let drag = try Self.runTimedDrag(name: "kind-\(item.label)", user: user, moves: 10, stepDX: -4, stepDY: 2)
                    #expect(drag.endedFloating && drag.moveVMBuilds == 0 && drag.moveReparentCount == 0,
                            "\(item.label) failed smooth first drag: \(Self.formatSummary(drag))")
                    #expect(abs((drag.endOrigin.x - drag.startOrigin.x) - (-40.0)) <= 1.0)
                    user.store.closePeek()
                    await user.settle()
                    user.window.layoutIfNeeded()
                    #expect(peek.floatingPanel == nil)
                }
            }

            #expect(AppUserStage.screenIsEmpty)
        }

        // 9. Chinese (`zh-Hans`) + narrow window (`1000 × 600`) + Increase Contrast
        let zh = KeelSettings(language: .simplifiedChinese)
        try await AppUser.opensKeel(width: 1000, height: 600, settings: zh) { user in
            user.marketMoves = false
            Self.enableOffscreenLiveFloatingPanel(on: user)
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: true, showBorders: false, reduceMotion: true)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.settle()
            user.store.openPeek()
            await user.settle()
            user.window.layoutIfNeeded()
            try await Self.withOverriddenMouseLocation {
                let drag = try Self.runTimedDrag(name: "zh-narrow-drag1", user: user, moves: 15, stepDX: -4, stepDY: 2)
                #expect(drag.endedFloating && drag.moveVMBuilds == 0 && drag.moveReparentCount == 0)
                #expect(abs((drag.endOrigin.x - drag.startOrigin.x) - (-60.0)) <= 1.0)
            }
            user.store.closePeek()
            await user.settle()
            user.window.layoutIfNeeded()
            #expect(user.controller.peekContainerController.floatingPanel == nil)
            #expect(AppUserStage.screenIsEmpty)
        }
    }
}
