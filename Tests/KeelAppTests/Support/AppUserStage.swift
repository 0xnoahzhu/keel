import AppKit
import ObjectiveC
import Testing
@testable import KeelApp

/// What stands between the app and the Mac while an `AppUser` works with it: nothing is shown, nothing is heard, and the
/// clipboard and the pointer of the person at this Mac are left alone.
///
/// The stand-ins are put in once per test process. Each of them does less than the real thing (it shows nothing) or answers
/// for the windows of the present `AppUser` only, so tests that run at the same time notice nothing.
@MainActor
enum AppUserStage {
    /// The user in front of the app now. There is one at a time: see `AppUserTurn`.
    static weak var user: AppUser?

    /// How often AppKit wanted to begin a drag of selected text.
    static var refusedDrags = 0

    /// The clipboard of the test process.
    static let clipboard = NSPasteboard.withUniqueName()

    /// Puts the stand-ins in, once.
    static let prepared: Void = {
        // No window ever comes onto the screen, whoever asks.
        let order: @convention(block) (NSWindow, Int, Int) -> Void = { _, _, _ in }
        replace(NSWindow.self, #selector(NSWindow.order(_:relativeTo:)), with: order)

        let general: @convention(block) (AnyObject) -> NSPasteboard = { [clipboard] _ in clipboard }
        replace(object_getClass(NSPasteboard.self), #selector(getter: NSPasteboard.general), with: general)

        // Scrolling glides in step with the display, which stands still while the screen is asleep: here it is there at once.
        UserDefaults.standard.register(defaults: ["NSScrollAnimationEnabled": false])

        let silence: @convention(block) (NSSound) -> Bool = { _ in true }
        replace(NSSound.self, #selector(NSSound.play), with: silence)
        // The speaker of Keel's own sounds: no test makes one, and if one did, nothing would be heard (A63).
        let noSpeaker: @convention(block) (NSObject, NSString) -> OSStatus = { _, _ in noErr }
        replace(OutputUnitSpeaker.self, #selector(OutputUnitSpeaker.begin(_:)), with: noSpeaker)

        // Selected text that is dragged begins a drag of the system, which waits for the button of the real mouse and never ends here.
        let noDrag: @convention(block) @MainActor (NSTextView, NSEvent, NSSize, Bool) -> Bool = { _, _, _, _ in
            refusedDrags += 1
            return false
        }
        replace(NSTextView.self, #selector(NSTextView.dragSelection(with:offset:slideBack:)), with: noDrag)

        // A menu of AppKit would open on the screen and wait there. The user sees its items, anchor, and chooses one.
        let popUp: @convention(block) @MainActor (NSMenu, NSMenuItem?, NSPoint, NSView?) -> Bool = { menu, item, point, view in
            user?.recordNativeMenu(menu, positioned: item, at: point, in: view)
            return true
        }
        replace(NSMenu.self, #selector(NSMenu.popUp(positioning:at:in:)), with: popUp)
        let contextMenu: @convention(block) @MainActor (AnyObject, NSMenu, NSEvent, NSView) -> Void = { _, menu, event, view in
            let pt = view.convert(event.locationInWindow, from: nil)
            user?.recordNativeMenu(menu, positioned: nil, at: pt, in: view)
        }
        replace(object_getClass(NSMenu.self), #selector(NSMenu.popUpContextMenu(_:with:for:)), with: contextMenu)

        // The app never becomes active, so AppKit would take the first click for the window alone.
        let firstMouse = #selector(NSView.acceptsFirstMouse(for:))
        if let original = implementation(NSView.self, firstMouse, as: (@convention(c) (NSView, Selector, NSEvent?) -> Bool).self) {
            let accepts: @convention(block) @MainActor (NSView, NSEvent?) -> Bool = { view, event in
                isOfUser(view.window) || original(view, firstMouse, event)
            }
            replace(NSView.self, firstMouse, with: accepts)
        }

        // The user's window is the one in front.
        for selector in [#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.isMainWindow)] {
            guard let original = implementation(NSWindow.self, selector, as: (@convention(c) (NSWindow, Selector) -> Bool).self) else { continue }
            let isInFront: @convention(block) @MainActor (NSWindow) -> Bool = { window in
                isOfUser(window) || original(window, selector)
            }
            replace(NSWindow.self, selector, with: isInFront)
        }
        // Commands without a target (Copy, Close Window, Minimize) start at what has the keyboard in the key window.
        for selector in [#selector(getter: NSApplication.keyWindow), #selector(getter: NSApplication.mainWindow)] {
            guard let original = implementation(NSApplication.self, selector, as: (@convention(c) (NSApplication, Selector) -> NSWindow?).self) else { continue }
            let inFront: @convention(block) @MainActor (NSApplication) -> NSWindow? = { app in user?.window ?? original(app, selector) }
            replace(NSApplication.self, selector, with: inFront)
        }
        let makeKey = #selector(NSWindow.makeKey)
        if let original = implementation(NSWindow.self, makeKey, as: (@convention(c) (NSWindow, Selector) -> Void).self) {
            let becomesKey: @convention(block) @MainActor (NSWindow) -> Void = { window in
                if !isOfUser(window) { original(window, makeKey) }
            }
            replace(NSWindow.self, makeKey, with: becomesKey)
        }

        // Where the pointer is: the user's, not that of the person at this Mac.
        let inWindow = #selector(getter: NSWindow.mouseLocationOutsideOfEventStream)
        if let original = implementation(NSWindow.self, inWindow, as: (@convention(c) (NSWindow, Selector) -> NSPoint).self) {
            let location: @convention(block) @MainActor (NSWindow) -> NSPoint = { window in
                if let user, user.window === window { user.pointer } else { original(window, inWindow) }
            }
            replace(NSWindow.self, inWindow, with: location)
        }
        let onScreen = #selector(getter: NSEvent.mouseLocation)
        let eventType: AnyClass? = object_getClass(NSEvent.self)
        if let original = implementation(eventType, onScreen, as: (@convention(c) (AnyObject, Selector) -> NSPoint).self) {
            let location: @convention(block) (AnyObject) -> NSPoint = { type in
                guard Thread.isMainThread else { return original(type, onScreen) }
                return MainActor.assumeIsolated { user?.pointerOnScreen } ?? original(type, onScreen)
            }
            replace(eventType, onScreen, with: location)
        }
        runEventLoop()
    }()

    /// From here on the main thread runs inside a loop of ours, as an app runs inside `NSApplication.run()`. The queue of events
    /// stops the innermost run loop whenever an event is posted; the outermost one belongs to the Swift runtime, which takes
    /// the stop for the end of the program and leaves with exit code 0 in the middle of the tests.
    private static func runEventLoop() {
        EventDelivery.startEventLoop()
    }

    private static func replace(_ type: AnyClass?, _ selector: Selector, with block: Any) {
        guard let type, let method = class_getInstanceMethod(type, selector) else {
            Issue.record("AppUser: \(selector) is gone from AppKit; its stand-in has to be written again")
            return
        }
        let implementation = imp_implementationWithBlock(block)
        if !class_addMethod(type, selector, implementation, method_getTypeEncoding(method)) {
            method_setImplementation(method, implementation)
        }
    }

    private static func isOfUser(_ window: NSWindow?) -> Bool {
        window != nil && user?.window === window
    }

    private static func implementation<Function>(_ type: AnyClass?, _ selector: Selector, as function: Function.Type) -> Function? {
        class_getInstanceMethod(type, selector).map { unsafeBitCast(method_getImplementation($0), to: function) }
    }

    /// The windows of users. AppKit takes them for visible; the window server does not know them.
    private static let onStage = NSHashTable<NSWindow>.weakObjects()

    /// Whether this process shows no window on the screen. The windows of a user do not count: nobody sees them.
    static var screenIsEmpty: Bool {
        NSApplication.shared.windows.allSatisfy { !$0.isVisible || onStage.contains($0) }
    }

    /// AppKit hands no mouse events to a window that it takes for hidden. This makes it believe that the window is there; the
    /// window server is not told, and shows nothing.
    static func putOnStage(_ window: NSWindow) {
        onStage.add(window)
        setVisibleFlag(of: window, to: true)
    }

    static func takeOffStage(_ window: NSWindow) {
        setVisibleFlag(of: window, to: false)
        onStage.remove(window)
    }

    private static func setVisibleFlag(of window: NSWindow, to isVisible: Bool) {
        let selector = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(type(of: window), selector) else {
            Issue.record("AppUser: \(selector) is gone from AppKit; the hidden window gets no mouse events")
            return
        }
        typealias SetVisible = @convention(c) (NSWindow, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: SetVisible.self)(window, selector, isVisible)
    }
}

/// One user at a time: the pointer, the event being handled and the clipboard belong to the whole process.
@MainActor
enum AppUserTurn {
    private static var isTaken = false
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    static func take() async {
        guard isTaken else {
            isTaken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    static func give() {
        if waiting.isEmpty {
            isTaken = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// Hands one event to a window from the run loop of the main thread, as macOS does. Not from a task: a control that follows
/// the mouse in a loop of its own (a table, a text field, a slider) would keep the main actor for itself until the button is
/// released, and the app could never have its turn in between.
@MainActor
final class EventDelivery {
    private static var isEventLoopRequested = false
    private static var isEventLoopRunning = false
    private static var pendingBeforeEventLoop: [(modes: [RunLoop.Mode], work: @MainActor () -> Void)] = []

    private(set) var hasReturned = false
    /// AppKit follows the mouse in a loop of its own and fetches the next events itself.
    private(set) var isFollowingMouse = false
    private var answer: CheckedContinuation<Void, Never>?

    /// Starts the nested main run loop once. Any `onRunLoop` work queued before that loop actually begins is held until
    /// right before `CFRunLoopRunInMode`, so `__CFRunLoopDoBlocks` of the outer loop can never trap it behind the infinite loop.
    static func startEventLoop() {
        guard !isEventLoopRequested else { return }
        isEventLoopRequested = true
        beginEventLoop()
    }

    /// Inside the short run loop of another test the endless one would never let that test go on, and the whole process would stand still:
    /// it waits for its next turn then.
    private static func beginEventLoop() {
        enqueueOnRunLoop([.default]) {
            guard !GlassStage.isPumping else { return beginEventLoop() }
            eventLoopDidStart()
            RunLoop.main.add(NSMachPort(), forMode: .default)
            while true { CFRunLoopRunInMode(.defaultMode, 60, false) }
        }
    }

    private static func eventLoopDidStart() {
        isEventLoopRunning = true
        let queued = pendingBeforeEventLoop
        pendingBeforeEventLoop.removeAll()
        for item in queued {
            enqueueOnRunLoop(item.modes, item.work)
        }
    }

    func deliver(_ event: NSEvent, to window: NSWindow, rightAfter before: @escaping @MainActor () -> Void = {}) async {
        await withCheckedContinuation { continuation in
            answer = continuation
            Self.onRunLoop([.default, .eventTracking, .modalPanel]) {
                // The event is fetched first: AppKit may lay out the window while it is asked for one.
                let current = Self.throughQueue(event)
                before()
                Self.onRunLoop([.eventTracking, .modalPanel]) {
                    self.isFollowingMouse = !self.hasReturned
                    self.resume()
                }
                window.sendEvent(current)
                self.hasReturned = true
                self.isFollowingMouse = false
                self.resume()
            }
        }
    }

    /// The app asks `NSApp.currentEvent` for the modifier keys. AppKit sets it when an event leaves the queue.
    private static func throughQueue(_ event: NSEvent) -> NSEvent {
        guard event.cgEvent == nil || event.type != .scrollWheel else { return event }
        NSApp.postEvent(event, atStart: true)
        let mask = NSEvent.EventTypeMask(rawValue: 1 << UInt64(event.type.rawValue))
        return NSApp.nextEvent(matching: mask, until: .distantPast, inMode: .default, dequeue: true) ?? event
    }

    private func resume() {
        answer?.resume()
        answer = nil
    }

    /// Runs `work` in the next pass of the run loop, outside every task.
    static func onRunLoop(_ modes: [RunLoop.Mode] = [.default, .eventTracking, .modalPanel], _ work: @escaping @MainActor () -> Void) {
        if isEventLoopRequested && !isEventLoopRunning {
            pendingBeforeEventLoop.append((modes, work))
            return
        }
        enqueueOnRunLoop(modes, work)
    }

    private static func enqueueOnRunLoop(_ modes: [RunLoop.Mode], _ work: @escaping @MainActor () -> Void) {
        let names = modes.map { $0.rawValue as CFString } as CFArray
        CFRunLoopPerformBlock(CFRunLoopGetMain(), names) { MainActor.assumeIsolated { work() } }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
