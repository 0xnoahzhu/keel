import AppKit
import KeelCore
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelUI

/// Where something opens: a menu with a corner at the pointer, a popover beside its button, both whole inside the window.
extension AppUser {
    /// How far the thing is from a place, both in points from the top left of the window; 0 when it touches or covers it.
    func distance(from spot: Spot, to place: CGRect) async throws -> CGFloat {
        let frame = try await frame(of: spot)
        let across = max(0, frame.minX - place.maxX, place.minX - frame.maxX)
        let down = max(0, frame.minY - place.maxY, place.minY - frame.maxY)
        return hypot(across, down)
    }

    /// Where a view is, also when something lies over it.
    func place(of view: NSView) -> CGRect {
        let frame = view.convert(view.bounds, to: nil)
        return CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Where the list of the sidebar begins, below the rows of the pages.
    var topOfListPane: CGFloat { sight.views(of: ListPaneView.self).first.map { place(of: $0).minY } ?? 0 }

    /// A place in the list of the sidebar, measured from its top.
    func inListPane(_ x: CGFloat, _ y: CGFloat) -> Spot { .at(x, topOfListPane + y) }

    /// `Show scroll bars: Always`, or a mouse: every bar takes a strip of its pane.
    func showsScrollBarsAlways() async {
        func search(_ view: NSView) {
            (view as? NSScrollView)?.scrollerStyle = .legacy
            view.needsLayout = true
            view.subviews.forEach(search)
        }
        for _ in 0..<2 {
            window.contentView.map(search)
            await settle()
        }
    }

    /// In no pane that scrolls up and down does the content reach under the bar.
    /// Says how many show a bar.
    func expectsNothingUnderScrollBars(sourceLocation: SourceLocation = #_sourceLocation) throws -> Int {
        let panes = sight.views(of: NSScrollView.self).compactMap { $0 as? NSScrollView }.filter {
            $0.frame.width > 0 && $0.hasVerticalScroller && ($0.verticalScroller?.isHidden == false)
        }
        for pane in panes {
            let document = try #require(pane.documentView)
            #expect(pane.contentSize.width < pane.frame.width, "the bar takes no room", sourceLocation: sourceLocation)
            guard !pane.hasHorizontalScroller else { continue }
            let owner = pane.superview.map { String(describing: Swift.type(of: $0)) } ?? ""
            #expect(
                document.frame.width <= pane.contentSize.width + 0.5,
                "\(owner): \(document.frame.width) points in \(pane.contentSize.width)", sourceLocation: sourceLocation
            )
        }
        return panes.count
    }

    /// The pixels of a place in the window, from the top left.
    func picture(of place: CGRect) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("keel-place-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try takesPicture(to: file)
        let whole = try #require(NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = CGFloat(whole.width) / window.frame.width
        let part = place.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let cut = try #require(whole.cropping(to: part))
        return try #require(NSBitmapImageRep(cgImage: cut).representation(using: .bmp, properties: [:]))
    }

    var pointerPlace: CGRect {
        CGRect(x: pointer.x, y: window.frame.height - pointer.y, width: 0, height: 0)
    }

    /// The menu that opened by this press stands at the pointer.
    func expectsMenuAtPointer(_ comment: Comment, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let menu = Spot.kind(KeelMenuView.self)
        let frame = try await frame(of: menu)
        #expect(try await distance(from: menu, to: pointerPlace) <= 8, comment, sourceLocation: sourceLocation)
        #expect(CGRect(origin: .zero, size: window.frame.size).contains(frame), comment, sourceLocation: sourceLocation)
    }

    /// A place in the list of the side bar, `y` below its upper edge: it moves with the number of pages above it.
    func placeInList(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let list = sight.views(of: ListPaneView.self).first.flatMap(sight.visibleFrame)
        return CGPoint(x: x, y: (list?.minY ?? 0) + y)
    }

    /// Where the name of the list stands, and the heads of its columns.
    static let nameOfList: CGFloat = 19, headsOfList: CGFloat = 48

    /// Presses and releases at a point from the top left, so fast that the app gets no turn in between.
    func tapsWithoutATurn(_ point: CGPoint) {
        let place = CGPoint(x: point.x, y: window.frame.height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ).map(window.sendEvent)
        }
    }

    /// What came out of the bell with these words, the newest at the end (A124).
    func notes(_ part: String) -> [Notice] { store.toldNotices.filter { $0.spoken.contains(part) } }

    /// The capsule at the bell, while it is out.
    var capsule: NoticeCapsuleView? {
        let view = controller.toolbarController.toolbarView.noticeCapsule
        return view.notice == nil ? nil : view
    }
}

/// A Mac on which nobody answers the question for permission, and on which a sound does not end.
final class SlowMac: SoundOutput, UserNotifier {
    private let asked = Mutex(0)
    private let played = Mutex<[KeelSoundCue]>([])
    private let posted = Mutex(0)

    var askCount: Int { asked.withLock { $0 } }
    var playedCues: [KeelSoundCue] { played.withLock { $0 } }
    var playCount: Int { playedCues.count }
    var postCount: Int { posted.withLock { $0 } }

    private let ended = Mutex(0)

    /// Whether one of them has ended: then the app waited for it, for nothing else takes this long.
    var hasEnded: Bool { ended.withLock { $0 } > 0 }

    /// Much longer than a test lasts, but not for ever: a test of an app that waits shall fail, not hang.
    private nonisolated(nonsending) func lastsLong() async {
        try? await Task.sleep(for: .seconds(45))
        ended.withLock { $0 += 1 }
    }

    nonisolated(nonsending) func play(_ cue: KeelSoundCue) async {
        played.withLock { $0.append(cue) }
        await lastsLong()
    }

    nonisolated(nonsending) func permissionState() async -> NotificationPermissionState { .notDetermined }

    nonisolated(nonsending) func requestPermissionIfNeeded() async -> NotificationPermissionState {
        asked.withLock { $0 += 1 }
        await lastsLong()
        return .notDetermined
    }

    nonisolated(nonsending) func post(_ request: SystemNotificationRequest) async {
        posted.withLock { $0 += 1 }
        await lastsLong()
    }

    nonisolated(nonsending) func removeDelivered(ids: [String]) async { await lastsLong() }
    nonisolated(nonsending) func setBadgeCount(_ unreadCount: Int) async { await lastsLong() }
}
