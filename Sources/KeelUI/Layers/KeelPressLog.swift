import AppKit
import KeelDomain

/// Every click and every key once, as it reaches a window of Keel, before anybody acts on it (kind `press` of the log). A press
/// with no `do` and no `view` behind it did nothing.
///
/// Subclasses hand an event on to their superclass, and a key can wait for its turn meanwhile: whoever sees it first writes it.
@MainActor
public final class KeelPressLog {
    public static let shared = KeelPressLog()

    /// What the app says about a window: its name, and what lies in front in it.
    public struct Place {
        public var window: String
        /// The sheet, popover, menu or question in front.
        public var front: String?
        /// While Keel is locked only that something was typed stands in the log, never what.
        public var isLocked: Bool

        public init(window: String, front: String? = nil, isLocked: Bool = false) {
            (self.window, self.front, self.isLocked) = (window, front, isLocked)
        }
    }

    public var log = KeelLog.silent
    public var place: (NSWindow) -> Place = { Place(window: $0.identifier?.rawValue ?? "window") }
    /// Whether a text on a control is one of Keel's own. Any other can be a name that was typed, or a headline.
    public var isOwnText: (String) -> Bool = { _ in false }
    /// The symbol that a row is about.
    public var symbol: (String) -> String? = { _ in nil }

    private weak var last: NSEvent?
    /// One event can come back as another object: from a queue, or from a monitor.
    private var lastStamp: (type: NSEvent.EventType, time: TimeInterval, number: Int)?

    init() {}

    public func saw(_ event: NSEvent, in window: NSWindow) {
        guard !log.isSilent else { return }
        let name: String
        switch event.type {
        case .leftMouseDown: name = event.clickCount > 1 ? "double-click" : "click"
        case .rightMouseDown: name = "right-click"
        case .otherMouseDown: name = "other-click"
        case .keyDown: name = "key"
        default: return
        }
        guard event !== last else { return }
        let stamp = (event.type, event.timestamp, event.type == .keyDown ? Int(event.keyCode) : event.eventNumber)
        if event.timestamp > 0, let lastStamp, lastStamp == stamp { return }
        last = event
        lastStamp = stamp

        let place = place(window)
        var fields: LogFields = ["window": place.window, "in": place.front]
        if event.type == .keyDown {
            key(event, in: window, isLocked: place.isLocked, fields)
            return
        }
        let point = event.locationInWindow
        let height = window.contentView?.bounds.height ?? window.frame.height
        // From the top left corner, as in a picture of the window.
        fields = fields.with([
            "x": Int(point.x.rounded()), "y": Int((height - point.y).rounded()),
            "width": Int(window.frame.width), "height": Int(window.frame.height)
        ])
        if let content = window.contentView,
           let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point) {
            fields = fields.with(control(hit, at: window.convertPoint(toScreen: point)))
        }
        log.write(.press, name, fields)
    }

    private func key(_ event: NSEvent, in window: NSWindow, isLocked: Bool, _ fields: LogFields) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isText = window.firstResponder is NSText || window.firstResponder is NSTextInputClient
        // A shortcut is a command also in a text field; everything else there is typing.
        guard !isLocked, !isText || !modifiers.isDisjoint(with: [.command, .control]) else {
            log.write(.press, "typing", fields)
            return
        }
        let key = Self.name(of: event)
        if event.isARepeat {
            log.count(.press, "key-held", of: key, fields)
        } else {
            log.write(.press, "key", fields.with(["key": key, "control": window.firstResponder.map { Self.typeName(of: $0) }]))
        }
    }

    static func name(of event: NSEvent) -> String {
        var name = ""
        for (flag, word) in [(NSEvent.ModifierFlags.control, "ctrl+"), (.option, "opt+"), (.shift, "shift+"), (.command, "cmd+")]
        where event.modifierFlags.contains(flag) { name += word }
        let named: [UInt16: String] = [
            36: "return", 48: "tab", 49: "space", 51: "delete", 53: "esc", 76: "enter", 117: "forward-delete", 115: "home", 119: "end",
            116: "page-up", 121: "page-down", 123: "left", 124: "right", 125: "down", 126: "up"
        ]
        return name + (named[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased() ?? "\(event.keyCode)")
    }

    /// The nearest thing under the pointer that has a name for a person: the view itself, or what holds it.
    private func control(_ hit: NSView, at screenPoint: NSPoint) -> LogFields {
        var fields: LogFields = ["view": Self.typeName(of: hit)]
        // A view that draws its rows or tabs itself tells VoiceOver about them.
        let parts = Self.parts(of: hit, at: screenPoint)
        let labels = parts.compactMap(Self.label)
        // `Orders 4`: the number is not Keel's own word.
        let names = labels.map { label in String(label.reversed().drop { $0.isNumber || $0 == " " }.reversed()) }
        fields["part"] = names.last { isOwnText($0) }.map(LogValue.text)
        // The row whose cell was hit says what it is about, or one of its other cells does.
        let cells = parts.flatMap { (Self.ask($0, "accessibilityChildren") as? [NSObject] ?? []).prefix(30) }
            .map { (Self.label(of: $0) ?? "") + " " + (Self.ask($0, "accessibilityValue") as? String ?? "") }
        fields["symbol"] = (labels + cells).lazy.compactMap { [symbol] in symbol($0) }.first.map(LogValue.text)
        if let table = hit as? NSTableView {
            let row = table.row(at: table.convert(table.window?.convertPoint(fromScreen: screenPoint) ?? .zero, from: nil))
            if row >= 0 { fields["row"] = .integer(row) }
        }
        var next: NSView? = hit
        var steps = 0
        while let view = next, steps < 12 {
            defer { next = view.superview; steps += 1 }
            let identifier = view.identifier?.rawValue ?? view.accessibilityIdentifier()
            if fields["identifier"] == nil, !identifier.isEmpty, !identifier.hasPrefix("_NS") { fields["identifier"] = .text(identifier) }
            guard fields["control"] == nil, view.isAccessibilityElement() || view is NSControl else { continue }
            fields["control"] = .text(Self.typeName(of: view))
            if let control = view as? NSControl, !control.isEnabled { fields["enabled"] = .flag(false) }
            guard let label = [view.accessibilityLabel(), view.accessibilityTitle()].compactMap({ $0 }).first(where: { !$0.isEmpty })
            else { continue }
            if isOwnText(label) { fields["name"] = .text(label) } else { fields["symbol"] = symbol(label).map(LogValue.text) }
        }
        return fields
    }

    /// What VoiceOver finds there, from the outside in. Rows and cells of AppKit answer the questions without saying that they can.
    private static func parts(of view: NSView, at point: NSPoint) -> [NSObject] {
        var found: [NSObject] = []
        while found.count < 4, let children = ask(found.last ?? view, "accessibilityChildren") as? [NSObject],
              let child = children.prefix(500).first(where: { (ask($0, "accessibilityFrame") as? NSValue)?.rectValue.contains(point) == true }) {
            found.append(child)
        }
        return found
    }

    private static func label(of object: NSObject) -> String? {
        (ask(object, "accessibilityLabel") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func ask(_ object: NSObject, _ question: String) -> Any? {
        object.responds(to: Selector(question)) ? object.value(forKey: question) : nil
    }

    private static func typeName(of object: NSObject) -> String { String(describing: type(of: object)) }
}
