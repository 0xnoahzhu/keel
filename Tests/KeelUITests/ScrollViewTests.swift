import AppKit
@testable import KeelUI
import Testing

/// A84: one scroll view for all pages.
@Suite("KeelUI A84: the one scroll view")
@MainActor
struct ScrollViewTests {
    @Test("Bars lie over the content for everybody who has not asked for bars that are always there")
    func choices() {
        #expect(KeelScrollView.style(whenShowing: nil) == .overlay)
        #expect(KeelScrollView.style(whenShowing: "Automatic") == .overlay)
        #expect(KeelScrollView.style(whenShowing: "WhenScrolling") == .overlay)
        #expect(KeelScrollView.style(whenShowing: "Always") == .legacy)
    }

    @Test("A bar over the content takes no room, one that is always there takes its own; a notice of macOS brings the style of the choice back")
    func room() async throws {
        let scroll = KeelScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        let wanted = KeelScrollView.style(whenShowing: UserDefaults.standard.string(forKey: "AppleShowScrollBars"))
        #expect(scroll.scrollerStyle == wanted)
        for style in [NSScroller.Style.overlay, .legacy] {
            scroll.styleForTests = style
            #expect(scroll.scrollerStyle == style)
            scroll.tile()
            #expect((scroll.contentSize.width == 200) == (style == .overlay))
        }
        scroll.styleForTests = nil
        #expect(scroll.scrollerStyle == wanted)
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        for _ in 0..<200 where scroll.scrollerStyle != wanted { try await Task.sleep(for: .milliseconds(10)) }
        #expect(scroll.scrollerStyle == wanted)
    }

    /// A213: with a mouse AppKit asked for bars that are always there, without a notice, as soon as a web view drew.
    @Test("Whatever style AppKit asks for, the style of the choice stays and the content keeps its room", arguments: [NSScroller.Style.overlay, .legacy])
    func whateverIsAsked(wanted: NSScroller.Style) {
        let scroll = KeelScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = false
        scroll.styleForTests = wanted
        scroll.tile()
        let room = scroll.contentSize.width
        for asked in [NSScroller.Style.legacy, .overlay] {
            scroll.scrollerStyle = asked
            scroll.tile()
            #expect(scroll.scrollerStyle == wanted)
            #expect(scroll.verticalScroller?.scrollerStyle == wanted)
            #expect(scroll.contentSize.width == room)
        }
    }
}
