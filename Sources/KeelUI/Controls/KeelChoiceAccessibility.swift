import AppKit

/// One drawn choice of a segmented control, a tab bar or a strip of intervals, as VoiceOver reads and presses it.
///
/// The control builds its elements when VoiceOver asks for them, so a change of the store costs nothing.
public final class KeelChoiceElement: NSAccessibilityElement {
    private let onPress: @MainActor () -> Void

    private init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        super.init()
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isAccessibilityEnabled() else { return false }
        let action = onPress
        MainActor.assumeIsolated { action() }
        return true
    }

    /// `rect` is in the coordinates of `view`.
    @MainActor
    public static func make(
        label: String,
        help: String? = nil,
        rect: CGRect,
        in view: NSView,
        isSelected: Bool,
        isEnabled: Bool = true,
        onPress: @escaping @MainActor () -> Void
    ) -> KeelChoiceElement {
        let element = KeelChoiceElement(onPress: onPress)
        element.setAccessibilityParent(view)
        element.setAccessibilityRole(.radioButton)
        element.setAccessibilityLabel(label)
        element.setAccessibilityValue(isSelected ? 1 : 0)
        element.setAccessibilitySelected(isSelected)
        element.setAccessibilityEnabled(isEnabled)
        if let help, help != label {
            element.setAccessibilityHelp(help)
        }
        let frame = view.isFlipped
            ? CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
            : rect
        element.setAccessibilityFrameInParentSpace(frame)
        return element
    }
}
