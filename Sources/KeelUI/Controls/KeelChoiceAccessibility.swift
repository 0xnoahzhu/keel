import AppKit

/// One drawn choice of a segmented control, a tab bar or a strip of intervals, as VoiceOver reads and presses it.
///
/// The control builds its elements when VoiceOver asks for them, so a change of the store costs nothing.
public final class KeelChoiceElement: NSAccessibilityElement {
    private let onPress: @MainActor () -> Void
    private var isText = false

    private init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        super.init()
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
        let frame = view.isFlipped
            ? CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
            : rect
        setAccessibilityFrameInParentSpace(frame)
    }
}
