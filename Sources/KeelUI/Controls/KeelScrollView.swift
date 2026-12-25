import AppKit

/// The one scroll view of Keel (`PLAN.md` A84). Its bars lie over what they show and move nothing when they appear, as macOS does it with a
/// trackpad, also where a mouse is connected. Who asks for bars that are always there (System Settings, Appearance, Show scroll bars:
/// Always) gets them everywhere, with room of their own beside the content.
open class KeelScrollView: NSScrollView {
    /// What macOS keeps under this name is `Always`, `WhenScrolling` or `Automatic`.
    static func style(whenShowing choice: String?) -> NSScroller.Style { choice == "Always" ? .legacy : .overlay }

    private static var wantedStyle: NSScroller.Style { style(whenShowing: UserDefaults.standard.string(forKey: "AppleShowScrollBars")) }

    override public init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        automaticallyAdjustsContentInsets = false
        takeStyle()
        NotificationCenter.default.addObserver(
            self, selector: #selector(choiceDidChange), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil
        )
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// AppKit gives every scroll view the preferred style at the same notice, so Keel's own comes after it.
    @objc private func choiceDidChange() { perform(#selector(takeStyle), with: nil, afterDelay: 0) }

    @objc private func takeStyle() {
        guard scrollerStyle != Self.wantedStyle else { return }
        scrollerStyle = Self.wantedStyle
        // The pages lay their content out by the room that the bars leave.
        superview?.needsLayout = true
    }
}
