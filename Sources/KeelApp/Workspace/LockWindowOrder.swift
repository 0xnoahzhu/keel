import AppKit
import KeelCore
import KeelUI

/// Remembers what the lock changed on a window's Dock tile so unlocking undoes only what the lock did (`A173`).
@MainActor
fileprivate final class LockedWindowRedaction {
    let originalMiniwindowImage: NSImage?

    init(originalMiniwindowImage: NSImage?) {
        self.originalMiniwindowImage = originalMiniwindowImage
    }
}

/// Thin seam around AppKit window-ordering calls so tests can exercise real `NSWindow` instances
/// without placing any window on screen or changing activation policy (`RULES.md` Rule 15).
@MainActor
final class WindowOrderSystem {
    var canOrderWindows: @MainActor () -> Bool
    var orderedWindowNumbers: @MainActor () -> [Int]
    var windowNumber: @MainActor (NSWindow) -> Int
    var isVisible: @MainActor (NSWindow) -> Bool
    var isMiniaturized: @MainActor (NSWindow) -> Bool
    var isOnActiveSpace: @MainActor (NSWindow) -> Bool
    var isFullScreen: @MainActor (NSWindow) -> Bool
    var isKeyWindow: @MainActor (NSWindow) -> Bool
    var isAppActive: @MainActor () -> Bool
    var visibleScreenFrames: @MainActor () -> [NSRect]
    var homeScreenFrame: @MainActor (NSWindow) -> NSRect
    var orderOut: @MainActor (NSWindow) -> Void
    var order: @MainActor (NSWindow, NSWindow.OrderingMode, Int) -> Void
    var orderFront: @MainActor (NSWindow) -> Void
    var makeKeyAndOrderFront: @MainActor (NSWindow) -> Void
    var deminiaturize: @MainActor (NSWindow) -> Void
    var setFrame: @MainActor (NSWindow, NSRect) -> Void
    var attachChildWindow: @MainActor (_ parent: NSWindow, _ child: NSWindow) -> Void
    var detachChildWindow: @MainActor (_ parent: NSWindow, _ child: NSWindow) -> Void
    var childWindowParent: @MainActor (NSWindow) -> NSWindow?
    var applicationIconImage: @MainActor () -> NSImage?
    var miniwindowTitle: @MainActor (NSWindow) -> String?
    var setMiniwindowTitle: @MainActor (NSWindow, String) -> Void
    var miniwindowImage: @MainActor (NSWindow) -> NSImage?
    var setMiniwindowImage: @MainActor (NSWindow, NSImage?) -> Void
    var flushWindowContent: @MainActor (NSWindow) -> Void
    /// Per-window lock redaction state owned by this window system (weak keys release automatically on window teardown).
    fileprivate let redactedWindows = NSMapTable<NSWindow, LockedWindowRedaction>.weakToStrongObjects()

    init(
        canOrderWindows: @escaping @MainActor () -> Bool,
        orderedWindowNumbers: @escaping @MainActor () -> [Int],
        windowNumber: @escaping @MainActor (NSWindow) -> Int,
        isVisible: @escaping @MainActor (NSWindow) -> Bool,
        isMiniaturized: @escaping @MainActor (NSWindow) -> Bool,
        isOnActiveSpace: @escaping @MainActor (NSWindow) -> Bool,
        isFullScreen: @escaping @MainActor (NSWindow) -> Bool,
        isKeyWindow: @escaping @MainActor (NSWindow) -> Bool,
        isAppActive: @escaping @MainActor () -> Bool,
        visibleScreenFrames: @escaping @MainActor () -> [NSRect],
        homeScreenFrame: @escaping @MainActor (NSWindow) -> NSRect,
        orderOut: @escaping @MainActor (NSWindow) -> Void,
        order: @escaping @MainActor (NSWindow, NSWindow.OrderingMode, Int) -> Void,
        orderFront: @escaping @MainActor (NSWindow) -> Void,
        makeKeyAndOrderFront: @escaping @MainActor (NSWindow) -> Void,
        deminiaturize: @escaping @MainActor (NSWindow) -> Void,
        setFrame: @escaping @MainActor (NSWindow, NSRect) -> Void,
        attachChildWindow: @escaping @MainActor (_ parent: NSWindow, _ child: NSWindow) -> Void,
        detachChildWindow: @escaping @MainActor (_ parent: NSWindow, _ child: NSWindow) -> Void,
        childWindowParent: @escaping @MainActor (NSWindow) -> NSWindow?,
        applicationIconImage: @escaping @MainActor () -> NSImage?,
        miniwindowTitle: @escaping @MainActor (NSWindow) -> String?,
        setMiniwindowTitle: @escaping @MainActor (NSWindow, String) -> Void,
        miniwindowImage: @escaping @MainActor (NSWindow) -> NSImage?,
        setMiniwindowImage: @escaping @MainActor (NSWindow, NSImage?) -> Void,
        flushWindowContent: @escaping @MainActor (NSWindow) -> Void
    ) {
        self.canOrderWindows = canOrderWindows
        self.orderedWindowNumbers = orderedWindowNumbers
        self.windowNumber = windowNumber
        self.isVisible = isVisible
        self.isMiniaturized = isMiniaturized
        self.isOnActiveSpace = isOnActiveSpace
        self.isFullScreen = isFullScreen
        self.isKeyWindow = isKeyWindow
        self.isAppActive = isAppActive
        self.visibleScreenFrames = visibleScreenFrames
        self.homeScreenFrame = homeScreenFrame
        self.orderOut = orderOut
        self.order = order
        self.orderFront = orderFront
        self.makeKeyAndOrderFront = makeKeyAndOrderFront
        self.deminiaturize = deminiaturize
        self.setFrame = setFrame
        self.attachChildWindow = attachChildWindow
        self.detachChildWindow = detachChildWindow
        self.childWindowParent = childWindowParent
        self.applicationIconImage = applicationIconImage
        self.miniwindowTitle = miniwindowTitle
        self.setMiniwindowTitle = setMiniwindowTitle
        self.miniwindowImage = miniwindowImage
        self.setMiniwindowImage = setMiniwindowImage
        self.flushWindowContent = flushWindowContent
    }

    static func live() -> WindowOrderSystem {
        WindowOrderSystem(
            canOrderWindows: { AuxiliaryWindowHost.canPresentWindows() },
            orderedWindowNumbers: {
                var seen = Set<Int>()
                var ordered: [Int] = []
                for num in (NSWindow.windowNumbers(options: .allSpaces) ?? []).map(\.intValue) where num > 0 {
                    if seen.insert(num).inserted { ordered.append(num) }
                }
                for window in NSApp.orderedWindows where window.windowNumber > 0 {
                    if seen.insert(window.windowNumber).inserted { ordered.append(window.windowNumber) }
                }
                return ordered
            },
            windowNumber: { $0.windowNumber },
            isVisible: { $0.isVisible },
            isMiniaturized: { $0.isMiniaturized },
            isOnActiveSpace: { $0.isOnActiveSpace },
            isFullScreen: { $0.styleMask.contains(.fullScreen) },
            isKeyWindow: { $0.isKeyWindow },
            isAppActive: { NSApp.isActive },
            visibleScreenFrames: { NSScreen.screens.map(\.visibleFrame) },
            homeScreenFrame: { $0.screen?.visibleFrame ?? $0.frame },
            orderOut: { $0.orderOut(nil) },
            order: { $0.order($1, relativeTo: $2) },
            orderFront: { $0.orderFront(nil) },
            makeKeyAndOrderFront: { $0.makeKeyAndOrderFront(nil) },
            deminiaturize: { $0.deminiaturize(nil) },
            setFrame: { $0.setFrame($1, display: false) },
            attachChildWindow: { $0.addChildWindow($1, ordered: .above) },
            detachChildWindow: { $0.removeChildWindow($1) },
            childWindowParent: { $0.parent },
            applicationIconImage: { NSApplication.shared.applicationIconImage },
            miniwindowTitle: { $0.miniwindowTitle },
            setMiniwindowTitle: { window, title in
                let safeTitle = LockWindowCoordinator.miniwindowTitle(for: title)
                guard window.miniwindowTitle != safeTitle else { return }
                window.miniwindowTitle = safeTitle
            },
            miniwindowImage: { $0.miniwindowImage },
            setMiniwindowImage: { window, image in
                guard window.miniwindowImage !== image else { return }
                window.miniwindowImage = image
            },
            flushWindowContent: { window in
                guard window.windowNumber > 0,
                      let contentView = window.contentView,
                      contentView.bounds.width > 0,
                      contentView.bounds.height > 0,
                      window.isVisible || window.isMiniaturized else { return }
                contentView.layoutSubtreeIfNeeded()
                window.display()
            }
        )
    }
}

// MARK: - Pure Window-Order Decision Model (A167)

/// Identifies every top-level window whose z-order relative to the main window is preserved across lock/unlock.
enum LockManagedWindowID: Hashable, Sendable {
    case main
    case chart(String)
    case auxiliary(String)
}

/// State of a window at the moment Keel locks, read once before any window is ordered out.
struct LockWindowRecord<ID: Hashable & Sendable>: Equatable, Sendable {
    let id: ID
    let isVisible: Bool
    let isMiniaturized: Bool
    let isOnActiveSpace: Bool
    let isFullScreen: Bool
    let isFloating: Bool
}

/// State of an eligible window when Keel unlocks.
struct UnlockWindowRecord<ID: Hashable & Sendable>: Equatable, Sendable {
    let id: ID
    let isFloating: Bool
    let isFullScreen: Bool
}

/// In-memory snapshot of window stacking at the moment Keel locks (never persisted to disk).
struct LockWindowSnapshot<ID: Hashable & Sendable>: Equatable, Sendable {
    /// Floating (`Keep on Top`) windows that were visible at lock time, front to back.
    let floating: [ID]
    /// Normal-level windows that lay in front of the main window on the main window's Space, front to back.
    let aboveMain: [ID]
    /// Normal-level windows that lay behind the main window, on another Space, or in full screen, front to back.
    let belowMain: [ID]
    /// All non-main windows that were visible and not minimized when Keel locked.
    let hiddenByLock: Set<ID>
}

/// What the lock transition records and hides.
struct LockCaptureResult<ID: Hashable & Sendable>: Equatable, Sendable {
    let snapshot: LockWindowSnapshot<ID>
    /// Non-main windows to order out immediately (never includes minimized or already-hidden windows).
    let toHide: [ID]
}

/// One AppKit ordering instruction produced when restoring windows after unlock (never makes any window key).
enum LockRestoreAction<ID: Hashable & Sendable>: Equatable, Sendable {
    case orderBelow(ID, relativeTo: ID)
    case orderAbove(ID, relativeTo: ID)
    case orderFrontFloating(ID)
    case orderBelowFloating(ID, relativeTo: ID)
    case orderFrontWithoutMainAnchor(ID)
}

/// Pure decision logic for capturing window order on lock and restoring it on unlock.
enum LockWindowOrderPlan {
    /// Captures the stacking order once before any window is taken away.
    static func captureOnLock<ID: Hashable & Sendable>(
        orderedFrontToBack: [ID],
        main: LockWindowRecord<ID>?,
        windows: [LockWindowRecord<ID>]
    ) -> LockCaptureResult<ID> {
        let visibleNonMinimized = windows.filter { $0.isVisible && !$0.isMiniaturized }
        let byId = Dictionary(uniqueKeysWithValues: visibleNonMinimized.map { ($0.id, $0) })
        let orderIndex: [ID: Int] = Dictionary(
            orderedFrontToBack.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Sort visible windows by their measured front-to-back order, preserving input order for any unlisted window.
        let orderedVisible: [LockWindowRecord<ID>] = {
            var seen = Set<ID>()
            var result: [LockWindowRecord<ID>] = []
            for id in orderedFrontToBack {
                if let rec = byId[id], seen.insert(id).inserted {
                    result.append(rec)
                }
            }
            for rec in visibleNonMinimized where seen.insert(rec.id).inserted {
                result.append(rec)
            }
            return result
        }()

        let mainOrderIndex: Int? = {
            guard let main, main.isVisible, !main.isMiniaturized else { return nil }
            return orderIndex[main.id]
        }()

        var floating: [ID] = []
        var aboveMain: [ID] = []
        var belowMainSameSpace: [ID] = []
        var belowMainOtherSpace: [ID] = []

        for rec in orderedVisible {
            if rec.isFloating {
                floating.append(rec.id)
                continue
            }
            if let main,
               let mainIdx = mainOrderIndex,
               let winIdx = orderIndex[rec.id],
               !main.isFullScreen,
               !rec.isFullScreen,
               rec.isOnActiveSpace == main.isOnActiveSpace {
                if winIdx < mainIdx {
                    aboveMain.append(rec.id)
                } else {
                    belowMainSameSpace.append(rec.id)
                }
            } else {
                belowMainOtherSpace.append(rec.id)
            }
        }

        let belowMain = belowMainSameSpace + belowMainOtherSpace
        let toHide = orderedVisible.map(\.id)
        let snapshot = LockWindowSnapshot(
            floating: floating,
            aboveMain: aboveMain,
            belowMain: belowMain,
            hiddenByLock: Set(toHide)
        )
        return LockCaptureResult(snapshot: snapshot, toHide: toHide)
    }

    /// Computes the exact non-activating ordering operations to bring eligible windows back after unlock.
    ///
    /// - Normal windows behind `main` are ordered `.below` `main` (reverse order so the topmost below-main window
    ///   lands directly under `main`).
    /// - Normal windows that lay in front of `main` on `main`'s Space are ordered `.above` `main` (front-to-back,
    ///   so each subsequent window inserts immediately above `main`, keeping all of them below any other app above `main`).
    /// - Floating (`Keep on Top`) windows are ordered at floating level in their captured front-to-back order.
    static func restoreActions<ID: Hashable & Sendable>(
        snapshot: LockWindowSnapshot<ID>?,
        eligible: [UnlockWindowRecord<ID>],
        mainId: ID,
        mainIsVisible: Bool
    ) -> [LockRestoreAction<ID>] {
        guard !eligible.isEmpty else { return [] }
        let eligibleById = Dictionary(uniqueKeysWithValues: eligible.map { ($0.id, $0) })

        // 1. Floating windows (`Keep on Top`), preserving pre-lock order with newly floating ones at the bottom.
        var floating: [ID] = []
        var placedFloating = Set<ID>()
        if let snapshot {
            for id in snapshot.floating + snapshot.aboveMain + snapshot.belowMain {
                if let rec = eligibleById[id], rec.isFloating, placedFloating.insert(id).inserted {
                    floating.append(id)
                }
            }
        }
        for rec in eligible where rec.isFloating && placedFloating.insert(rec.id).inserted {
            floating.append(rec.id)
        }

        // 2. Normal windows that genuinely lay in front of `main` on `main`'s Space before lock.
        var aboveMain: [ID] = []
        var placedNormal = Set<ID>()
        if let snapshot {
            for id in snapshot.aboveMain {
                if let rec = eligibleById[id], !rec.isFloating, !rec.isFullScreen, placedNormal.insert(id).inserted {
                    aboveMain.append(id)
                }
            }
        }

        // 3. All other normal windows (previously behind `main`, off-Space, full-screen, or opened anew while locked).
        var belowMain: [ID] = []
        if let snapshot {
            for id in snapshot.belowMain {
                if let rec = eligibleById[id], !rec.isFloating, placedNormal.insert(id).inserted {
                    belowMain.append(id)
                }
            }
        }
        for rec in eligible where !rec.isFloating && placedNormal.insert(rec.id).inserted {
            belowMain.append(rec.id)
        }

        var actions: [LockRestoreAction<ID>] = []

        if mainIsVisible {
            for id in belowMain.reversed() {
                actions.append(.orderBelow(id, relativeTo: mainId))
            }
            for id in aboveMain {
                actions.append(.orderAbove(id, relativeTo: mainId))
            }
        } else {
            let allNormal = aboveMain + belowMain
            if let top = allNormal.first {
                actions.append(.orderFrontWithoutMainAnchor(top))
                for id in allNormal.dropFirst().reversed() {
                    actions.append(.orderBelow(id, relativeTo: top))
                }
            }
        }

        if let topFloating = floating.first {
            actions.append(.orderFrontFloating(topFloating))
            for id in floating.dropFirst().reversed() {
                actions.append(.orderBelowFloating(id, relativeTo: topFloating))
            }
        }

        return actions
    }

    /// True when `frame` does not intersect any currently connected display's visible frame (e.g. its display was removed).
    static func needsScreenPlacement(frame: NSRect, visibleFrames: [NSRect]) -> Bool {
        guard !visibleFrames.isEmpty else { return false }
        return visibleFrames.allSatisfy { screen in
            let hit = screen.intersection(frame)
            return hit.isNull || hit.width <= 0 || hit.height <= 0
        }
    }
}

// MARK: - Live Coordinator Across Charts, Auxiliary Windows, and Peek

/// Reads window z-order once for all managed windows before the first window is hidden on lock,
/// and restores them once on unlock in their remembered stacking order without taking keyboard focus.
@MainActor
final class LockWindowCoordinator {
    let windowOrder: WindowOrderSystem
    weak var mainWindow: NSWindow?
    weak var chartsPage: ChartsPageViewController?
    weak var auxiliaryHost: AuxiliaryWindowHost?
    var onLockWillHideWindows: (@MainActor () -> Void)?

    /// Active from the moment lock begins until the single unlock restore completes.
    private(set) var isLockedCycleActive = false
    /// Saved strictly in memory for the current lock; cleared on unlock.
    private(set) var savedSnapshot: LockWindowSnapshot<LockManagedWindowID>?
    /// Number of unlock restore cycles executed (for diagnostics/tests).
    private(set) var restoreCount = 0

    init(windowOrder: WindowOrderSystem) {
        self.windowOrder = windowOrder
    }

    func reset() {
        isLockedCycleActive = false
        savedSnapshot = nil
        windowOrder.redactedWindows.removeAllObjects()
    }

    /// Resolves a non-empty Dock tile title (`A173`): an empty or whitespace-only title becomes `"Keel"`.
    static func miniwindowTitle(for rawTitle: String) -> String {
        rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Keel" : rawTitle
    }

    /// Single small function that writes a window's Dock tile title and image through `WindowOrderSystem` (`A173`).
    /// Never writes `nil` or empty text to `miniwindowTitle`, and skips any value that is right already.
    static func writeDockTile(
        of window: NSWindow,
        title rawTitle: String,
        image: NSImage?,
        windowOrder: WindowOrderSystem
    ) {
        let title = miniwindowTitle(for: rawTitle)
        if windowOrder.miniwindowImage(window) !== image {
            windowOrder.setMiniwindowImage(window, image)
        }
        if windowOrder.miniwindowTitle(window) != title {
            windowOrder.setMiniwindowTitle(window, title)
        }
    }

    /// Single source of truth for hiding/showing a managed window's content and redacting/restoring its Dock tile.
    /// Content visibility follows from `isLocked` alone (never from a record); only the Dock tile keeps a record so
    /// unlocking undoes only what the lock did without writing to the tile or flushing un-redacted windows (`A167`, `A173`).
    ///
    /// - Parameters:
    ///   - hidesContentViewWhenLocked: `true` for chart/auxiliary windows (which hide their whole `contentView`
    ///     and show only the ground color); `false` for the main window (which keeps `contentView` visible so its
    ///     opaque `LockScreenCoverView` draws the complete lock screen directly into the backing store).
    ///   - forceFlush: when `true`, flushes the window backing store immediately even if `contentView.isHidden` did not toggle.
    static func applyLockedPrivacy(
        to window: NSWindow,
        isLocked: Bool,
        windowOrder: WindowOrderSystem,
        hidesContentViewWhenLocked: Bool = true,
        forceFlush: Bool = false
    ) {
        let isMiniaturized = windowOrder.isMiniaturized(window)
        if isLocked {
            if windowOrder.redactedWindows.object(forKey: window) == nil {
                windowOrder.redactedWindows.setObject(
                    LockedWindowRedaction(originalMiniwindowImage: windowOrder.miniwindowImage(window)),
                    forKey: window
                )
            }

            let wasVisibleContent = (window.contentView?.isHidden == false)
            if hidesContentViewWhenLocked {
                if let contentView = window.contentView {
                    if !contentView.isHidden {
                        contentView.isHidden = true
                    }
                    if !contentView.isAccessibilityHidden() {
                        contentView.setAccessibilityHidden(true)
                    }
                }
            } else if let contentView = window.contentView {
                if contentView.isHidden {
                    contentView.isHidden = false
                }
                if contentView.isAccessibilityHidden() {
                    contentView.setAccessibilityHidden(false)
                }
            }

            writeDockTile(
                of: window,
                title: "Keel",
                image: windowOrder.applicationIconImage(),
                windowOrder: windowOrder
            )

            // Overwrite a minimized window's cached backing surface at lock time so opening it from the Dock
            // displays only the ground color (chart/auxiliary) or the complete lock screen (main) from frame 1.
            if window.contentView != nil && ((hidesContentViewWhenLocked && wasVisibleContent && isMiniaturized) || forceFlush) {
                windowOrder.flushWindowContent(window)
            }
        } else {
            // Content visibility follows from `isLocked` alone, never from the Dock-tile record.
            let wasHiddenContent = (window.contentView?.isHidden == true)
            if let contentView = window.contentView {
                if contentView.isHidden {
                    contentView.isHidden = false
                }
                if contentView.isAccessibilityHidden() {
                    contentView.setAccessibilityHidden(false)
                }
            }

            // Only the Dock tile keeps a record and undoes only what the lock did:
            // not locked and not in the record -> no write to the tile, no flush.
            guard let redaction = windowOrder.redactedWindows.object(forKey: window) else {
                return
            }
            windowOrder.redactedWindows.removeObject(forKey: window)

            if window.contentView != nil && ((wasHiddenContent && isMiniaturized) || forceFlush) {
                windowOrder.flushWindowContent(window)
            }
            writeDockTile(
                of: window,
                title: window.title,
                image: redaction.originalMiniwindowImage,
                windowOrder: windowOrder
            )
        }
    }

    /// Applies lock privacy and Dock tile state to every managed chart and auxiliary window.
    func syncAllWindowPrivacy(isLocked: Bool) {
        if let chartsPage {
            for ctrl in chartsPage.popOutWindows.values {
                if let win = ctrl.window {
                    Self.applyLockedPrivacy(to: win, isLocked: isLocked, windowOrder: windowOrder)
                }
            }
            if !isLocked {
                for pane in chartsPage.popOutPanes.values {
                    if pane.isHidden { pane.isHidden = false }
                    if pane.isAccessibilityHidden() { pane.setAccessibilityHidden(false) }
                }
            }
        }
        if let auxiliaryHost {
            if isLocked {
                for (_, win) in auxiliaryHost.openWindowEntries {
                    Self.applyLockedPrivacy(to: win, isLocked: true, windowOrder: windowOrder)
                }
            } else {
                for win in auxiliaryHost.windows.values {
                    Self.applyLockedPrivacy(to: win, isLocked: false, windowOrder: windowOrder)
                }
                for card in auxiliaryHost.cards {
                    if card.isHidden { card.isHidden = false }
                    if card.isAccessibilityHidden() { card.setAccessibilityHidden(false) }
                }
            }
        }
    }

    /// Second safety invoked before `NSWindow.deminiaturize(_:)` runs: aligns content visibility with `isLocked`.
    func handleWillDeminiaturize(window: NSWindow, isLocked: Bool) {
        Self.applyLockedPrivacy(to: window, isLocked: isLocked, windowOrder: windowOrder)
    }

    /// Handles a window opened from the Dock while Keel is locked: keeps content hidden, orders the window out,
    /// and ensures it restores behind the main window on unlock. Returns `true` when suppressed by the lock.
    @discardableResult
    func handleDeminiaturizedIfLocked(id: LockManagedWindowID, window: NSWindow, isLocked: Bool) -> Bool {
        guard isLocked else {
            Self.applyLockedPrivacy(to: window, isLocked: false, windowOrder: windowOrder)
            return false
        }
        Self.applyLockedPrivacy(to: window, isLocked: true, windowOrder: windowOrder)
        if let snap = savedSnapshot, snap.aboveMain.contains(id) {
            savedSnapshot = LockWindowSnapshot(
                floating: snap.floating,
                aboveMain: snap.aboveMain.filter { $0 != id },
                belowMain: snap.belowMain + [id],
                hiddenByLock: snap.hiddenByLock.union([id])
            )
        }
        switch id {
        case .main:
            break
        case .chart(let setId):
            chartsPage?.markPopOutWaitingForUnlock(setId)
        case .auxiliary(let auxId):
            auxiliaryHost?.markHiddenByLock(auxId)
        }
        windowOrder.orderOut(window)
        return true
    }

    /// Captures the z-order of all managed windows once and hides every visible non-minimized chart and auxiliary window.
    func handleLockIfNeeded() {
        guard !isLockedCycleActive else { return }
        isLockedCycleActive = true

        var windowsById: [LockManagedWindowID: NSWindow] = [:]
        var records: [LockWindowRecord<LockManagedWindowID>] = []
        var numberToId: [Int: LockManagedWindowID] = [:]

        let mainRecord: LockWindowRecord<LockManagedWindowID>?
        if let main = mainWindow {
            let rec = record(for: main, id: .main)
            mainRecord = rec
            windowsById[.main] = main
            let num = windowOrder.windowNumber(main)
            if num > 0 { numberToId[num] = .main }
        } else {
            mainRecord = nil
        }

        if let chartsPage {
            let orderedSetIds = chartsPage.store.chartsGridState.poppedOutWindows.map(\.setId)
            var seen = Set<String>()
            for setId in orderedSetIds where seen.insert(setId).inserted {
                guard let win = chartsPage.popOutWindows[setId]?.window else { continue }
                let id = LockManagedWindowID.chart(setId)
                windowsById[id] = win
                records.append(record(for: win, id: id))
                let num = windowOrder.windowNumber(win)
                if num > 0 { numberToId[num] = id }
            }
            for (setId, ctrl) in chartsPage.popOutWindows where !seen.contains(setId) {
                guard let win = ctrl.window else { continue }
                let id = LockManagedWindowID.chart(setId)
                windowsById[id] = win
                records.append(record(for: win, id: id))
                let num = windowOrder.windowNumber(win)
                if num > 0 { numberToId[num] = id }
            }
        }

        if let auxiliaryHost {
            for (auxId, win) in auxiliaryHost.openWindowEntries {
                let id = LockManagedWindowID.auxiliary(auxId)
                windowsById[id] = win
                records.append(record(for: win, id: id))
                let num = windowOrder.windowNumber(win)
                if num > 0 { numberToId[num] = id }
            }
        }

        // Read the window list ONCE before any window is ordered out.
        let orderedFrontToBack = windowOrder.orderedWindowNumbers().compactMap { numberToId[$0] }
        let captured = LockWindowOrderPlan.captureOnLock(
            orderedFrontToBack: orderedFrontToBack,
            main: mainRecord,
            windows: records
        )
        savedSnapshot = captured.snapshot

        // Hide content and redact Dock tiles of ALL managed windows (including minimized ones) before hiding or drawing.
        syncAllWindowPrivacy(isLocked: true)

        onLockWillHideWindows?()

        for id in captured.toHide {
            guard let win = windowsById[id] else { continue }
            switch id {
            case .main:
                break
            case .chart(let setId):
                chartsPage?.markPopOutWaitingForUnlock(setId)
            case .auxiliary(let auxId):
                auxiliaryHost?.markHiddenByLock(auxId)
            }
            windowOrder.orderOut(win)
        }

        // In headless mode (`isVisible == false`), open auxiliary windows still clear `shownIds` while locked
        // without calling `orderOut` on miniaturized windows.
        if let auxiliaryHost {
            for (auxId, win) in auxiliaryHost.openWindowEntries where !windowOrder.isMiniaturized(win) {
                if !captured.snapshot.hiddenByLock.contains(.auxiliary(auxId)) {
                    auxiliaryHost.markHiddenByLock(auxId)
                }
            }
        }
    }

    /// Restores all eligible chart and auxiliary windows once when unlocking, keeping their pre-lock z-order.
    func restoreAfterUnlockIfNeeded(isLocked: Bool) {
        guard isLockedCycleActive, !isLocked else { return }
        let snapshot = savedSnapshot
        savedSnapshot = nil
        isLockedCycleActive = false

        // Restore content visibility and Dock tiles for all managed windows (including ones staying minimized)
        // after controllers have refreshed their unlocked content.
        syncAllWindowPrivacy(isLocked: false)

        var windowsById: [LockManagedWindowID: NSWindow] = [:]
        var eligible: [UnlockWindowRecord<LockManagedWindowID>] = []
        var restoredChartIds: [String] = []
        var restoredAuxIds: [String] = []

        if let main = mainWindow {
            windowsById[.main] = main
        }

        if let chartsPage, chartsPage.isMainWindowShown {
            let waiting = chartsPage.waitingPopOuts
            let orderedSetIds = chartsPage.store.chartsGridState.poppedOutWindows.map(\.setId)
            var seen = Set<String>()
            for setId in orderedSetIds where waiting.contains(setId) && seen.insert(setId).inserted {
                guard let win = chartsPage.popOutWindows[setId]?.window,
                      !windowOrder.isMiniaturized(win) else { continue }
                let id = LockManagedWindowID.chart(setId)
                windowsById[id] = win
                eligible.append(UnlockWindowRecord(
                    id: id,
                    isFloating: win.level.rawValue > NSWindow.Level.normal.rawValue,
                    isFullScreen: windowOrder.isFullScreen(win)
                ))
                restoredChartIds.append(setId)
            }
            for setId in waiting.sorted() where !seen.contains(setId) {
                guard let win = chartsPage.popOutWindows[setId]?.window,
                      !windowOrder.isMiniaturized(win) else { continue }
                let id = LockManagedWindowID.chart(setId)
                windowsById[id] = win
                eligible.append(UnlockWindowRecord(
                    id: id,
                    isFloating: win.level.rawValue > NSWindow.Level.normal.rawValue,
                    isFullScreen: windowOrder.isFullScreen(win)
                ))
                restoredChartIds.append(setId)
            }
        }

        if let auxiliaryHost {
            for (auxId, win) in auxiliaryHost.openWindowEntries {
                guard !auxiliaryHost.shownIds.contains(auxId),
                      !windowOrder.isMiniaturized(win) else { continue }
                let id = LockManagedWindowID.auxiliary(auxId)
                windowsById[id] = win
                eligible.append(UnlockWindowRecord(
                    id: id,
                    isFloating: win.level.rawValue > NSWindow.Level.normal.rawValue,
                    isFullScreen: windowOrder.isFullScreen(win)
                ))
                restoredAuxIds.append(auxId)
            }
        }

        if windowOrder.canOrderWindows() {
            let visibleFrames = windowOrder.visibleScreenFrames()
            let homeFrame = mainWindow.map(windowOrder.homeScreenFrame) ?? visibleFrames.first
            if let homeFrame, !visibleFrames.isEmpty {
                for rec in eligible where !rec.isFullScreen {
                    guard let win = windowsById[rec.id] else { continue }
                    if LockWindowOrderPlan.needsScreenPlacement(frame: win.frame, visibleFrames: visibleFrames) {
                        let placed = ChartPopoutWindowController.placement(
                            of: win.frame,
                            visibleFrames: visibleFrames,
                            home: homeFrame
                        )
                        windowOrder.setFrame(win, placed)
                    }
                }
            }

            let mainIsVisible: Bool = {
                guard let main = mainWindow else { return false }
                return windowOrder.isVisible(main) && windowOrder.windowNumber(main) > 0
            }()

            let actions = LockWindowOrderPlan.restoreActions(
                snapshot: snapshot,
                eligible: eligible,
                mainId: .main,
                mainIsVisible: mainIsVisible
            )

            for action in actions {
                switch action {
                case .orderBelow(let id, relativeTo: let anchorId):
                    guard let win = windowsById[id], let anchor = windowsById[anchorId] else { continue }
                    let anchorNum = windowOrder.windowNumber(anchor)
                    if anchorNum > 0 {
                        windowOrder.order(win, .below, anchorNum)
                    } else {
                        windowOrder.orderFront(win)
                    }
                case .orderAbove(let id, relativeTo: let anchorId):
                    guard let win = windowsById[id], let anchor = windowsById[anchorId] else { continue }
                    let anchorNum = windowOrder.windowNumber(anchor)
                    if anchorNum > 0 {
                        windowOrder.order(win, .above, anchorNum)
                    } else {
                        windowOrder.orderFront(win)
                    }
                case .orderFrontFloating(let id):
                    guard let win = windowsById[id] else { continue }
                    windowOrder.orderFront(win)
                case .orderBelowFloating(let id, relativeTo: let anchorId):
                    guard let win = windowsById[id], let anchor = windowsById[anchorId] else { continue }
                    let anchorNum = windowOrder.windowNumber(anchor)
                    if anchorNum > 0 {
                        windowOrder.order(win, .below, anchorNum)
                    } else {
                        windowOrder.orderFront(win)
                    }
                case .orderFrontWithoutMainAnchor(let id):
                    guard let win = windowsById[id] else { continue }
                    windowOrder.orderFront(win)
                }
            }
        }

        restoreCount += 1

        if let chartsPage {
            for setId in restoredChartIds {
                chartsPage.markPopOutRestoredAfterUnlock(setId)
            }
        }
        if let auxiliaryHost {
            for auxId in restoredAuxIds {
                auxiliaryHost.markRestoredAfterUnlock(auxId)
            }
            if let main = mainWindow, windowOrder.isKeyWindow(main) {
                auxiliaryHost.syncKeyboardWithMainWindowAfterUnlock()
            }
        }
    }

    private func record(for window: NSWindow, id: LockManagedWindowID) -> LockWindowRecord<LockManagedWindowID> {
        LockWindowRecord(
            id: id,
            isVisible: windowOrder.isVisible(window),
            isMiniaturized: windowOrder.isMiniaturized(window),
            isOnActiveSpace: windowOrder.isOnActiveSpace(window),
            isFullScreen: windowOrder.isFullScreen(window),
            isFloating: window.level.rawValue > NSWindow.Level.normal.rawValue
        )
    }
}
