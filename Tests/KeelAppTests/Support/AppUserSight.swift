import AppKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelUI

/// Where the user points: at something with a name, at a kind of view, or at a point of the window (x, y from the top left).
struct Spot: ExpressibleByStringLiteral, CustomStringConvertible, ShortInReports {
    enum Way {
        case name(String)
        case row(String)
        case kind(NSView.Type)
        case view(NSView)
        case point(CGPoint)
    }

    var way: Way
    /// Which one, when there are several: 1 is the first one from the top.
    var number = 1
    /// Only what lies in the first view of this kind.
    var container: NSView.Type?
    /// Where in it, as shares of its width and height: the middle, unless said otherwise.
    var share = CGPoint(x: 0.5, y: 0.5)

    init(stringLiteral name: String) { way = .name(name) }
    private init(_ way: Way, number: Int = 1, container: NSView.Type? = nil) {
        self.way = way
        self.number = number
        self.container = container
    }

    /// What VoiceOver calls `name`: its label, its title, its text or the grey text of an empty field.
    static func named(_ name: String, number: Int = 1, in container: NSView.Type? = nil) -> Spot {
        Spot(.name(name), number: number, container: container)
    }
    /// The row of a table or a list, the tile or the menu item with this text in one of its cells: `.row("AAPL", in: PortfolioTableView.self)`.
    static func row(_ text: String, number: Int = 1, in container: NSView.Type? = nil) -> Spot {
        Spot(.row(text), number: number, container: container)
    }
    static func kind(_ type: NSView.Type, number: Int = 1, in container: NSView.Type? = nil) -> Spot {
        Spot(.kind(type), number: number, container: container)
    }
    static func view(_ view: NSView) -> Spot { Spot(.view(view)) }
    static func at(_ x: CGFloat, _ y: CGFloat) -> Spot { Spot(.point(CGPoint(x: x, y: y))) }

    /// Another place of the same thing: `.kind(PriceChartView.self).part(0.9, 0.5)` is near its right edge.
    func part(_ x: CGFloat, _ y: CGFloat) -> Spot {
        var copy = self
        copy.share = CGPoint(x: x, y: y)
        return copy
    }

    var description: String {
        let which = number > 1 ? " number \(number)" : ""
        let place = container.map { " in \($0)" } ?? ""
        switch way {
        case .name(let name): return "\"\(name)\"\(which)\(place)"
        case .row(let text): return "the row \"\(text)\"\(which)\(place)"
        case .kind(let type): return "\(type)\(which)\(place)"
        case .view(let view): return "\(type(of: view))"
        case .point(let point): return "the point \(Int(point.x)), \(Int(point.y))"
        }
    }
}

/// One thing in the window, as the user sees it and VoiceOver reads it.
struct SeenThing: CustomStringConvertible, ShortInReports {
    let role: String
    let name: String
    let value: String
    let placeholder: String
    /// What can be seen of it, in window coordinates, y down.
    let frame: CGRect
    let isEnabled: Bool
    /// The view, or for an element that a view draws itself, the view that draws it.
    let view: NSView
    /// Drawn text that VoiceOver does not know (see `AppUserDrawnThings.swift`).
    var isOnlyDrawn = false

    var description: String {
        let text = value.isEmpty || value == name ? "" : " = \"\(value)\""
        let place = "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        return "\(role) \"\(name)\"\(text) @\(place) \(type(of: view))\(isEnabled ? "" : " (disabled)")\(isOnlyDrawn ? " (only drawn)" : "")"
    }
}

/// Who has the keyboard.
struct KeyboardOwner: Equatable, CustomStringConvertible, ShortInReports {
    /// The control, not the editor that AppKit lends to a text field. The window itself, when nobody has the keyboard.
    let responder: NSResponder
    /// Whether the next letter goes into a text.
    let isEditingText: Bool

    /// What VoiceOver calls it, or the grey text of an empty field.
    @MainActor var name: String {
        guard let view = responder as? NSView else { return "" }
        return view.accessibilityLabel()?.nonEmpty ?? (view as? NSTextField)?.placeholderString ?? ""
    }

    /// What has been typed so far, or nothing when it is no text field.
    @MainActor var text: String? {
        guard isEditingText, let window = (responder as? NSView)?.window else { return nil }
        return (window.firstResponder as? NSTextView)?.string
    }

    /// Whether it lies in a view of this kind, or is one.
    @MainActor func isIn(_ kind: NSView.Type) -> Bool {
        sequence(first: responder as? NSView) { $0?.superview }.prefix { $0 != nil }.contains { $0?.isKind(of: kind) == true }
    }

    static func == (left: KeyboardOwner, right: KeyboardOwner) -> Bool { left.responder === right.responder }
    var description: String { "\(type(of: responder))\(isEditingText ? ", editing" : "")" }
}

/// A failing expectation prints everything inside its values. For these that would be the whole app, hundreds of megabytes.
protocol ShortInReports: CustomReflectable {}
extension ShortInReports {
    public var customMirror: Mirror { Mirror(reflecting: ()) }
}
extension KeelStore: ShortInReports {}
extension MainWindowController: ShortInReports {}

/// Reads a window: the tree of VoiceOver and the views, cut down to what lies inside the window and is not hidden.
@MainActor
struct WindowSight {
    let window: NSWindow

    var root: NSView? { window.contentView }

    func toWindow(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// What of the view can be seen, or nothing when it is hidden, scrolled away or outside the window.
    func visibleFrame(of view: NSView) -> CGRect? {
        guard view.window === window, !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0.01 else { return nil }
        let visible = view.visibleRect.intersection(view.bounds)  // a view that does not clip answers more than itself
        guard visible.width >= 1, visible.height >= 1 else { return nil }
        return toWindow(view.convert(visible, to: nil))
    }

    // MARK: The tree of VoiceOver

    func things(in container: NSView? = nil) -> [SeenThing] {
        guard let root = container ?? root else { return [] }
        var found: [SeenThing] = []
        var seen = Set<ObjectIdentifier>()
        walk(root, owner: root, depth: 0, seen: &seen, into: &found)
        func search(_ view: NSView) {
            guard !view.isHidden else { return }
            found += drawnThings(of: view)
            view.subviews.forEach(search)
        }
        search(root)
        return found
    }

    /// AppKit's own elements (the rows of a table) answer the messages of accessibility without naming the protocol, so every
    /// element is asked by the name of the message.
    private func walk(_ element: AnyObject, owner: NSView, depth: Int, seen: inout Set<ObjectIdentifier>, into found: inout [SeenThing]) {
        guard depth < 60, let element = element as? NSObject, seen.insert(ObjectIdentifier(element)).inserted else { return }
        // A control of AppKit lets its cell speak; the app gives the name to the control.
        let view = element as? NSView ?? (element as? NSCell)?.controlView
        if let view, view.isHidden { return }
        let home = view ?? owner

        if (Self.ask(element, "isAccessibilityElement") as? Bool) == true, let frame = frame(of: element, view: view, owner: home) {
            let label = Self.text(Self.ask(element, "accessibilityLabel")).nonEmpty ?? view?.accessibilityLabel() ?? ""
            found.append(SeenThing(
                role: Self.text(Self.ask(element, "accessibilityRole")).replacingOccurrences(of: "AX", with: ""),
                name: label.isEmpty ? Self.text(Self.ask(element, "accessibilityTitle")) : label,
                value: Self.text(Self.ask(element, "accessibilityValue")),
                placeholder: (view as? NSTextField)?.placeholderString ?? Self.text(Self.ask(element, "accessibilityPlaceholderValue")),
                frame: frame,
                isEnabled: Self.isEnabled(element),
                view: home
            ))
        }
        for child in Self.ask(element, "accessibilityChildren") as? NSArray ?? [] {
            walk(child as AnyObject, owner: home, depth: depth + 1, seen: &seen, into: &found)
        }
    }

    private func frame(of element: NSObject, view: NSView?, owner: NSView) -> CGRect? {
        if let view { return visibleFrame(of: view) }
        guard let shown = visibleFrame(of: owner),
              let onScreen = (Self.ask(element, "accessibilityFrame") as? NSValue)?.rectValue else { return nil }
        let frame = toWindow(window.convertFromScreen(onScreen)).intersection(shown)
        return frame.width >= 1 && frame.height >= 1 ? frame : nil
    }

    private static func ask(_ element: NSObject, _ message: String) -> Any? {
        element.responds(to: NSSelectorFromString(message)) ? element.value(forKey: message) : nil
    }

    private static func text(_ value: Any?) -> String {
        switch value {
        case let text as String: text
        case let text as NSAttributedString: text.string
        case let number as NSNumber: number.stringValue
        default: ""
        }
    }

    /// Only of a control is it certain; the elements that the app makes itself leave the answer at "no" without meaning it.
    private static func isEnabled(_ element: NSObject) -> Bool {
        ((element as? NSCell)?.controlView as? NSControl ?? element as? NSControl)?.isEnabled ?? true
    }

    // MARK: Views

    func views(of type: NSView.Type, in container: NSView? = nil) -> [NSView] {
        var found: [NSView] = []
        func search(_ view: NSView) {
            if view.isHidden { return }
            if view.isKind(of: type), visibleFrame(of: view) != nil { found.append(view) }
            view.subviews.forEach(search)
        }
        if let start = container ?? root { search(start) }
        return found
    }

    /// The view that a click at this point reaches.
    func view(at point: CGPoint) -> NSView? {
        guard let root, let frameView = root.superview else { return nil }
        return frameView.hitTest(CGPoint(x: point.x, y: window.frame.height - point.y))
    }

    /// Whether something else lies over it: a sheet, a menu, a question.
    func isCovered(_ view: NSView, at point: CGPoint) -> Bool {
        guard let hit = self.view(at: point) else { return true }
        return !(hit === view || hit.isDescendant(of: view) || view.isDescendant(of: hit))
    }

    // MARK: Finding

    /// All that fits the spot. What can be clicked comes before what is covered, an exact name before a longer one.
    func find(_ spot: Spot) -> [SeenThing] {
        var container: NSView?
        if let kind = spot.container {
            guard let first = views(of: kind).first else { return [] }
            container = first
        }
        let candidates: [SeenThing]
        switch spot.way {
        case .point(let point):
            guard let view = view(at: point) else { return [] }
            return [thing(for: view, frame: CGRect(origin: point, size: .zero))]
        case .view(let view):
            candidates = visibleFrame(of: view).map { [thing(for: view, frame: $0)] } ?? []
        case .kind(let type):
            candidates = views(of: type, in: container).compactMap { view in
                visibleFrame(of: view).map { thing(for: view, frame: $0) }
            }
        case .row(let text):
            candidates = things(in: container).filter { $0.isOnlyDrawn && $0.name.components(separatedBy: " | ").contains(text) }
        case .name(let name):
            let all = things(in: container)
            candidates = [
                { $0 == name }, { $0.hasPrefix(name) }, { $0.contains(name) }
            ].lazy.map { (fits: (String) -> Bool) in
                all.filter { fits($0.name) || fits($0.value) || ($0.value.isEmpty && fits($0.placeholder)) }
            }.first { !$0.isEmpty } ?? []
        }
        let open = candidates.filter { !isCovered($0.view, at: point(of: spot, in: $0)) }
        return open.isEmpty ? candidates : open
    }

    func point(of spot: Spot, in thing: SeenThing) -> CGPoint {
        if case .point(let point) = spot.way { return point }
        return CGPoint(
            x: thing.frame.minX + thing.frame.width * spot.share.x,
            y: thing.frame.minY + thing.frame.height * spot.share.y
        )
    }

    private func thing(for view: NSView, frame: CGRect) -> SeenThing {
        SeenThing(
            role: (view.accessibilityRole()?.rawValue ?? "?").replacingOccurrences(of: "AX", with: ""),
            name: view.accessibilityLabel() ?? "",
            value: Self.text(view.accessibilityValue()),
            placeholder: (view as? NSTextField)?.placeholderString ?? "",
            frame: frame,
            isEnabled: Self.isEnabled(view),
            view: view
        )
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
