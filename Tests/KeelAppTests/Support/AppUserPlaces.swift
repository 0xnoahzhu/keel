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

    /// The bars with this note in the window.
    func notes(_ part: String) -> [KeelNoteBarView] {
        sight.views(of: KeelNoteBarView.self).compactMap { $0 as? KeelNoteBarView }.filter { $0.model.text.contains(part) }
    }
}

/// A Mac on which nobody answers the question for permission, and on which a sound does not end.
final class SlowMac: SoundOutput, UserNotifier {
    private let asked = Mutex(0)
    private let played = Mutex(0)
    private let posted = Mutex(0)

    var askCount: Int { asked.withLock { $0 } }
    var playCount: Int { played.withLock { $0 } }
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
        played.withLock { $0 += 1 }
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
