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

    /// Only for tests: the style that this one view keeps, whatever the choice in System Settings.
    var styleForTests: NSScroller.Style? { didSet { takeStyle() } }

    /// AppKit gives every scroll view of the program the style it prefers, which with a mouse is the bar that is always there. It does so
    /// with a notice, and without one when a web view draws (the page of a result card): so whatever is asked for, Keel's own style stays.
    override open var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set {
            let kept = styleForTests ?? Self.wantedStyle
            // A web view that moves makes AppKit ask again and again.
            guard super.scrollerStyle != kept else { return }
            super.scrollerStyle = kept
            // The pages lay their content out by the room that the bars leave.
            superview?.needsLayout = true
        }
    }

    /// The choice in System Settings may have changed; what is kept of it can be read a moment after the notice.
    @objc private func choiceDidChange() { perform(#selector(takeStyle), with: nil, afterDelay: 0) }

    @objc private func takeStyle() { scrollerStyle = styleForTests ?? Self.wantedStyle }
}
