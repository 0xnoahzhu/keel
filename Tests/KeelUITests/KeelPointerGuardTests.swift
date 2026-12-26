import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelUI

/// Unit tests for the shared `KeelPointerGuard` helper and `KeelPointer.isExposedAt` (`PLAN.md` A172).
@Suite("KeelPointerGuard & KeelPointer.isExposedAt")
@MainActor
struct KeelPointerGuardTests {
    private struct RowPlace: Equatable {
        let topInWindow: CGFloat
        let height: CGFloat
    }

    @Test("0.59s guard swallows press even if released after 0.61s; fresh press at 0.61s acts; repeated changes extend deadline")
    func guardWindowBoundariesAndRepeatedExtension() {
        let clock = TestClock()
        let guardObj = KeelPointerGuard<String, String, KeelPointerNoPlace, String>(clock: clock)
        let pt = CGPoint(x: 120, y: 40)

        let spot1 = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "order-1", control: "cancel", place: .init()
        )
        #expect(guardObj.notePointerMoved(to: spot1))
        #expect(!guardObj.isGuarded)

        // Different order slides under resting pointer at t=0 -> arms 0.6s guard and suppresses hover.
        let spot2 = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "order-2", control: "cancel", place: .init()
        )
        let outcome = guardObj.reconcileAfterContentChange { _ in spot2 }
        #expect(outcome == .armedGuard)
        #expect(guardObj.isGuarded)
        #expect(guardObj.isHoverSuppressed)
        #expect(!guardObj.notePointerMoved(to: spot2), "Resting within 0.5 pt must keep hover suppressed")

        // At 0.40s another order moves in -> deadline extends to 1.00s.
        clock.advance(by: .milliseconds(400))
        let spot3 = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "order-3", control: "cancel", place: .init()
        )
        #expect(guardObj.reconcileAfterContentChange { _ in spot3 } == .armedGuard)

        // Small jitter (+2 pt) on the guarded control stays guarded; moving deliberately to a different control far away acts;
        // returning to the guarded control before 0.6s is still guarded!
        let jitterSpot = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: CGPoint(x: pt.x + 2, y: pt.y), isInside: true, thing: "order-3", control: "cancel", place: .init()
        )
        #expect(guardObj.isGuarded(at: jitterSpot))
        let otherBtnSpot = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: CGPoint(x: pt.x + 100, y: pt.y), isInside: true, thing: "order-3", control: "show-symbol", place: .init()
        )
        #expect(!guardObj.isGuarded(at: otherBtnSpot))
        #expect(guardObj.beginPress(at: otherBtnSpot, action: "show:order-3"))
        #expect(guardObj.endPress(at: otherBtnSpot, isExposed: true, matchesPress: { $0.control == "show-symbol" }) == "show:order-3")
        #expect(guardObj.isGuarded(at: spot3), "Guarded control stays guarded until 0.6s even after clicking another control")

        // At 0.99s (0.59s after second change): press is swallowed even if released at 1.05s!
        clock.advance(by: .milliseconds(590))
        #expect(guardObj.isGuarded)
        #expect(!guardObj.beginPress(at: spot3, action: "cancel:order-3"))
        #expect(guardObj.isSwallowingPress)
        clock.advance(by: .milliseconds(60))
        #expect(!guardObj.isGuarded)
        #expect(guardObj.endPress(isExposed: true, matchesPress: { _ in true }) == nil)
        #expect(!guardObj.isSwallowingPress)

        // Fresh press after 0.61s acts!
        #expect(guardObj.beginPress(at: spot3, action: "cancel:order-3"))
        #expect(guardObj.visuallyPressedControl?.control == "cancel")
        #expect(guardObj.endPress(isExposed: true, matchesPress: { $0.thing == "order-3" && $0.action == "cancel:order-3" }) == "cancel:order-3")
    }

    @Test("Zero-cost early exit when pointer is elsewhere; own surface change never arms")
    func zeroCostWhenPointerElsewhereAndUserSurfaceChange() {
        let clock = TestClock()
        let guardObj = KeelPointerGuard<String, String, KeelPointerNoPlace, String>(clock: clock)

        var resolveCalls = 0
        let outcome = guardObj.reconcileAfterContentChange(armWhenSpotWasNil: false) { _ in
            resolveCalls += 1
            return nil
        }
        #expect(outcome == .unchanged)
        #expect(resolveCalls == 0, "Reconcile must not call resolveSpot when pointer is elsewhere")
        #expect(!guardObj.isGuarded)

        // User changes surface via click on surface -> no waiting!
        let pt = CGPoint(x: 80, y: 20)
        let spotA = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "alert-1", control: "show-symbol", place: .init()
        )
        let spotB = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "symbol-NVDA", control: "buy", place: .init()
        )
        guardObj.notePointerMoved(to: spotA)
        guardObj.noteUserChangedSurface(to: spotB)
        #expect(!guardObj.isGuarded)
        #expect(guardObj.beginPress(at: spotB, action: "buy:NVDA"))
        #expect(guardObj.endPress(isExposed: true, matchesPress: { $0.thing == "symbol-NVDA" }) == "buy:NVDA")
    }

    @Test("Table-style place movement, own-row growth exemption, user vs non-user scroll, nil-spot reveal, and double-click identity")
    func tableSemanticsCarriedBySharedHelper() {
        let clock = TestClock()
        let guardObj = KeelPointerGuard<String, String, RowPlace, String>(clock: clock)
        let pt = CGPoint(x: 200, y: 120)

        // 1. Own-row growth without moving top edge and without new control under pointer is exempted!
        let row1Before = KeelPointerGuard<String, String, RowPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "pos:NVDA", control: nil, place: RowPlace(topInWindow: 300, height: 36)
        )
        let row1Grew = KeelPointerGuard<String, String, RowPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "pos:NVDA", control: nil, place: RowPlace(topInWindow: 300, height: 60)
        )
        guardObj.notePointerMoved(to: row1Before)
        guardObj.noteUserChose("pos:NVDA")
        let ownGrowth = guardObj.reconcileAfterContentChange(isExemptChange: { before, after, chosen in
            before.thing != nil
                && before.thing == after.thing
                && before.thing == chosen
                && before.place?.topInWindow == after.place?.topInWindow
                && (after.control == nil || before.control == after.control)
        }) { _ in row1Grew }
        #expect(ownGrowth == .unchanged)
        #expect(!guardObj.isGuarded)

        // 2. Row sliding UP (topInWindow changed) arms the guard even if same row stays under pointer!
        let row1ShiftedUp = KeelPointerGuard<String, String, RowPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "pos:NVDA", control: "close", place: RowPlace(topInWindow: 276, height: 60)
        )
        guardObj.noteUserChose("pos:NVDA")
        let shifted = guardObj.reconcileAfterContentChange(isExemptChange: { before, after, chosen in
            before.thing == after.thing && before.thing == chosen && before.place?.topInWindow == after.place?.topInWindow
        }) { _ in row1ShiftedUp }
        #expect(shifted == .armedGuard)
        #expect(guardObj.isGuarded)
        clock.advance(by: .milliseconds(650))

        // 3. User-initiated scroll updates spot without arming; non-user scroll arms guard!
        let row2AfterUserScroll = KeelPointerGuard<String, String, RowPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "pos:AAPL", control: nil, place: RowPlace(topInWindow: 276, height: 36)
        )
        #expect(guardObj.noteScroll(isUserInitiated: true) { _ in row2AfterUserScroll } == .unchanged)
        #expect(!guardObj.isGuarded)

        let row3AfterAppScroll = KeelPointerGuard<String, String, RowPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "pos:MSFT", control: "close", place: RowPlace(topInWindow: 276, height: 36)
        )
        #expect(guardObj.noteScroll(isUserInitiated: false) { _ in row3AfterAppScroll } == .armedGuard)
        #expect(guardObj.isGuarded)
        clock.advance(by: .milliseconds(650))

        // 4. Nil-spot reveal followed by first click without movement arms guard!
        guardObj.noteSurfaceRevealed()
        #expect(guardObj.needsPostChangeCheck)
        #expect(guardObj.prepareForPress(at: row3AfterAppScroll) == .armedGuard)
        #expect(guardObj.isGuarded)
        #expect(!guardObj.beginPress(at: row3AfterAppScroll, action: "close:MSFT"))

        // 5. Double-click across two identities counts as single click; focus loss resets click chain!
        #expect(guardObj.effectiveClickCount(1, on: "pos:NVDA") == 1)
        #expect(guardObj.effectiveClickCount(2, on: "pos:NVDA") == 2)
        #expect(guardObj.effectiveClickCount(2, on: "pos:AAPL") == 1)
        guardObj.noteSurfaceLostPointer()
        #expect(guardObj.effectiveClickCount(2, on: "pos:AAPL") == 1)
    }

    @Test("Press pull-away, pull-back, mid-press invalidation, and KeelPointer.isExposedAt with covering view")
    func pressLifecycleAndIsExposedAt() {
        let clock = TestClock()
        let guardObj = KeelPointerGuard<String, String, KeelPointerNoPlace, String>(clock: clock)
        let pt = CGPoint(x: 40, y: 20)
        let spot = KeelPointerGuard<String, String, KeelPointerNoPlace, String>.Spot(
            windowPoint: pt, isInside: true, thing: "o1", control: "cancel", place: .init()
        )
        #expect(guardObj.beginPress(at: spot, action: "cancel:o1"))
        #expect(guardObj.visuallyPressedControl?.control == "cancel")

        // Pull away -> unpressed; pull back -> pressed.
        #expect(guardObj.dragPress(isOverPressedControl: false))
        #expect(guardObj.visuallyPressedControl == nil)
        #expect(guardObj.dragPress(isOverPressedControl: true))
        #expect(guardObj.visuallyPressedControl?.control == "cancel")

        // Mid-press invalidation clears pressed look and prevents action on release.
        #expect(guardObj.validatePress(isStillValid: { _ in false }))
        #expect(guardObj.visuallyPressedControl == nil)
        #expect(guardObj.endPress(isExposed: true, matchesPress: { _ in true }) == nil)

        // KeelPointer.isExposedAt: exposed when uncovered, false when hidden or covered by sibling overlay.
        let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        win.contentView = root
        let target = NSView(frame: CGRect(x: 20, y: 20, width: 80, height: 40))
        let child = NSView(frame: CGRect(x: 10, y: 10, width: 20, height: 20))
        target.addSubview(child)
        root.addSubview(target)

        let insideWinPt = NSPoint(x: 40, y: 40)
        #expect(KeelPointer.isExposedAt(insideWinPt, in: target))

        let cover = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        root.addSubview(cover)
        #expect(!KeelPointer.isExposedAt(insideWinPt, in: target), "Cover view above target must make isExposedAt false")

        cover.removeFromSuperview()
        target.isHidden = true
        #expect(!KeelPointer.isExposedAt(insideWinPt, in: target), "Hidden target must make isExposedAt false")
        win.contentView = nil
    }
}
