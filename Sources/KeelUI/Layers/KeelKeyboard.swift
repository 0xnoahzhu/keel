import AppKit
import ObjectiveC

/// Who has the keyboard in a window, while things open and close over each other (`PLAN.md` A26).
///
/// A popover, a sheet, a card or a field that appears in place says once, when it is made, that it takes the keyboard
/// (`NSView.takesKeyboard`, `NSView.takesKeyboardInPlace`). From then on nobody has to think of it:
/// - it opens: its first field gets the keyboard, else its list, else the surface itself;
/// - while it is open, Tab goes round inside it in reading order, and a view that is built anew gets the keyboard again;
/// - it closes: whoever had the keyboard before gets it back with the same text selected, or, if that view is gone,
///   the list or the chart of the page (`home`). What has taken the keyboard in the meantime keeps it.
///
/// It opens when it comes into a window or is shown, and closes when it leaves the window or is hidden.
@MainActor
public final class KeelKeyboard {
    /// The keyboard of `window`.
    public static func of(_ window: NSWindow) -> KeelKeyboard {
        if let existing = objc_getAssociatedObject(window, &associationKey) as? KeelKeyboard { return existing }
        let keyboard = KeelKeyboard(window: window)
        objc_setAssociatedObject(window, &associationKey, keyboard, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return keyboard
    }

    private nonisolated(unsafe) static var associationKey: UInt8 = 0

    /// True while a surface that closes hands the keyboard back: a field in it does not report that the person left it.
    public private(set) static var isClosingSurface = false

    /// The list or the chart of the page on show.
    public var home: (() -> NSView?)?

    /// Somebody who has the keyboard. A view that was built anew is recognized by its name.
    private struct Owner {
        weak var view: NSView?
        var name: String?
        var selection: NSRange?

        @MainActor func isSame(as other: NSView) -> Bool {
            view === other || (name != nil && name == KeelKeyboard.name(of: other))
        }
    }

    private struct Loan {
        weak var surface: NSView?
        weak var sentinel: KeelKeyboardSentinel?
        var lender: Owner?
        /// Who inside the surface had it last.
        var last: Owner?
        /// What gets it first was not laid out yet when the surface opened.
        var isWaitingForFirst = false
    }

    /// While the button of the mouse goes down AppKit asks the view under it whether it wants the keyboard. A control that only opens
    /// something says no, so that whoever had the keyboard gets it back afterwards; Tab still reaches it.
    public fileprivate(set) var isMousePress = false {
        didSet { if isMousePress { ownerBeforePress = (currentOwner(), nil) } }
    }

    /// Who had the keyboard when the button of the mouse went down, and the control that took it by that press.
    private var ownerBeforePress: (owner: Owner?, control: Owner?)?

    private weak var window: NSWindow?
    private var loans: [Loan] = []
    private weak var ringed: NSView?
    private var isPressOnPartner = false
    private var isMoving = false
    /// Who got the keyboard back from a surface that is being hidden. AppKit goes on afterwards, for the view that had it before: it
    /// gives it to nobody, or to the next control. That is not what the person asked for.
    fileprivate weak var handedBack: NSView?
    private var observation: NSKeyValueObservation?
    private var endOfEditing: (any NSObjectProtocol)?

    private init(window: NSWindow) {
        self.window = window
        observation = window.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.ownerChanged() }
        }
        // The selection is gone when the field has lost the keyboard; here it still stands.
        endOfEditing = NotificationCenter.default.addObserver(
            forName: NSControl.textDidEndEditingNotification, object: nil, queue: nil
        ) { [weak self] note in
            nonisolated(unsafe) let ending = note
            MainActor.assumeIsolated {
                let editor = ending.userInfo?["NSFieldEditor"] as? NSTextView
                self?.remember(selection: editor?.selectedRange(), of: ending.object as? NSView)
            }
        }
    }

    isolated deinit {
        endOfEditing.map(NotificationCenter.default.removeObserver)
    }

    // MARK: - Who Has It

    /// The view with the keyboard; a text field, not its editor. `nil` while nobody on show has it.
    public var owner: NSView? {
        guard let window, let view = Self.view(of: window.firstResponder), isOnShow(view) else { return nil }
        // The content of a window has it only where that is a surface itself, such as the card of Settings.
        return view !== window.contentView || loans.contains { $0.surface === view } ? view : nil
    }

    private static func view(of responder: NSResponder?) -> NSView? {
        if let editor = responder as? NSText, editor.isFieldEditor { return editor.delegate as? NSView }
        return responder as? NSView
    }

    private static func isButton(_ view: NSView) -> Bool {
        let buttons: Set<NSAccessibility.Role> = [.button, .popUpButton, .menuButton, .checkBox, .radioButton, .radioGroup]
        return view.accessibilityRole().map(buttons.contains) == true
    }

    private func isOnShow(_ view: NSView) -> Bool {
        view.window != nil && view.window === window && !view.isHiddenOrHasHiddenAncestor
    }

    private func isStillThere(_ owner: Owner, outside surface: NSView) -> Bool {
        if let view = owner.view, isOnShow(view) { return !view.isDescendant(of: surface) }
        guard let name = owner.name, let content = window?.contentView else { return false }
        return KeelKeyOrder.stops(in: content).contains { Self.name(of: $0) == name && !$0.isDescendant(of: surface) }
    }

    private static func name(of view: NSView) -> String? {
        guard let label = view.accessibilityLabel(), !label.isEmpty else { return nil }
        return "\(type(of: view)) \(label)"
    }

    private func currentOwner() -> Owner? {
        guard let view = owner else { return nil }
        return Owner(view: view, name: Self.name(of: view), selection: (view as? NSTextField)?.currentEditor()?.selectedRange)
    }

    private func ownerChanged() {
        // The ring around the keyboard is drawn by the view itself, or by the control around a field.
        for view in [ringed, owner] {
            view?.needsDisplay = true
            view?.superview?.needsDisplay = true
        }
        ringed = owner
        if isMousePress {
            ownerBeforePress?.control = currentOwner()
        } else if let owner, ownerBeforePress?.control?.isSame(as: owner) != true {
            ownerBeforePress = nil
        }
        guard let now = currentOwner(), let view = now.view else {
            // Its view was taken away. When the surface is laid out again, the new view of that name gets the keyboard.
            loans.last { $0.sentinel?.kind != .place }?.sentinel?.needsLayout = true
            return
        }
        for index in loans.indices where loans[index].surface.map(view.isDescendant(of:)) == true {
            loans[index].last = now
        }
    }

    private func remember(selection: NSRange?, of field: NSView?) {
        guard let field, let selection else { return }
        for index in loans.indices where loans[index].last?.view === field {
            loans[index].last?.selection = selection
        }
    }

    // MARK: - Giving It

    /// Gives `view` the keyboard, for a person who asked for it: a click, or a command that goes to one field.
    @discardableResult
    public func give(to view: NSView) -> Bool {
        guard let window, isOnShow(view) else { return false }
        if view === owner || view === window.firstResponder { return true }
        return makeOwner(KeelKeyOrder.innermostField(of: view) ?? view)
    }

    /// Everything that the keyboard is given on purpose goes through here: it is not the late call of AppKit that `handedBack` stops.
    @discardableResult
    private func makeOwner(_ responder: NSResponder?) -> Bool {
        handedBack = nil
        return window?.makeFirstResponder(responder) == true
    }

    /// Gives `view` the keyboard when nothing on show has it, so that the arrow keys work as soon as its page opens.
    public func offer(to view: NSView) {
        let isWaiting = loans.contains { $0.sentinel?.kind == .page && $0.surface === owner }
        if owner == nil || isWaiting { give(to: view) }
    }

    private func give(to owner: Owner?, inside scope: NSView?) -> Bool {
        guard let owner else { return false }
        let container = scope ?? window?.contentView
        var target = owner.view.flatMap { view in
            isOnShow(view) && container.map(view.isDescendant(of:)) == true ? view : nil
        }
        if target == nil, let name = owner.name, let container {
            target = KeelKeyOrder.stops(in: container).first { Self.name(of: $0) == name }
        }
        guard let target, give(to: target) else { return false }
        if let editor = (target as? NSTextField)?.currentEditor(), let selection = owner.selection {
            let length = (editor.string as NSString).length
            editor.selectedRange = NSMaxRange(selection) <= length ? selection : NSRange(location: length, length: 0)
        }
        return true
    }

    /// Where the keyboard belongs when nobody has it.
    private func giveToWhoeverIsLeft(_ owner: Owner?) {
        let top = loans.last { $0.surface.map(isOnShow) == true && $0.sentinel?.kind == .surface }
        if give(to: owner, inside: top?.surface) { return }
        if let top {
            if give(to: top.last, inside: top.surface) { return }
            if let first = top.sentinel?.firstView, give(to: first) { return }
        }
        // Nobody had it before: the window hears the keys itself, as then.
        if owner != nil, top == nil, let home = home?(), give(to: home) { return }
        makeOwner(top?.surface ?? window?.contentView)
    }

    // MARK: - Opening and Closing

    fileprivate func opened(_ surface: NSView, _ sentinel: KeelKeyboardSentinel) {
        guard !loans.contains(where: { $0.surface === surface }) else { return }
        loans.removeAll { $0.surface == nil }
        var lender = currentOwner()
        if let press = ownerBeforePress, lender?.view.map({ Self.isButton($0) && press.control?.isSame(as: $0) == true }) ?? true {
            // The person pressed the button that opens this surface, and goes on where they were before. The button may be gone already.
            // A press in a menu that has closed since is not where they were: the button that got the keyboard back then keeps it (A62).
            if lender == nil || press.owner.map({ isStillThere($0, outside: surface) }) ?? true { lender = press.owner }
        }
        if lender?.view.map({ $0.isDescendant(of: surface) }) == true { lender = nil }
        loans.append(Loan(surface: surface, sentinel: sentinel, lender: lender))
        if owner.map({ $0 !== surface && $0.isDescendant(of: surface) }) == true { return }
        if let first = sentinel.firstView, give(to: first) { return }
        loans[loans.count - 1].isWaitingForFirst = true
        makeOwner(surface)
        sentinel.needsLayout = true
    }

    fileprivate func closed(_ surface: NSView) {
        guard let window, let index = loans.firstIndex(where: { $0.surface === surface }) else { return }
        let loan = loans.remove(at: index)
        for other in loans.indices where loans[other].lender?.view.map({ $0.isDescendant(of: surface) }) == true {
            loans[other].lender = loan.lender
        }
        let holder = Self.view(of: window.firstResponder)
        // A surface without a control of its own, such as the review of an order, had given the keyboard to the window around it.
        let first = loan.sentinel?.firstView
        let isTakenBySomebodyElse = owner != nil && holder.map { $0.isDescendant(of: surface) || $0 === first } == false
        guard !isTakenBySomebodyElse else { return }
        let wasClosing = Self.isClosingSurface
        Self.isClosingSurface = true
        defer { Self.isClosingSurface = wasClosing }
        giveToWhoeverIsLeft(loan.lender)
        handedBack = window.contentView.map(surface.isDescendant(of:)) == true ? owner : nil
    }

    /// The top surface, or the page, was laid out: when the view with the keyboard was built anew, the new one gets it.
    fileprivate func settle(_ surface: NSView) {
        guard !isMoving, let index = loans.lastIndex(where: { $0.surface.map(isOnShow) == true && $0.sentinel?.kind != .place }),
              loans[index].surface === surface else { return }
        let top = loans[index]
        let hasSurface = window?.firstResponder === surface
        loans[index].isWaitingForFirst = top.isWaitingForFirst && hasSurface
        if top.isWaitingForFirst, hasSurface {
            if let first = top.sentinel?.firstView, give(to: first) { loans[index].isWaitingForFirst = false }
            return
        }
        guard owner == nil, !hasSurface else { return }
        let wasClosing = Self.isClosingSurface
        Self.isClosingSurface = true
        defer { Self.isClosingSurface = wasClosing }
        if give(to: top.last, inside: surface) { return }
        if let first = top.sentinel?.firstView, give(to: first) { return }
        makeOwner(surface)
    }

    // MARK: - Tab and the Mouse

    /// The surface in front that Tab does not leave, or the whole window.
    private var scope: NSView? {
        loans.last { $0.surface.map(isOnShow) == true && $0.sentinel?.kind == .surface }?.surface ?? window?.contentView
    }

    /// Tab (`forward`) and Shift-Tab: the next control in reading order; after the last one comes the first.
    public func move(from view: NSView? = nil, forward: Bool) {
        guard let scope else { return }
        let start = view.flatMap { isOnShow($0) ? $0 : nil } ?? owner
        let name = (view ?? start).flatMap(Self.name(of:))
        // Leaving a field takes its value over, and that may build the form anew: the way is looked up afterwards.
        isMoving = true
        defer { isMoving = false }
        if (start as? NSTextField)?.currentEditor() != nil {
            makeOwner(nil)
            scope.layoutSubtreeIfNeeded()
        }
        let stops = KeelKeyOrder.stops(in: scope).filter { $0 !== scope }
        guard !stops.isEmpty else { return }
        var index = start.flatMap { start in
            stops.firstIndex { $0 === start } ?? stops.lastIndex { start.isDescendant(of: $0) }
        }
        if index == nil, let name { index = stops.firstIndex { Self.name(of: $0) == name } }
        let next = index.map { ($0 + (forward ? 1 : -1) + stops.count) % stops.count } ?? (forward ? 0 : stops.count - 1)
        if give(to: stops[next]) { stops[next].scrollToVisible(stops[next].bounds) }
    }

    /// Tab in a text field. AppKit would follow the chain of `nextKeyView`, which nobody keeps here.
    fileprivate func takesTab(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 48, event.modifierFlags.isDisjoint(with: [.command, .control, .option]),
              let field = owner as? NSTextField, let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return false }
        let forward = !event.modifierFlags.contains(.shift)
        let command = forward ? #selector(NSResponder.insertTab(_:)) : #selector(NSResponder.insertBacktab(_:))
        // A sentence of fields, such as an alert, has its own order.
        if field.delegate?.control?(field, textView: editor, doCommandBy: command) != true { move(forward: forward) }
        return true
    }

    /// Whether `field`, whose editing has ended, was left by the person: it is still there, and the click was not on a partner of it.
    public func wasLeft(_ field: NSView) -> Bool {
        !Self.isClosingSurface && !isPressOnPartner && isOnShow(field)
    }

    /// The button of the mouse goes down. A click beside a field that stands in the place of something else leaves the field, also
    /// where nothing under the pointer wants the keyboard.
    public func mousePressed(_ event: NSEvent) {
        isPressOnPartner = false
        guard let window, let content = window.contentView,
              let loan = loans.last(where: { $0.sentinel?.kind == .place }),
              let field = loan.surface, let owner, owner.isDescendant(of: field) else { return }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = content.hitTest(point), !hit.isDescendant(of: field) else { return }
        if loan.sentinel?.partners().contains(where: hit.isDescendant(of:)) == true {
            isPressOnPartner = true
            return
        }
        // What lies over the page answers a click itself.
        let layer = content.subviews.first { field.isDescendant(of: $0) }
        guard layer.map(hit.isDescendant(of:)) ?? true else { return }
        if !give(to: loan.lender, inside: scope) { makeOwner(home?() ?? content) }
    }
}

/// A window whose Tab goes through its controls as `KeelKeyboard` says, and where a click beside a field leaves it.
open class KeelWindow: NSWindow {
    private var textEditor: KeelFieldEditor?

    /// The editor that the text fields of the window share; a field for secrets brings its own.
    override open func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        guard !(object is NSSecureTextField) else { return super.fieldEditor(createFlag, for: object) }
        if textEditor == nil, createFlag { textEditor = KeelFieldEditor.make() }
        return textEditor
    }

    override open func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let keyboard = KeelKeyboard.of(self)
        defer { keyboard.handedBack = nil }
        if let view = keyboard.handedBack, view === keyboard.owner { return true }
        return super.makeFirstResponder(responder)
    }

    override open func sendEvent(_ event: NSEvent) {
        KeelPressLog.shared.saw(event, in: self)
        let keyboard = KeelKeyboard.of(self)
        keyboard.handedBack = nil
        guard event.type == .leftMouseDown else {
            if !keyboard.takesTab(event) { super.sendEvent(event) }
            return
        }
        keyboard.mousePressed(event)
        keyboard.isMousePress = true
        super.sendEvent(event)
        keyboard.isMousePress = false
    }

    /// A shortcut does not come through `sendEvent`.
    override open func performKeyEquivalent(with event: NSEvent) -> Bool {
        KeelPressLog.shared.saw(event, in: self)
        return super.performKeyEquivalent(with: event)
    }

    /// Tab that no view wanted.
    override open func keyDown(with event: NSEvent) {
        guard event.keyCode == 48, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            super.keyDown(with: event)
            return
        }
        KeelKeyboard.of(self).move(forward: !event.modifierFlags.contains(.shift))
    }

    override open func selectNextKeyView(_ sender: Any?) { KeelKeyboard.of(self).move(forward: true) }
    override open func selectPreviousKeyView(_ sender: Any?) { KeelKeyboard.of(self).move(forward: false) }
    override open func selectKeyView(following view: NSView) { KeelKeyboard.of(self).move(from: view, forward: true) }
    override open func selectKeyView(preceding view: NSView) { KeelKeyboard.of(self).move(from: view, forward: false) }

    /// The empty unified toolbar exists only to place standard window buttons; macOS toolbar and tab-bar commands must not act on it.
    override open func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if let action = item.action,
           action == #selector(NSWindow.toggleToolbarShown(_:))
            || action == #selector(NSWindow.runToolbarCustomizationPalette(_:))
            || action == #selector(NSWindow.toggleTabBar(_:))
            || action == #selector(NSWindow.toggleTabOverview(_:)) {
            return false
        }
        return super.validateUserInterfaceItem(item)
    }

    override open func toggleToolbarShown(_ sender: Any?) {}
    override open func runToolbarCustomizationPalette(_ sender: Any?) {}
}

/// Edits the text of the fields of a window. Undo is done before anybody hears of it: who hears of a text in the middle of it and
/// sets something in the field gives the undo that is still running more to take back, and it never ends.
final class KeelFieldEditor: NSTextView {
    private var isChangeUntold = false

    static func make() -> KeelFieldEditor {
        let editor = KeelFieldEditor(frame: .zero)
        editor.isFieldEditor = true
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(editor, selector: #selector(undoIsDone), name: name, object: nil)
        }
        return editor
    }

    override func didChangeText() {
        if let undoManager, undoManager.isUndoing || undoManager.isRedoing {
            isChangeUntold = true
        } else {
            super.didChangeText()
        }
    }

    /// Undo and Redo of the typing work where the menu bar is empty too: behind the lock.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.firstResponder === self, event.charactersIgnoringModifiers?.lowercased() == "z", let undoManager else {
            return super.performKeyEquivalent(with: event)
        }
        if modifiers == [.command], undoManager.canUndo {
            undoManager.undo()
        } else if modifiers == [.command, .shift], undoManager.canRedo {
            undoManager.redo()
        } else {
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    @objc private func undoIsDone() {
        guard isChangeUntold else { return }
        isChangeUntold = false
        super.didChangeText()
    }
}

extension NSTextView {
    /// Undo and Redo have no typing any more: the text of the field belongs to something else now.
    public func forgetTyping() {
        breakUndoCoalescing()
        undoManager?.removeAllActions()
    }
}

// MARK: - Saying So

extension NSView {
    /// This view is a surface that opens and closes: while it is on show it has the keyboard, and Tab stays inside it.
    /// - Parameter first: who gets the keyboard; without it the first field, else the list, else the surface itself.
    public func takesKeyboard(first: (() -> NSView?)? = nil) {
        addSubview(KeelKeyboardSentinel(.surface, first: first))
    }

    /// This view is a part of the page that comes in the place of another one, such as the option chain: it has the keyboard at once,
    /// and Tab goes on to the rest of the window.
    public func takesKeyboardAsPage(first: @escaping () -> NSView?) {
        addSubview(KeelKeyboardSentinel(.page, first: first))
    }

    /// This view is a field that appears in the place of something else, such as a name that is edited: it has the keyboard at once.
    /// Leaving it, also with a click beside it, is up to its owner (`KeelTextField.onLeave`). A click on one of `partners` does not leave it.
    public func takesKeyboardInPlace(partners: @escaping () -> [NSView] = { [] }) {
        addSubview(KeelKeyboardSentinel(.place, partners: partners))
    }
}

/// A content that knows better than its popover who gets the keyboard first.
@MainActor
public protocol KeelKeyboardFirst: NSView {
    var firstForKeyboard: NSView? { get }
}

/// A frame around a text field: whoever gives it the keyboard means the field.
@MainActor
protocol KeelFieldControl: NSView {
    var fieldForKeyboard: NSTextField { get }
}

extension NSView {
    /// Gives this view the keyboard, for a click on it or a command that goes to it.
    public func takeKeyboard() {
        if let window { KeelKeyboard.of(window).give(to: self) }
    }
}

/// Lies unseen in a surface and tells the keyboard of the window when the surface comes and goes: AppKit tells every view.
@MainActor
final class KeelKeyboardSentinel: NSView {
    enum Kind {
        case surface
        case place
        case page
    }

    let kind: Kind
    let partners: () -> [NSView]
    private let first: (() -> NSView?)?

    init(
        _ kind: Kind,
        first: (() -> NSView?)? = nil,
        partners: @escaping () -> [NSView] = { [] }
    ) {
        self.kind = kind
        self.first = first
        self.partners = partners
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var firstView: NSView? {
        guard let superview else { return nil }
        return first?() ?? KeelKeyOrder.first(in: superview)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        open()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window { close() }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        open()
    }

    override func viewDidHide() {
        super.viewDidHide()
        close()
    }

    override func layout() {
        super.layout()
        if let window, let superview { KeelKeyboard.of(window).settle(superview) }
    }

    private func open() {
        guard let window, let superview, !isHiddenOrHasHiddenAncestor else { return }
        KeelKeyboard.of(window).opened(superview, self)
    }

    private func close() {
        guard let window, let superview else { return }
        KeelKeyboard.of(window).closed(superview)
    }
}

// MARK: - The Order of Tab

/// Says which part of a view Tab stops at, where a look at the view does not tell.
public enum KeelKeyStop: Sendable {
    /// The view, and nothing inside it: a list whose rows are walked with the arrows.
    case itself
    /// The view, then what is inside it.
    case itselfAndContents
    /// Only what is inside it.
    case contents
}

@MainActor
public protocol KeelKeyStopping: NSView {
    var keyStop: KeelKeyStop { get }
}

/// The controls of a surface in the order in which they are read: from the top, and in a row from the left; what stands together in
/// one view stays together.
@MainActor
public enum KeelKeyOrder {
    public static func stops(in container: NSView) -> [NSView] {
        var found: [NSView] = []
        collect(container, into: &found)
        return found
    }

    /// Who gets the keyboard when `surface` opens: its first field, else its list, else nobody in it.
    static func first(in surface: NSView) -> NSView? {
        if surface is KeelFieldControl || surface is NSTextField { return surface }
        if let chosen = (surface as? KeelKeyboardFirst)?.firstForKeyboard { return chosen }
        for view in surface.subviews {
            if let chosen = (view as? KeelKeyboardFirst)?.firstForKeyboard { return chosen }
        }
        let stops = stops(in: surface)
        let lists: Set<NSAccessibility.Role> = [.list, .table, .grid, .outline]
        return stops.first { $0 is NSTextField }
            ?? stops.first { $0 !== surface && $0.accessibilityRole().map(lists.contains) == true }
    }

    /// The text field of a control that is a frame around one.
    static func innermostField(of view: NSView) -> NSTextField? {
        // A field that only shows where to search cannot be typed in: its frame has the keyboard then.
        if let field = (view as? KeelFieldControl)?.fieldForKeyboard, field.isEditable { return field }
        if view.acceptsFirstResponder { return nil }
        return stops(in: view).lazy.compactMap { $0 as? NSTextField }.first
    }

    private static func collect(_ view: NSView, into found: inout [NSView]) {
        guard !view.isHidden, !(view is NSScroller) else { return }
        if let text = view as? NSText {
            // Skip field editors attached to NSTextField, and read-only text views; keep editable multi-line text views (e.g., ProblemTextView).
            if let tv = text as? NSTextView, tv.isEditable, !tv.isFieldEditor, acceptsKeyboard(tv) {
                found.append(tv)
            }
            return
        }
        let accepts = acceptsKeyboard(view)
        let kind = (view as? KeelKeyStopping)?.keyStop
        if kind == .itself || view is NSControl {
            if accepts { found.append(view) }
            return
        }
        let place = found.count
        for child in inReadingOrder(view.subviews) { collect(child, into: &found) }
        if accepts, kind == .itselfAndContents || (kind == nil && found.count == place) {
            found.insert(view, at: place)
        }
    }

    private static func acceptsKeyboard(_ view: NSView) -> Bool {
        guard view.acceptsFirstResponder, view.bounds.width > 1, view.bounds.height > 1,
              !(view is NSScrollView), !(view is NSClipView) else { return false }
        if let field = view as? NSTextField { return field.isEditable && field.isEnabled }
        return true
    }

    private static func inReadingOrder(_ views: [NSView]) -> [NSView] {
        // Window coordinates grow upwards, whatever way the views count.
        let placed = views.map { ($0, $0.convert($0.bounds, to: nil)) }.sorted { $0.1.maxY > $1.1.maxY }
        var rows: [[(NSView, CGRect)]] = []
        for item in placed {
            if let head = rows.last?.first, item.1.midY > head.1.minY, item.1.maxY > head.1.midY {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.flatMap { $0.sorted { $0.1.minX < $1.1.minX } }.map(\.0)
    }
}
