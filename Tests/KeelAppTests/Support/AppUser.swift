import AppKit
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
@testable import KeelApp

/// The person in front of the app. Opens the whole of Keel on the simulated market, uses its mouse, its keyboard and its
/// menu bar the way a person does, and tells what can be seen. Nothing appears on the screen of this Mac.
///
///     @Test("Keep Orders closes the question") func keepOrders() async throws {
///         try await AppUser.opensKeel { user in
///             try await user.chooses("Trade", "Cancel All Orders…")
///             try await user.click("Keep Orders")
///             #expect(await user.nowMisses("Keep Orders"))
///         }
///     }
///
/// **The mouse.** `click`, `doubleClick`, `rightClick`, `hover`, `drag`, `scroll`, or `holdMouse` and `letGo` one by one. They take
/// a `Spot`: a name (`"Keep Orders"`), `.named("Buy", in: PeekPanelView.self)`, `.kind(PriceChartView.self).part(0.9, 0.5)`
/// or `.at(320, 306)` in points from the top left of the window. Real events go through the window, so a disabled button, a
/// covered one and one that is replaced under the pointer do what they do in life. Before the button is released the app gets
/// its turn and a quote arrives (`marketMoves = false` stops the quotes).
///
/// **The keyboard.** `press(.return)`, `press("k", .command)`, `type("PLTR")`. Typing is one key after the other, to whatever has the
/// keyboard. With Command or Control the key goes to the views, then to the menu bar, then to whatever has the keyboard.
///
/// **Seeing.** `nowSees` and `nowMisses` wait until it is so or until nothing happens any more; `sees` tells how it is at this moment.
/// `frame(of:)`, `text(of:)`, `keyboardOwner`, `selectedRows`, `draft`. `print(user.describesWindow())` lists all there is.
///
/// **Time** stands still (`clock`) except where the user does or waits for something; `waits(.seconds(3))` lets it pass.
///
/// **Tomorrow.** Two users with the same `folder` are one person who quits Keel and opens it again: the second one finds the
/// windows where they were. Whoever makes the folder deletes it.
///
/// One user works at a time in a test process; the others wait for their turn. So give a test with a user no time limit.
@MainActor
final class AppUser: ShortInReports {
    let store: KeelStore
    let controller: MainWindowController
    let menuController: MenuController
    let broker: SimulatedBroker
    let clock: TestClock
    /// The window the user looks at. `turns(to:)` changes it.
    private(set) var window: NSWindow

    /// Whether a quote arrives while a button or a key is held down, as in life.
    var marketMoves = true

    /// Presentation details captured when AppKit opens a native `NSMenu` via `popUp(positioning:at:in:)`.
    struct NativeMenuPresentation {
        let menu: NSMenu
        let positionedItem: NSMenuItem?
        weak var anchorView: NSView?
        /// Anchor point in the window's top-left coordinate system (matching `AppUser.frame(of:)`).
        let anchorPointInWindow: CGPoint
        var highlightedIndex: Int?
    }

    /// Captured presentation for the currently open native `NSMenu`, if any.
    var nativeMenuPresentation: NativeMenuPresentation?

    /// The menu of AppKit that is open (the choices of a pop-up button). Menus that Keel draws are ordinary things in the window.
    var nativeMenu: NSMenu? {
        get { nativeMenuPresentation?.menu }
        set {
            if let menu = newValue {
                recordNativeMenu(menu, positioned: menu.items.first(where: { $0.state == .on }), at: .zero, in: nil)
            } else {
                nativeMenuPresentation = nil
            }
        }
    }

    func recordNativeMenu(_ menu: NSMenu, positioned item: NSMenuItem?, at point: CGPoint, in view: NSView?) {
        let anchorInWindow: CGPoint
        if let view, let targetWindow = view.window {
            let winPt = view.convert(point, to: nil)
            anchorInWindow = CGPoint(x: winPt.x, y: targetWindow.frame.height - winPt.y)
        } else {
            anchorInWindow = CGPoint(x: point.x, y: window.frame.height - point.y)
        }
        let selectable = menu.items.enumerated().compactMap { idx, entry in
            (!entry.isSeparatorItem && entry.isEnabled && entry.action != nil) ? idx : nil
        }
        let initial: Int?
        if let item, let idx = menu.items.firstIndex(where: { $0 === item }), selectable.contains(idx) {
            initial = idx
        } else {
            initial = selectable.first
        }
        nativeMenuPresentation = NativeMenuPresentation(
            menu: menu,
            positionedItem: item,
            anchorView: view,
            anchorPointInWindow: anchorInWindow,
            highlightedIndex: initial
        )
    }

    /// Where the pointer is, in the coordinates of AppKit.
    private(set) var pointer: CGPoint = .zero

    private let folder: URL
    private let isFolderShared: Bool
    private var observer: UUID?
    private var shownVersion: UInt64 = 0
    private var refreshCount = 0
    private var isPointerInWindow = false
    private var areasUnderPointer: [(area: NSTrackingArea, view: NSView)] = []
    private var held: HeldButton?
    private var eventNumber = 0

    private struct HeldButton {
        let delivery: EventDelivery
        let isRight: Bool
        let clicks: Int
        let modifiers: NSEvent.ModifierFlags
    }

    // MARK: - Opening and closing

    /// Opens Keel, lets the user do `work`, and closes it again, also after an error.
    static func opensKeel(
        width: CGFloat = 1440,
        height: CGFloat = 900,
        settings: KeelSettings? = nil,
        mac: SlowMac? = nil,
        folder: URL? = nil,
        secrets: (any SecretStore)? = nil,
        held: [String: Decimal] = [:],
        longExpiry: LongExpiry? = nil,
        gateway: SimulatedBroker.GatewayMishap? = nil,
        run: GatewayRun? = nil,
        likeGateway: Bool = false,
        login: [AccountNumber] = [],
        log: LogWriter? = nil,
        _ work: @MainActor (AppUser) async throws -> Void
    ) async throws {
        await AppUserTurn.take()
        defer { AppUserTurn.give() }
        try await worksInKeel(
            width: width, height: height, settings: settings, mac: mac, folder: folder, secrets: secrets, held: held,
            longExpiry: longExpiry, gateway: gateway, run: run, likeGateway: likeGateway, login: login, log: log, work
        )
    }

    private static func worksInKeel(
        width: CGFloat,
        height: CGFloat,
        settings: KeelSettings?,
        mac: SlowMac?,
        folder: URL?,
        secrets: (any SecretStore)?,
        held: [String: Decimal],
        longExpiry: LongExpiry?,
        gateway: SimulatedBroker.GatewayMishap?,
        run: GatewayRun?,
        likeGateway: Bool,
        login: [AccountNumber],
        log: LogWriter?,
        _ work: @MainActor (AppUser) async throws -> Void
    ) async throws {
        let user = try await AppUser(
            size: CGSize(width: width, height: height), settings: settings, mac: mac, folder: folder, secrets: secrets, held: held,
            longExpiry: longExpiry, gateway: gateway, run: run, likeGateway: likeGateway, log: log
        )
        do {
            if !login.isEmpty {
                await user.store.gatewaySignsIn(to: login)
                user.store.dismissConnectionBanner()
                await user.settle()
            }
            try await work(user)
        } catch {
            await user.leaves()
            throw error
        }
        await user.leaves()
    }

    private init(
        size: CGSize, settings: KeelSettings?, mac: SlowMac?, folder shared: URL?, secrets: (any SecretStore)?,
        held: [String: Decimal], longExpiry: LongExpiry?, gateway: SimulatedBroker.GatewayMishap?, run: GatewayRun?, likeGateway: Bool,
        log: LogWriter?
    ) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        AppUserStage.prepared
        AppUserStage.clipboard.clearContents()

        isFolderShared = shared != nil
        let isSecondStart = shared.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("config/layout.json").path) } ?? false

        clock = TestClock()
        broker = SimulatedBroker(clock: clock, heldQuantities: held, longExpiry: longExpiry, log: log?.log ?? .silent)
        let silent = SystemEffects.silent()
        (store, folder) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            rootDirectory: shared,
            logWriter: log,
            initialSettings: settings,
            // Secrets of a test come with the PIN they hold.
            initialPIN: secrets == nil ? "123456" : nil,
            effects: SystemEffects(
                sound: mac ?? silent.sound,
                notifier: mac ?? silent.notifier,
                pasteboard: StageClipboard(),
                secretStore: secrets ?? silent.secretStore,
                biometricAuth: silent.biometricAuth
            ),
            refreshInterval: .milliseconds(200),
            gatewayRun: run ?? (likeGateway ? .likeGateway : GatewayRun()),
            isLikeGateway: likeGateway
        )
        if let gateway {
            // As the app starts: the window first, the connection afterwards.
            await broker.meetConnections(with: gateway)
            await store.open()
        } else {
            try await store.start()
        }
        menuController = MenuController(store: store)
        controller = MainWindowController(store: store, createLiveWindow: true)
        controller.menuBar = { [menuController] in menuController.mainMenu }
        window = try #require(controller.window)
        // The same on every Mac, whatever its owner has chosen in System Settings.
        store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)

        if log != nil { KeelPressLog.shared.follow(store) }
        AppUserStage.user = self
        AppUserStage.putOnStage(window)
        if isSecondStart {
            controller.placeMainWindow()
        } else {
            window.setFrame(CGRect(origin: CGPoint(x: 40, y: 40), size: size), display: false)
        }
        shownVersion = store.stateVersion
        observer = store.addObserver { [weak self] in
            guard let self else { return }
            self.shownVersion = self.store.stateVersion
            self.refreshCount += 1
        }
        if gateway != nil { Task { [store] in await store.connect() } }
        await settle()
    }

    private func leaves() async {
        if held != nil { await letGo() }
        KeelPressLog.shared.log = .silent
        if let observer { store.removeObserver(observer) }
        areasUnderPointer = []
        nativeMenu = nil
        await controller.shutdown()
        await store.shutdown()
        AppUserStage.takeOffStage(window)
        if let main = controller.window, main !== window { AppUserStage.takeOffStage(main) }
        controller.window?.contentView = nil
        AppUserStage.user = nil
        if !isFolderShared { try? FileManager.default.removeItem(at: folder) }
    }

    /// Goes on in another window of the app, for example a chart in a window of its own.
    func turns(to other: NSWindow) async {
        AppUserStage.putOnStage(other)
        areasUnderPointer = []
        isPointerInWindow = false
        window = other
        controller.auxiliaryWindows?.becameKey(other)
        await settle()
    }

    /// Settings (`"settings"`), Keyboard Shortcuts (`"settings.shortcuts"`) or About (`"settings.about"`), as soon as it is open.
    func opensWindow(_ id: String) async -> NSWindow? {
        _ = await waits { self.store.auxiliaryWindow(id) != nil }
        return store.auxiliaryWindow(id) == nil ? nil : controller.auxiliaryWindows?.windows[id]
    }

    // MARK: - The turn of the app

    /// Waits until the app has answered: its tasks have run, its views have been laid out, and nothing changes any more.
    func settle() async {
        var quiet = 0
        // The clock goes on only when the app has worked off what came before. The simulated market moves with the clock: on a
        // busy Mac the next quotes would otherwise arrive faster than the last ones are read, and the app would never rest.
        var unchanged = 0
        var answering = 0
        for _ in 0..<600 {
            let before = (store.stateVersion, refreshCount)
            if shownVersion != store.stateVersion, unchanged >= 2 { clock.advance(by: store.refreshInterval) }
            await pass(pause: .microseconds(300))
            unchanged = before.0 == store.stateVersion ? unchanged + 1 : 0
            // A key or a command of the menu bar may still wait for the disk or the broker: on a busy Mac longer than three passes.
            if store.keyAnswers.isAnswering, answering < 200 {
                answering += 1
                quiet = 0
                continue
            }
            quiet = before == (store.stateVersion, refreshCount) && shownVersion == store.stateVersion ? quiet + 1 : 0
            if quiet == 3 { return }
        }
        Issue.record("The app does not come to rest: something changes its store again and again.")
    }

    /// Lets time pass, with everything that happens in it.
    func waits(_ duration: Duration) async {
        var left = duration
        while left > .zero {
            let step = min(left, .milliseconds(250))
            clock.advance(by: step)
            left -= step
            await settle()
        }
    }

    /// The market moves one step: new quotes arrive and are shown.
    func marketMovesOnce() async {
        await broker.stepTick()
        await settle()
    }

    /// One pass of the run loop, the tasks that wait, the broker, and the layout that a refresh of the screen would do.
    private func pass(pause: Duration) async {
        await withCheckedContinuation { continuation in
            EventDelivery.onRunLoop { continuation.resume() }
        }
        await store.flushBrokerEvents(cycles: 3)
        _ = await broker.connectionState()
        try? await Task.sleep(for: pause)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Asks again and again until the answer is yes. First the app has many turns, in which four seconds pass on its clock and a
    /// fraction of one in life. What is still missing then waits for the disk or for a free processor, which a busy Mac may
    /// give late: from there on the clock of the app goes as fast as the one on the wall, for twenty seconds at most.
    func waits(until isSo: () -> Bool) async -> Bool {
        if isSo() { return true }
        await settle()
        for _ in 0..<40 {
            if isSo() { return true }
            clock.advance(by: .milliseconds(100))
            await pass(pause: .milliseconds(4))
        }
        await settle()
        let begin = ContinuousClock.now
        var last = begin
        while !isSo() {
            let now = ContinuousClock.now
            guard now - begin < .seconds(20) else { return false }
            clock.advance(by: now - last)
            last = now
            await pass(pause: .milliseconds(20))
        }
        return true
    }

    private func appsTurn() async {
        await settle()
        if marketMoves { await marketMovesOnce() }
        pointerRests()
    }

    // MARK: - Seeing

    var sight: WindowSight { WindowSight(window: window) }

    /// Whether it is in the window at this moment and nothing lies over it.
    func sees(_ spot: Spot) -> Bool {
        openThing(spot) != nil
    }

    /// Whether it is there, or comes when the app has had its turn.
    func nowSees(_ spot: Spot) async -> Bool {
        await waits { self.sees(spot) }
    }

    /// Whether it is gone, or goes when the app has had its turn.
    func nowMisses(_ spot: Spot) async -> Bool {
        await waits { !self.sees(spot) }
    }

    private func openThing(_ spot: Spot) -> SeenThing? {
        let sight = sight
        let found = sight.find(spot)
        guard found.count >= spot.number else { return nil }
        let thing = found[spot.number - 1]
        return sight.isCovered(thing.view, at: sight.point(of: spot, in: thing)) ? nil : thing
    }

    /// The thing itself, as soon as it can be seen.
    func finds(_ spot: Spot) async throws -> SeenThing {
        if await nowSees(spot), let thing = openThing(spot) { return thing }
        let covered = sight.find(spot)
        throw AppUserCannot.see(spot.description, covered.isEmpty ? "it is not in the window" : "something lies over it: \(covered[0])")
    }

    /// Where it is, in points from the top left of the window.
    func frame(of spot: Spot) async throws -> CGRect { try await finds(spot).frame }

    /// What stands in it: the text of a field, the value of a control.
    func text(of spot: Spot) async throws -> String {
        let thing = try await finds(spot)
        if let field = thing.view as? NSTextField { return field.currentEditor()?.string ?? field.stringValue }
        return thing.value.isEmpty ? thing.name : thing.value
    }

    /// Who has the keyboard: `user.keyboardOwner.isIn(OrderFormView.self)`, `.isEditingText`, `.text`, `.name`.
    var keyboardOwner: KeyboardOwner {
        guard let responder = window.firstResponder else { return KeyboardOwner(responder: window, isEditingText: false) }
        guard let editor = responder as? NSTextView else { return KeyboardOwner(responder: responder, isEditingText: false) }
        let field = editor.isFieldEditor ? editor.delegate as? NSResponder : nil
        return KeyboardOwner(responder: field ?? editor, isEditingText: editor.isEditable)
    }

    /// The selected rows of the first table that can be seen, or of the first table inside a view of `kind`; 0 is the top row.
    func selectedRows(in kind: NSView.Type? = nil) -> [Int] {
        let container = kind.flatMap { sight.views(of: $0).first }
        let table = sight.views(of: NSTableView.self, in: container).first as? NSTableView
        return table.map { Array($0.selectedRowIndexes) } ?? []
    }

    /// The order in the order window.
    var draft: OrderDraft? { store.activeOrderDraft }

    /// Everything in the window, one thing a line, for the author of a test.
    func describesWindow(_ part: String = "") -> String {
        sight.things().map(\.description).filter { part.isEmpty || $0.contains(part) }.joined(separator: "\n")
    }

    /// A picture of the window in a file, for the author of a test.
    func takesPicture(to file: URL) throws {
        let view = try #require(window.contentView)
        // `cacheDisplay` cannot draw `NSGlassEffectView`, and on macOS 27 any visible glass view in the window leaves
        // non-layer-backed views transparent. Switch glass bodies and lenses to their plain ground for the capture only.
        var saved: [(NSView, KeelTheme)] = []
        @MainActor func switchGlassToPlain(_ node: NSView) {
            if let body = node as? KeelGlassBody {
                saved.append((body, body.theme))
                var plain = body.theme
                plain.reduceTransparency = true
                body.theme = plain
            } else if let lens = node as? KeelGlassLens {
                saved.append((lens, lens.theme))
                var plain = lens.theme
                plain.reduceTransparency = true
                lens.theme = plain
            }
            for child in node.subviews { switchGlassToPlain(child) }
        }
        switchGlassToPlain(view)
        defer {
            for (node, theme) in saved {
                if let body = node as? KeelGlassBody { body.theme = theme }
                else if let lens = node as? KeelGlassLens { lens.theme = theme }
            }
        }
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        try picture.representation(using: .png, properties: [:])?.write(to: file)
    }

    // MARK: - The mouse

    func click(_ spot: Spot, _ modifiers: NSEvent.ModifierFlags = []) async throws {
        try await holdMouse(on: spot, modifiers)
        await appsTurn()
        await letGo()
    }

    /// `between` happens after the first click, `whileDown` before the button of the second one goes up again.
    func doubleClick(
        _ spot: Spot, between: (@MainActor () async throws -> Void)? = nil, whileDown: (@MainActor () async throws -> Void)? = nil
    ) async throws {
        try await click(spot)
        try await between?()
        await holdMouse(at: pointer, clicks: 2)
        await appsTurn()
        try await whileDown?()
        await letGo()
    }

    func rightClick(_ spot: Spot) async throws {
        let point = try await point(of: spot)
        await movePointer(to: point)
        await holdMouse(at: point, isRight: true)
        await appsTurn()
        await letGo()
    }

    /// Presses the button of the mouse and keeps it down.
    func holdMouse(on spot: Spot, _ modifiers: NSEvent.ModifierFlags = []) async throws {
        let point = try await point(of: spot)
        await movePointer(to: point)
        await holdMouse(at: point, modifiers)
    }

    /// The left button as the hardware would know it: made events do not press the real one.
    private static var hasButtonDown = false {
        didSet { KeelPointer.isButtonDown = { hasButtonDown } }
    }

    /// The finger goes up while Keel stands still: the button is up, but the event of it has not come yet. `letGo` brings it.
    func liftsFingerUnseen() { Self.hasButtonDown = false }

    /// The same, and then a second press before Keel moves again: the button is down, and the release of the first press waits in the queue.
    func queuesRelease() { NSApp.postEvent(mouseEvent(.leftMouseUp, at: pointer, clicks: 1), atStart: false) }

    /// Takes the waiting release out of the queue again.
    func dropsQueuedRelease() {
        while NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .eventTracking, dequeue: true) != nil {}
    }

    /// Releases the button of the mouse where the pointer is.
    func letGo() async {
        guard let button = held else {
            Issue.record("No button of the mouse is down.")
            return
        }
        held = nil
        if !button.isRight { Self.hasButtonDown = false }
        let event = mouseEvent(button.isRight ? .rightMouseUp : .leftMouseUp, at: pointer, clicks: button.clicks, button.modifiers)
        if button.delivery.hasReturned {
            await EventDelivery().deliver(event, to: window)
        } else {
            // AppKit follows the mouse in a loop of its own and takes the event out of the queue itself.
            NSApp.postEvent(event, atStart: false)
            for turn in 0..<2000 where !button.delivery.hasReturned {
                if turn % 500 == 499 { NSApp.postEvent(event, atStart: false) }
                try? await Task.sleep(for: .milliseconds(1))
            }
            if !button.delivery.hasReturned { Issue.record("A control still follows the mouse although the button is released.") }
        }
        await settle()
        pointerRests()
        await settle()
    }

    /// Moves the pointer there and leaves it.
    func hover(over spot: Spot) async throws {
        let point = try await point(of: spot)
        await movePointer(to: point)
        await settle()
        pointerRests()
        await settle()
    }

    /// Takes hold of something and moves it, step by step.
    func drag(_ spot: Spot, to target: Spot, steps: Int = 8) async throws {
        let end = try await point(of: target)
        try await holdMouse(on: spot)
        await appsTurn()
        await dragPointer(to: end, steps: steps)
        await letGo()
    }

    func drag(_ spot: Spot, by offset: CGVector, steps: Int = 8) async throws {
        try await holdMouse(on: spot)
        await appsTurn()
        await dragPointer(to: CGPoint(x: pointer.x + offset.dx, y: pointer.y - offset.dy), steps: steps)
        await letGo()
    }

    /// Moves the pointer while the button is down (after `holdMouse`), by points to the right and down.
    func dragPointer(by offset: CGVector, steps: Int = 8) async {
        await dragPointer(to: CGPoint(x: pointer.x + offset.dx, y: pointer.y - offset.dy), steps: steps)
    }

    /// Turns the wheel, or moves two fingers, over something. Positive numbers go right and down in the content.
    func scroll(over spot: Spot, right: CGFloat = 0, down: CGFloat = 0) async throws {
        let point = try await point(of: spot)
        await movePointer(to: point)
        guard let wheel = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(-down), wheel2: Int32(-right), wheel3: 0
        ) else { throw AppUserCannot.make("an event of the wheel") }
        // A made event takes over what is held on the real keyboard: a Shift there would make the step ten times as long.
        wheel.flags = []
        let onScreen = window.convertPoint(toScreen: point)
        wheel.location = CGPoint(x: onScreen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - onScreen.y)
        // An event of the wheel names its window in these two fields; AppKit has no other way to make one.
        for field in [CGEventField.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent] {
            wheel.setIntegerValueField(field, value: Int64(window.windowNumber))
        }
        guard let event = NSEvent(cgEvent: wheel) else { throw AppUserCannot.make("an event of the wheel") }
        await EventDelivery().deliver(event, to: window)
        await settle()
    }

    private func dragPointer(to end: CGPoint, steps: Int) async {
        let start = pointer
        for step in 1...max(1, steps) {
            let share = CGFloat(step) / CGFloat(max(1, steps))
            pointer = CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share)
            let event = mouseEvent(held?.isRight == true ? .rightMouseDragged : .leftMouseDragged, at: pointer, clicks: 1)
            if held?.delivery.hasReturned == false {
                NSApp.postEvent(event, atStart: false)
            } else {
                await EventDelivery().deliver(event, to: window)
            }
            await settle()
        }
    }

    private func holdMouse(at point: CGPoint, isRight: Bool = false, clicks: Int = 1, _ modifiers: NSEvent.ModifierFlags = []) async {
        let delivery = EventDelivery()
        held = HeldButton(delivery: delivery, isRight: isRight, clicks: clicks, modifiers: modifiers)
        if !isRight { Self.hasButtonDown = true }
        let event = mouseEvent(isRight ? .rightMouseDown : .leftMouseDown, at: point, clicks: clicks, modifiers)
        // A hand is never quite still: the last small movement comes right before the press, and the app has no turn in between.
        await delivery.deliver(event, to: window) { self.tellTrackingAreas(hasMoved: true) }
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 0, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        eventNumber += 1
        let isDown = [.leftMouseDown, .leftMouseDragged, .rightMouseDown, .rightMouseDragged].contains(type)
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: clicks, pressure: isDown ? 1 : 0
        ) else { fatalError("AppKit makes no mouse event of type \(type.rawValue)") }
        return event
    }

    private func point(of spot: Spot) async throws -> CGPoint {
        if case .point(let point) = spot.way { return CGPoint(x: point.x, y: window.frame.height - point.y) }
        let point = sight.point(of: spot, in: try await finds(spot))
        return CGPoint(x: point.x, y: window.frame.height - point.y)
    }

    // MARK: The pointer

    var pointerOnScreen: CGPoint { window.convertPoint(toScreen: pointer) }

    private func movePointer(to point: CGPoint) async {
        pointer = point
        isPointerInWindow = true
        tellTrackingAreas(hasMoved: true)
        await settle()
    }

    /// The pointer lies still, but the views under it may be new ones.
    private func pointerRests() {
        if isPointerInWindow { tellTrackingAreas(hasMoved: false) }
    }

    /// What AppKit does for a window on the screen: tells the owners of the tracking areas that the pointer came, went or moved.
    private func tellTrackingAreas(hasMoved: Bool) {
        guard let root = window.contentView else { return }
        var under: [(area: NSTrackingArea, view: NSView)] = []
        func search(_ view: NSView) {
            guard !view.isHidden else { return }
            if view.bounds.contains(view.convert(pointer, from: nil)) { view.updateTrackingAreas() }
            let place = view.convert(pointer, from: nil)
            for area in view.trackingAreas where area.owner != nil {
                let visible = view.visibleRect.intersection(view.bounds)
                let rect = area.options.contains(.inVisibleRect) ? visible : area.rect.intersection(visible)
                if view.isMousePoint(place, in: rect) { under.append((area, view)) }
            }
            view.subviews.forEach(search)
        }
        search(root)

        let before = areasUnderPointer
        areasUnderPointer = under
        for old in before where !under.contains(where: { $0.area === old.area }) && old.view.window === window {
            // An area that was made anew for the same view is no farewell: the pointer has not left the view.
            if !hasMoved, under.contains(where: { $0.view === old.view }) { continue }
            guard old.area.options.contains(.mouseEnteredAndExited) else { continue }
            (old.area.owner as? NSResponder)?.mouseExited(with: enterOrExit(.mouseExited))
        }
        for new in under {
            let isNew = !before.contains { $0.area === new.area || (!hasMoved && $0.view === new.view) }
            if isNew, new.area.options.contains(.mouseEnteredAndExited) {
                (new.area.owner as? NSResponder)?.mouseEntered(with: enterOrExit(.mouseEntered))
            }
            if hasMoved, new.area.options.contains(.mouseMoved) {
                (new.area.owner as? NSResponder)?.mouseMoved(with: mouseEvent(.mouseMoved, at: pointer))
            }
        }
    }

    private func enterOrExit(_ type: NSEvent.EventType) -> NSEvent {
        eventNumber += 1
        guard let event = NSEvent.enterExitEvent(
            with: type, location: pointer, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, trackingNumber: 0, userData: nil
        ) else { fatalError("AppKit makes no event for the pointer") }
        return event
    }

    // MARK: - The keyboard

    /// Presses one key and releases it.
    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags = []) async {
        await strike(key, modifiers)
        if marketMoves { await marketMovesOnce() }
    }

    /// Leaves the finger on a key: macOS sends it again and again, marked as a repetition.
    func holds(_ key: Key, repetitions: Int = 6) async {
        for _ in 0..<repetitions {
            await EventDelivery().deliver(keyEvent(.keyDown, key, key.ownModifiers, isRepetition: true), to: window)
            await settle()
        }
    }

    /// Presses keys faster than the app can answer them: it has no turn in between.
    func pressQuickly(_ keys: [(Key, NSEvent.ModifierFlags)]) async {
        let downs = keys.map { keyEvent(.keyDown, $0.0, $0.1.union($0.0.ownModifiers)) }
        await withCheckedContinuation { continuation in
            EventDelivery.onRunLoop { [window, menuController] in
                for down in downs {
                    let isCommand = !down.modifierFlags.isDisjoint(with: [.command, .control])
                    let isTaken = isCommand
                        && (window.performKeyEquivalent(with: down) || menuController.mainMenu.performKeyEquivalent(with: down))
                    if !isTaken { window.sendEvent(down) }
                }
                continuation.resume()
            }
        }
        await settle()
    }

    /// Types a text, key by key. A quote arrives after the first letter and after the last one.
    /// The keys carry the times at which a person strikes them, however long the app takes for each: a busy computer types no slower.
    func type(_ text: String) async {
        let begin = ProcessInfo.processInfo.systemUptime
        for (index, character) in text.enumerated() {
            await strike(Key(character), at: begin + Double(index) * 0.1)
            if marketMoves, index == 0 || index == text.count - 1 { await marketMovesOnce() }
        }
    }

    private func strike(_ key: Key, _ modifiers: NSEvent.ModifierFlags = [], at time: TimeInterval? = nil) async {
        // While macOS tracks a native NSMenu, the system menu owns keyboard events until Escape or Return closes it.
        if var presentation = nativeMenuPresentation {
            let selectable = presentation.menu.items.enumerated().compactMap { idx, entry in
                (!entry.isSeparatorItem && entry.isEnabled && entry.action != nil) ? idx : nil
            }
            switch key.code {
            case Key.escape.code:
                nativeMenuPresentation = nil
            case Key.down.code:
                if !selectable.isEmpty {
                    let pos = presentation.highlightedIndex.flatMap { selectable.firstIndex(of: $0) } ?? -1
                    presentation.highlightedIndex = selectable[(pos + 1) % selectable.count]
                    nativeMenuPresentation = presentation
                }
            case Key.up.code:
                if !selectable.isEmpty {
                    let pos = presentation.highlightedIndex.flatMap { selectable.firstIndex(of: $0) } ?? 0
                    presentation.highlightedIndex = selectable[(pos - 1 + selectable.count) % selectable.count]
                    nativeMenuPresentation = presentation
                }
            case Key.return.code, Key.space.code:
                let menu = presentation.menu
                let chosen = presentation.highlightedIndex
                nativeMenuPresentation = nil
                if let chosen, menu.items.indices.contains(chosen) {
                    menu.performActionForItem(at: chosen)
                }
            default:
                break
            }
            await settle()
            return
        }
        let flags = modifiers.union(key.ownModifiers)
        let isCommand = !flags.isDisjoint(with: [.command, .control])
        let down = keyEvent(.keyDown, key, flags, at: time)
        await withCheckedContinuation { continuation in
            EventDelivery.onRunLoop { [window, menuController] in
                let isTaken = isCommand
                    && (window.performKeyEquivalent(with: down) || menuController.mainMenu.performKeyEquivalent(with: down))
                if isTaken {
                    continuation.resume()
                } else {
                    Task { @MainActor in
                        await EventDelivery().deliver(down, to: window)
                        continuation.resume()
                    }
                }
            }
        }
        await settle()
        await EventDelivery().deliver(keyEvent(.keyUp, key, flags), to: window)
        await settle()
    }

    private func keyEvent(
        _ type: NSEvent.EventType, _ key: Key, _ flags: NSEvent.ModifierFlags, isRepetition: Bool = false, at time: TimeInterval? = nil
    ) -> NSEvent {
        let isShifted = flags.contains(.shift)
        let characters = key.characters(isShifted: isShifted)
        guard let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: time ?? ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isRepetition, keyCode: key.code
        ) else { fatalError("AppKit makes no event for this key") }
        return event
    }

    // MARK: - Menus

    /// Chooses a command in the menu bar: `chooses("Trade", "Cancel All Orders…")`.
    func chooses(_ titles: String...) async throws {
        var menu = menuController.mainMenu
        var opened: [NSMenu] = []
        for (level, title) in titles.enumerated() {
            menu.update()
            guard let item = menu.items.first(where: { $0.title == title }) ?? menu.items.first(where: { $0.title.hasPrefix(title) }) else {
                throw AppUserCannot.choose(title, "the menu has: " + menu.items.map(\.title).joined(separator: ", "))
            }
            if level < titles.count - 1 {
                guard let submenu = item.submenu else { throw AppUserCannot.choose(title, "it opens no menu") }
                submenu.delegate?.menuWillOpen?(submenu)
                opened.append(submenu)
                menu = submenu
                await settle()
            } else {
                for menu in opened.reversed() { menu.delegate?.menuDidClose?(menu) }
                try perform(item, in: menu)
            }
        }
        await settle()
    }

    /// Chooses in the open menu of a pop-up button.
    func choosesInOpenMenu(_ title: String) async throws {
        guard await waits(until: { self.nativeMenu != nil }), let menu = nativeMenu else {
            throw AppUserCannot.choose(title, "no menu is open")
        }
        guard let item = menu.items.first(where: {
            $0.title == title || $0.title.split(separator: "\t", maxSplits: 1).first.map(String.init) == title
        }) else {
            throw AppUserCannot.choose(title, "the menu has: " + menu.items.map(\.title).joined(separator: ", "))
        }
        nativeMenu = nil
        try perform(item, in: menu)
        await settle()
    }

    private func perform(_ item: NSMenuItem, in menu: NSMenu) throws {
        guard item.isEnabled else { throw AppUserCannot.choose(item.title, "it is dimmed") }
        guard item.action != nil else { throw AppUserCannot.choose(item.title, "it does nothing") }
        menu.performActionForItem(at: menu.index(of: item))
    }
}

/// What the user could not do. Ends the test, and says why.
enum AppUserCannot: Error, CustomStringConvertible {
    case see(String, String)
    case choose(String, String)
    case make(String)

    var description: String {
        switch self {
        case .see(let what, let why): "The user cannot see \(what): \(why)."
        case .choose(let title, let why): "The user cannot choose \"\(title)\": \(why)."
        case .make(let what): "AppUser could not make \(what)."
        }
    }
}

/// A key of an American keyboard.
struct Key: ExpressibleByStringLiteral, CustomStringConvertible, ShortInReports {
    let code: UInt16
    private let plain: String
    private let shifted: String
    fileprivate let ownModifiers: NSEvent.ModifierFlags

    var description: String { plain.unicodeScalars.first.map { $0.isASCII && $0.value > 32 && $0.value < 127 } == true ? plain : "key \(code)" }

    private init(code: UInt16, _ characters: String, shifted: String? = nil, own: NSEvent.ModifierFlags = []) {
        self.code = code
        plain = characters
        self.shifted = shifted ?? characters
        ownModifiers = own
    }

    private init(code: UInt16, function: Int, own: NSEvent.ModifierFlags = .function) {
        self.init(code: code, UnicodeScalar(function).map(String.init) ?? "", own: own)
    }

    /// The key that writes this character, with Shift where it needs it.
    init(_ character: Character) {
        let rows: [(String, String)] = [
            ("asdfhgzxcv\u{a7}bqweryt123465=97-80]ou[ip", "ASDFHGZXCV\u{b1}BQWERYT!@#$^%+(&_*)}OU{IP"),
        ]
        let rest: [(Character, Character, UInt16)] = [
            ("l", "L", 37), ("j", "J", 38), ("'", "\"", 39), ("k", "K", 40), (";", ":", 41), ("\\", "|", 42), (",", "<", 43),
            ("/", "?", 44), ("n", "N", 45), ("m", "M", 46), (".", ">", 47), (" ", " ", 49), ("`", "~", 50),
        ]
        let first = zip(rows[0].0, rows[0].1).enumerated().map { ($0.element.0, $0.element.1, UInt16($0.offset)) }
        guard let key = (first + rest).first(where: { $0.0 == character || $0.1 == character }) else {
            fatalError("An American keyboard has no key for \(character)")
        }
        let needsShift = key.0 != character
        self.init(code: key.2, String(key.0), shifted: String(key.1), own: needsShift ? .shift : [])
    }

    init(stringLiteral text: String) {
        guard let character = text.first, text.count == 1 else { fatalError("One character is one key: \(text)") }
        self.init(character)
    }

    fileprivate func characters(isShifted: Bool) -> String { isShifted ? shifted : plain }

    static let `return` = Key(code: 36, "\r")
    static let enter = Key(code: 76, "\u{3}", own: .numericPad)
    static let escape = Key(code: 53, "\u{1b}")
    static let space = Key(code: 49, " ")
    static let tab = Key(code: 48, "\t", shifted: "\u{19}")
    static let delete = Key(code: 51, "\u{7f}")
    static let forwardDelete = Key(code: 117, function: NSDeleteFunctionKey)
    static let up = Key(code: 126, function: NSUpArrowFunctionKey, own: [.function, .numericPad])
    static let down = Key(code: 125, function: NSDownArrowFunctionKey, own: [.function, .numericPad])
    static let left = Key(code: 123, function: NSLeftArrowFunctionKey, own: [.function, .numericPad])
    static let right = Key(code: 124, function: NSRightArrowFunctionKey, own: [.function, .numericPad])
    static let home = Key(code: 115, function: NSHomeFunctionKey)
    static let end = Key(code: 119, function: NSEndFunctionKey)
    static let pageUp = Key(code: 116, function: NSPageUpFunctionKey)
    static let pageDown = Key(code: 121, function: NSPageDownFunctionKey)
}

/// What the app copies lands on the clipboard of the test process, where the text fields of AppKit copy to as well.
private struct StageClipboard: PasteboardOutput {
    func copyText(_ text: String) async {
        await MainActor.run {
            AppUserStage.clipboard.clearContents()
            AppUserStage.clipboard.setString(text, forType: .string)
        }
    }

    func readText() async -> String? {
        await MainActor.run { AppUserStage.clipboard.string(forType: .string) }
    }
}
