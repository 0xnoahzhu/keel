import AppKit

/// One drawn choice of a segmented control, a tab bar or a strip of intervals, as VoiceOver reads and presses it.
///
/// The control builds its elements when VoiceOver asks for them, so a change of the store costs nothing.
public final class KeelChoiceElement: NSAccessibilityElement {
    private final class FrameBox: @unchecked Sendable {
        weak var view: NSView?
        var rect: CGRect = .zero
    }

    private let onPress: @MainActor () -> Void
    private let frameBox = FrameBox()
    private var isText = false

    private init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        super.init()
    }

    override public func accessibilityFrame() -> NSRect {
        let box = frameBox
        if let screen = MainActor.assumeIsolated({ () -> NSRect? in
            guard let view = box.view, view.window != nil else { return nil }
            return view.keelAccessibilityScreenFrame(for: box.rect)
        }) {
            return screen
        }
        return super.accessibilityFrame()
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled(), !isText else { return false }
        let action = onPress
        MainActor.assumeIsolated { action() }
        return true
    }

    /// `rect` is in the coordinates of `view`. `isSelected` is nil for a choice that cannot be ticked.
    @MainActor
    public static func make(
        label: String,
        help: String? = nil,
        role: NSAccessibility.Role = .radioButton,
        rect: CGRect,
        in view: NSView,
        isSelected: Bool?,
        isEnabled: Bool = true,
        onPress: @escaping @MainActor () -> Void
    ) -> KeelChoiceElement {
        let element = KeelChoiceElement(onPress: onPress)
        element.setAccessibilityParent(view)
        element.setAccessibilityRole(role)
        element.setAccessibilityLabel(label)
        if let isSelected {
            element.setAccessibilityValue(isSelected ? 1 : 0)
            element.setAccessibilitySelected(isSelected)
        }
        element.setAccessibilityEnabled(isEnabled)
        if let help, help != label {
            element.setAccessibilityHelp(help)
        }
        element.place(at: rect, in: view)
        return element
    }

    /// A drawn text: a title, a message, or a line whose `value` stands at its end.
    @MainActor
    public static func text(
        _ label: String,
        value: String? = nil,
        help: String? = nil,
        rect: CGRect,
        in view: NSView
    ) -> KeelChoiceElement {
        let element = make(label: label, help: help, role: .staticText, rect: rect, in: view, isSelected: nil, onPress: {})
        element.isText = true
        if let value { element.setAccessibilityValue(value) }
        return element
    }

    @MainActor
    public func place(at rect: CGRect, in view: NSView) {
        frameBox.view = view
        frameBox.rect = rect
        let frame = view.isFlipped
            ? CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
            : rect
        setAccessibilityFrameInParentSpace(frame)
    }
}

/// Views that host drawn or glass-wrapped VoiceOver children implement this so `KeelGlassBody` delegates
/// `accessibilityHitTest(_:)` straight to the owning control without recursing through `NSView.hitTest`.
@MainActor
public protocol KeelAccessibilityHitContainer: NSView {
    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any?
}

extension NSView {
    /// Screen rectangle of `rect` in this view's coordinates, even when this view is ignored by VoiceOver (`isAccessibilityElement() == false`).
    @MainActor
    public func keelAccessibilityScreenFrame(for rect: CGRect? = nil) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(rect ?? bounds, to: nil))
    }

    /// Runs a main-actor child lookup from AppKit's nonisolated `accessibilityHitTest(_:)` without capturing `self` across regions.
    public nonisolated func keelAccessibilityHitTestChild(
        at point: NSPoint,
        find: @MainActor (NSView) -> Any?
    ) -> Any? {
        nonisolated(unsafe) var hit: Any?
        MainActor.assumeIsolated {
            guard !isHiddenOrHasHiddenAncestor, keelAccessibilityScreenFrame().contains(point) else { return }
            hit = find(self)
        }
        return hit
    }
}
