import AppKit
import Foundation
import KeelDomain

/// Marker `Place` type for surfaces whose pointer-stability check depends only on `(thing, control)` without extra geometry.
public struct KeelPointerNoPlace: Equatable, Hashable, Sendable {
    public init() {}
}

/// Shared pointer-safety guard for interactive surfaces whose content or layout can change under a resting pointer (`PLAN.md` A166, A172).
///
/// The helper knows nothing about any list, table, or panel. Callers describe what lies under the pointer as a `Spot`
/// (`windowPoint`, `isInside`, `thing`, `control`, `place`), report user actions (`notePointerMoved`, `notePointerExited`,
/// `noteScroll`, `noteUserChose`, `noteUserChangedSurface`, `prepareForPress`, `beginPress`, `dragPress`, `endPress`),
/// and notify on content or layout changes (`reconcileAfterContentChange`, `validatePress`).
///
/// Rules enforced without timers and at zero cost on quotes when the pointer is elsewhere:
/// 1. Controls act on release (`endPress`), never on press (`beginPress`), and only if the remembered `(thing, control, action)`
///    still matches and `isExposed` holds on release.
/// 2. If a different `thing`, `control`, or `place` moves under a resting pointer without the user moving the pointer or
///    acting on the surface, hover is suppressed and presses are swallowed for `guardInterval` (0.6 s on `clock`).
/// 3. Repeated changes extend the deadline; a press begun while guarded stays swallowed even if released after the deadline.
/// 4. Double-click tracking (`effectiveClickCount`) counts repeated clicks only when both land on the same `thing`.
@MainActor
public final class KeelPointerGuard<
    Thing: Equatable,
    Control: Equatable,
    Place: Equatable,
    Action: Equatable
> {
    public static var defaultGuardInterval: TimeInterval { 0.6 }
    public static var restingGuardRadius: CGFloat { 8.0 }

    /// Snapshot of what lies under the pointer on the guarded surface at one instant.
    public struct Spot: Equatable {
        /// Pointer location in window coordinates.
        public var windowPoint: CGPoint
        /// Whether the pointer currently lies inside the visible, exposed surface.
        public var isInside: Bool
        /// Identity of the entity/container under the pointer (e.g. a row identity or previewed target).
        public var thing: Thing?
        /// Identity of the enabled clickable control under the pointer, if any.
        public var control: Control?
        /// Surface-defined geometry/place of `thing` or `control` (e.g. rounded top-Y + height for a table row).
        public var place: Place?

        public init(
            windowPoint: CGPoint,
            isInside: Bool,
            thing: Thing? = nil,
            control: Control? = nil,
            place: Place? = nil
        ) {
            self.windowPoint = windowPoint
            self.isInside = isInside
            self.thing = thing
            self.control = control
            self.place = place
        }

        /// True when the same inside/outside state, entity identity, control, and place remain under the pointer.
        public func hasSameContent(as other: Spot) -> Bool {
            isInside == other.isInside
                && thing == other.thing
                && control == other.control
                && place == other.place
        }
    }

    /// An in-flight pointer press kept with its identity until release or cancellation.
    public struct ActivePress: Equatable {
        public let thing: Thing
        public let control: Control
        public let action: Action
        public let pressPointInWindow: CGPoint
        public let initialPlace: Place?
        public var isInside: Bool
        public var isInvalidated: Bool
    }

    /// Result of reconciling the pointer against a surface content or layout change.
    public enum ReconcileOutcome: Equatable {
        /// Nothing under the pointer changed (or the pointer is outside); caller keeps hover state as-is.
        case unchanged
        /// Pointer is no longer over the surface or only container bounds shifted; caller clears hover without arming.
        case clearHover
        /// Different content or layout moved under a resting pointer; 0.6 s guard is armed and caller clears hover.
        case armedGuard
    }

    /// Clock used for the post-change guard (no timer is ever started).
    public var clock: any KeelClock
    /// Duration of the post-change guard window (default 0.6 s).
    public var guardInterval: TimeInterval

    /// Deadline until which presses are swallowed; `nil` when never armed.
    public private(set) var guardUntil: Date?
    /// Spot that moved under the resting pointer when the guard was armed (`nil` when armed across the whole surface).
    public private(set) var guardedSpot: Spot?
    /// Last known pointer location in window coordinates while over this surface.
    public private(set) var lastPointerWindowPoint: CGPoint?
    /// Last recorded spot under the pointer.
    public private(set) var lastSpot: Spot?
    /// Window point at which hover stays suppressed until the pointer moves by more than 0.5 pt.
    public private(set) var suppressedHoverWindowPoint: CGPoint?
    /// Set when the surface became visible or changed without a known pointer spot, prompting a nil-spot check.
    public private(set) var needsPostChangeCheck: Bool = false
    /// Thing explicitly chosen by a body click on the surface (e.g. selecting a row whose height may grow in place).
    public private(set) var userChosenThing: Thing?
    /// Active press between `mouseDown` and `mouseUp`, if any.
    public private(set) var activePress: ActivePress?

    private var swallowedPress = false
    private var lastBodyClickThing: Thing?

    public init(
        clock: any KeelClock = SystemClock(),
        guardInterval: TimeInterval = 0.6
    ) {
        self.clock = clock
        self.guardInterval = guardInterval
    }

    /// True while inside the post-change guard window.
    public var isGuarded: Bool {
        guard let guardUntil else { return false }
        return clock.now < guardUntil
    }

    /// True while inside the post-change guard window for `spot`.
    /// Blocks presses on the control or resting neighborhood (`<= restingGuardRadius`) that came under the pointer,
    /// while allowing a deliberate move to a different control afterwards (`A172`).
    public func isGuarded(at spot: Spot) -> Bool {
        guard isGuarded else { return false }
        guard let guarded = guardedSpot else { return true }
        if let guardedControl = guarded.control, spot.thing == guarded.thing, spot.control == guardedControl {
            return true
        }
        return hypot(spot.windowPoint.x - guarded.windowPoint.x,
                     spot.windowPoint.y - guarded.windowPoint.y) <= Self.restingGuardRadius
    }

    /// True while hover is suppressed at the resting pointer location after an uninitiated change.
    public var isHoverSuppressed: Bool {
        suppressedHoverWindowPoint != nil
    }

    /// True when this guard is currently tracking a pointer inside or over the surface.
    public var isTrackingPointer: Bool {
        lastSpot != nil || lastPointerWindowPoint != nil
    }

    /// True while a control press is being tracked between `mouseDown` and `mouseUp`.
    public var hasActivePress: Bool {
        activePress != nil
    }

    /// True while a guarded or disabled press is being swallowed until `mouseUp`.
    public var isSwallowingPress: Bool {
        swallowedPress
    }

    /// The control that should currently draw pressed (`nil` if no press, dragged away, or invalidated).
    public var visuallyPressedControl: (thing: Thing, control: Control)? {
        guard let press = activePress, !press.isInvalidated, press.isInside else { return nil }
        return (press.thing, press.control)
    }

    // MARK: - Window Pointer Lookup

    /// Resolves the pointer location in window coordinates, falling back to `mouseLocationOutsideOfEventStream`
    /// only when requested (for nil-spot post-change checks).
    public func effectivePointerWindowPoint(
        in view: NSView,
        usingWindowLocationFallback: Bool
    ) -> CGPoint? {
        if let pt = lastPointerWindowPoint { return pt }
        guard usingWindowLocationFallback,
              let window = view.window,
              let content = window.contentView else {
            return nil
        }
        let pt = window.mouseLocationOutsideOfEventStream
        let contentPt = content.convert(pt, from: nil)
        guard content.bounds.contains(contentPt) else { return nil }
        return pt
    }

    // MARK: - Pointer Movement, Exit, Lifecycle, & User Actions

    /// Reports real user pointer movement (`mouseMoved`).
    /// Returns `true` when hover may update; returns `false` if the pointer is still within 0.5 pt of a guarded resting spot.
    @discardableResult
    public func notePointerMoved(to spot: Spot) -> Bool {
        lastPointerWindowPoint = spot.windowPoint
        lastSpot = spot
        needsPostChangeCheck = false
        userChosenThing = nil
        if let suppressed = suppressedHoverWindowPoint {
            if hypot(spot.windowPoint.x - suppressed.x, spot.windowPoint.y - suppressed.y) <= 0.5 {
                return false
            }
            suppressedHoverWindowPoint = nil
        }
        return true
    }

    /// Reports that the pointer left the surface (`mouseExited`) when no press drag is active.
    public func notePointerExited() {
        lastPointerWindowPoint = nil
        lastSpot = nil
        suppressedHoverWindowPoint = nil
    }

    /// Reports window resign-key/resign-active, view hiding, window detachment, or a modal cover.
    public func noteSurfaceLostPointer() {
        lastPointerWindowPoint = nil
        lastSpot = nil
        suppressedHoverWindowPoint = nil
        activePress = nil
        swallowedPress = false
        lastBodyClickThing = nil
        userChosenThing = nil
    }

    /// Reports that the surface became visible again (`viewDidUnhide`) without recent pointer movement.
    public func noteSurfaceRevealed() {
        lastPointerWindowPoint = nil
        lastSpot = nil
        needsPostChangeCheck = true
    }

    /// Records the thing the user explicitly selected by clicking its body (used for own-row growth exemptions).
    public func noteUserChose(_ thing: Thing?) {
        userChosenThing = thing
    }

    /// Reports that the user changed the surface themself via a click on the surface: updates the spot without arming.
    public func noteUserChangedSurface(to spot: Spot?) {
        needsPostChangeCheck = false
        userChosenThing = nil
        if let spot {
            lastSpot = spot
            lastPointerWindowPoint = spot.windowPoint
        } else {
            lastSpot = nil
            lastPointerWindowPoint = nil
        }
    }

    /// Reports a scroll event. User-initiated scrolling with unchanged structure updates the spot without arming;
    /// programmatic or content-driven scroll shifts reconcile and arm the 0.6 s guard if content moved under the pointer.
    @discardableResult
    public func noteScroll(
        isUserInitiated: Bool,
        resolveSpot: (_ fallbackToWindowPointer: Bool) -> Spot?
    ) -> ReconcileOutcome {
        if isUserInitiated {
            if let spot = resolveSpot(false) {
                lastSpot = spot
                lastPointerWindowPoint = spot.windowPoint
            }
            return .unchanged
        }
        return reconcileAfterContentChange(armWhenSpotWasNil: true, resolveSpot: resolveSpot)
    }

    /// Arms or extends the post-change guard deadline for `spot` without starting any timer.
    public func armGuard(at spot: Spot) {
        guardedSpot = spot
        armGuardDeadline(at: spot.windowPoint)
    }

    /// Arms or extends the post-change guard deadline across the whole surface at `windowPoint` without starting any timer.
    public func armGuard(at windowPoint: CGPoint) {
        guardedSpot = nil
        armGuardDeadline(at: windowPoint)
    }

    private func armGuardDeadline(at windowPoint: CGPoint) {
        suppressedHoverWindowPoint = windowPoint
        let guardEnd = clock.now.addingTimeInterval(guardInterval)
        if let existing = guardUntil {
            guardUntil = max(existing, guardEnd)
        } else {
            guardUntil = guardEnd
        }
    }

    /// Reconciles pointer state after content, layout, or visibility changed.
    ///
    /// Costs nothing (never invokes `resolveSpot` or `clock`) when `lastSpot == nil` and neither `armWhenSpotWasNil`
    /// nor `needsPostChangeCheck` is set.
    @discardableResult
    public func reconcileAfterContentChange(
        containerFrameChanged: Bool = false,
        armWhenSpotWasNil: Bool = false,
        fromLayout: Bool = false,
        isLayoutPending: Bool = false,
        isExemptChange: ((_ before: Spot, _ after: Spot, _ userChosen: Thing?) -> Bool)? = nil,
        resolveSpot: (_ fallbackToWindowPointer: Bool) -> Spot?
    ) -> ReconcileOutcome {
        let pendingChoice = userChosenThing
        let shouldArmOnNil = armWhenSpotWasNil || needsPostChangeCheck

        // Fast zero-cost path when the pointer is elsewhere and no nil-spot check is required.
        if lastSpot == nil && !shouldArmOnNil {
            return .unchanged
        }

        guard let after = resolveSpot(shouldArmOnNil) else {
            if fromLayout && !isLayoutPending {
                needsPostChangeCheck = false
            }
            return .unchanged
        }

        guard let before = lastSpot else {
            if shouldArmOnNil && after.isInside && after.thing != nil {
                lastSpot = after
                lastPointerWindowPoint = after.windowPoint
                needsPostChangeCheck = false
                userChosenThing = nil
                armGuard(at: after)
                return .armedGuard
            } else if shouldArmOnNil && !fromLayout && isLayoutPending {
                // Wait for layout() to finish placing the surface before recording a nil-spot fallback.
                return .unchanged
            } else {
                lastSpot = after
                if fromLayout && !isLayoutPending {
                    needsPostChangeCheck = false
                }
                return .unchanged
            }
        }

        needsPostChangeCheck = false

        if before.hasSameContent(as: after) {
            lastSpot = after
            return .unchanged
        }

        guard before.isInside || after.isInside else {
            lastSpot = after
            userChosenThing = nil
            return .unchanged
        }

        if !after.isInside || (containerFrameChanged && !shouldArmOnNil) {
            lastSpot = after
            userChosenThing = nil
            return .clearHover
        }

        if let isExemptChange, isExemptChange(before, after, pendingChoice) {
            lastSpot = after
            if before.place != after.place {
                userChosenThing = nil
            }
            return .unchanged
        }

        lastSpot = after
        lastPointerWindowPoint = after.windowPoint
        userChosenThing = nil
        needsPostChangeCheck = false
        armGuard(at: after)
        return .armedGuard
    }

    // MARK: - Press Lifecycle (mouseDown -> mouseDragged -> mouseUp)

    /// Reconciles first-click-without-movement state at `mouseDown` before deciding whether a control press counts.
    @discardableResult
    public func prepareForPress(at spot: Spot) -> ReconcileOutcome {
        if needsPostChangeCheck && lastSpot == nil {
            lastPointerWindowPoint = spot.windowPoint
            return reconcileAfterContentChange(armWhenSpotWasNil: true) { _ in spot }
        }
        needsPostChangeCheck = false
        lastPointerWindowPoint = spot.windowPoint
        lastSpot = spot
        return .unchanged
    }

    /// Attempts to start a tracked press on an enabled control at `spot`.
    /// Returns `false` (and marks the press swallowed) if guarded or if `spot` names no enabled control.
    @discardableResult
    public func beginPress(at spot: Spot, action: Action, resetsClickChain: Bool = true) -> Bool {
        activePress = nil
        swallowedPress = false
        if resetsClickChain {
            lastBodyClickThing = nil
        }

        guard !isGuarded(at: spot),
              spot.isInside,
              let thing = spot.thing,
              let control = spot.control else {
            swallowedPress = true
            return false
        }

        activePress = ActivePress(
            thing: thing,
            control: control,
            action: action,
            pressPointInWindow: spot.windowPoint,
            initialPlace: spot.place,
            isInside: true,
            isInvalidated: false
        )
        lastPointerWindowPoint = spot.windowPoint
        lastSpot = spot
        needsPostChangeCheck = false
        return true
    }

    /// Marks the current press (for example on a disabled control) as swallowed until `mouseUp`.
    public func swallowPress() {
        activePress = nil
        swallowedPress = true
        lastBodyClickThing = nil
    }

    /// Re-validates any in-flight press against live content/layout.
    /// Returns `true` when the visual pressed state changed (caller should redraw).
    @discardableResult
    public func validatePress(isStillValid: (ActivePress) -> Bool) -> Bool {
        guard var press = activePress, !press.isInvalidated else { return false }
        guard !isStillValid(press) else { return false }
        let wasShownPressed = press.isInside
        press.isInvalidated = true
        press.isInside = false
        activePress = press
        return wasShownPressed
    }

    /// Updates pull-away / pull-back state during `mouseDragged`.
    /// Returns `true` when the visual pressed state changed (caller should redraw).
    @discardableResult
    public func dragPress(isOverPressedControl: Bool) -> Bool {
        guard !swallowedPress,
              var press = activePress,
              !press.isInvalidated,
              press.isInside != isOverPressedControl else {
            return false
        }
        press.isInside = isOverPressedControl
        activePress = press
        return true
    }

    /// Finishes the press at `mouseUp` and returns the remembered `Action` only if unswallowed, still valid,
    /// unguarded, exposed, and still matching the pressed `(thing, control, action)`.
    public func endPress(
        at spot: Spot? = nil,
        isExposed: Bool,
        matchesPress: (ActivePress) -> Bool
    ) -> Action? {
        if swallowedPress {
            swallowedPress = false
            activePress = nil
            return nil
        }
        let press = activePress
        activePress = nil
        let stillGuarded = spot.map { isGuarded(at: $0) } ?? isGuarded
        guard let press,
              !press.isInvalidated,
              !stillGuarded,
              isExposed,
              matchesPress(press) else {
            return nil
        }
        return press.action
    }

    /// Cancels any active or swallowed press immediately.
    public func cancelPress() {
        activePress = nil
        swallowedPress = false
    }

    // MARK: - Multi-Click Identity Guard

    /// Returns `rawClickCount` only when a repeated click lands on the same `thing` as the prior click; otherwise `1`.
    public func effectiveClickCount(_ rawClickCount: Int, on thing: Thing?) -> Int {
        let count = (rawClickCount >= 2 && thing != nil && thing == lastBodyClickThing) ? rawClickCount : 1
        lastBodyClickThing = thing
        return count
    }

    /// Resets any pending multi-click chain (for example after clicking a control or losing focus).
    public func resetClickChain() {
        lastBodyClickThing = nil
    }
}

/// Optional pointer-guard gate attached to a child AppKit control (`KeelButton`, `KeelIconButton`, `KeelSwitch`, or link)
/// hosted inside a `KeelPointerGuard`-managed surface (`PLAN.md` A182).
///
/// Only pointer interaction (`mouseEntered`, `mouseDown`, `mouseDragged`, `mouseUp`) consults the gate;
/// keyboard activation and VoiceOver (`accessibilityPerformPress`) bypass it unchanged.
@MainActor
public struct KeelPointerControlGate {
    /// Returns `true` when hover visuals are allowed at `windowPoint`.
    public var allowsHover: @MainActor (_ windowPoint: CGPoint) -> Bool
    /// Called on `mouseDown` at `windowPoint`; returns `true` to track the press, `false` to swallow it.
    public var beginPress: @MainActor (_ windowPoint: CGPoint) -> Bool
    /// Called on `mouseDragged` with whether the pointer is still over the control.
    public var dragPress: @MainActor (_ isInside: Bool) -> Void
    /// Called on `mouseUp` at `windowPoint` with whether release is inside and exposed; returns `true` if the action may run.
    public var endPress: @MainActor (_ windowPoint: CGPoint, _ isInside: Bool, _ isExposed: Bool) -> Bool

    public init(
        allowsHover: @escaping @MainActor (_ windowPoint: CGPoint) -> Bool = { _ in true },
        beginPress: @escaping @MainActor (_ windowPoint: CGPoint) -> Bool,
        dragPress: @escaping @MainActor (_ isInside: Bool) -> Void = { _ in },
        endPress: @escaping @MainActor (_ windowPoint: CGPoint, _ isInside: Bool, _ isExposed: Bool) -> Bool
    ) {
        self.allowsHover = allowsHover
        self.beginPress = beginPress
        self.dragPress = dragPress
        self.endPress = endPress
    }
}

/// Observes a scroll view to distinguish the person's own scrolling (scroll wheel, scroller drag, trackpad live scroll)
/// from programmatic scrolls or content-driven clip pull-back (`PLAN.md` A182).
///
/// Surfaces pass `isUserScrollMechanism && structureMatchesLastSpot` into `KeelPointerGuard.noteScroll(isUserInitiated:resolveSpot:)`.
@MainActor
public final class KeelPointerScrollTracker {
    private var programmaticDepth = 0
    private var programmaticClipDidChange = false
    private var isLiveUserScrolling = false
    private var observers: [NSObjectProtocol] = []

    /// Called when clip bounds change outside `withProgrammaticScroll`.
    public var onScroll: ((_ isUserScrollMechanism: Bool) -> Void)?
    /// Called when a trackpad live scroll finishes so the surface can re-sync hover or reconcile mid-scroll changes.
    public var onLiveScrollEnded: (() -> Void)?

    public init(
        scrollView: NSScrollView,
        onScroll: ((_ isUserScrollMechanism: Bool) -> Void)? = nil,
        onLiveScrollEnded: (() -> Void)? = nil
    ) {
        self.onScroll = onScroll
        self.onLiveScrollEnded = onLiveScrollEnded
        scrollView.contentView.postsBoundsChangedNotifications = true
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleClipBoundsDidChange() }
        })
        observers.append(nc.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: scrollView,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLiveUserScrolling = true }
        })
        observers.append(nc.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification,
            object: scrollView,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isLiveUserScrolling = false
                self?.onLiveScrollEnded?()
            }
        })
    }

    isolated deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    /// True while a real user scroll wheel, scroller drag, or trackpad live scroll is active and no programmatic scroll is running.
    public var isUserScrollMechanismActive: Bool {
        programmaticDepth == 0 && (KeelPointer.isDeliveringUserScroll || isLiveUserScrolling)
    }

    /// Runs a programmatic scroll without firing intermediate clip-change callbacks; if clip bounds moved,
    /// invokes `onScroll(false)` once when the outermost programmatic block finishes (unless `notifyAfter` is `false`).
    public func withProgrammaticScroll(notifyAfter: Bool = true, _ run: () -> Void) {
        let isOutermost = (programmaticDepth == 0)
        if isOutermost { programmaticClipDidChange = false }
        programmaticDepth += 1
        run()
        programmaticDepth = max(0, programmaticDepth - 1)
        if isOutermost && programmaticClipDidChange {
            programmaticClipDidChange = false
            if notifyAfter {
                onScroll?(false)
            }
        }
    }

    private func handleClipBoundsDidChange() {
        if programmaticDepth > 0 {
            programmaticClipDidChange = true
            return
        }
        onScroll?(isUserScrollMechanismActive)
    }
}
