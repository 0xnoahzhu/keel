import AppKit
import Darwin
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A147: 14 pt round Liquid Glass close button at 19/19 in 52 pt heads, shared Liquid Glass input/search fields,
/// glass switch/slider knobs and tick/radio controls, and 28 pt unified bars in Portfolio and History.
@Suite("Step A147: round close (19/19), glass search & input fields, glass switches/choices, and 28 pt bars", .serialized)
@MainActor
struct CloseSearchAndBarsA147Tests {
    private static let picturesDir = ".build/pictures-of-mine"

    private static func saveCamera(_ pixels: GlassPixels, name: String) throws {
        let dir = URL(fileURLWithPath: picturesDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try pixels.write(to: dir.appendingPathComponent(name))
    }

    private func containsGlassEffectView(_ root: NSView) -> Bool {
        if root is NSGlassEffectView { return true }
        return root.subviews.contains { containsGlassEffectView($0) }
    }

    private func glassBodies(in root: NSView) -> [KeelGlassBody] {
        var out: [KeelGlassBody] = []
        if let body = root as? KeelGlassBody { out.append(body) }
        for sub in root.subviews { out.append(contentsOf: glassBodies(in: sub)) }
        return out
    }

    private func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = max(0, min(1, c / 255.0))
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: - 1. Round Close Button: Geometry, Distances, Hit Area, Drag Prevention, 3x GlassCamera, Own Windows

    @Test("A147-1a: Round close is 14 pt circle at 19/19 in a 52 pt head across all four panels and every form they take, with exact neighbor gaps and preserved Preview body height",
          arguments: TextSizeChoice.allCases)
    func closeMeasuresAndPositionsAllFourPlaces(textSize: TextSizeChoice) async throws {
        var settings = KeelSettings()
        settings.textSize = textSize
        try await AppUser.opensKeel(settings: settings) { user in
            #expect(KeelPanelCloseButton.discSize == 14)
            #expect(KeelPanelCloseButton.edgeInset == 19)
            #expect(KeelPanelCloseButton.headHeight == 52)
            #expect(KeelPanelCloseButton.hitSize == 28)
            #expect(PeekPanelMetrics.titleBarHeight == 52)
            #expect(PeekPanelMetrics.referenceHeightWithFoot == 596)
            #expect(PeekPanelMetrics.referenceHeightWithoutFoot == 568)
            #expect(PeekHeaderAndTabsView.titleBarHeight == KeelPanelCloseButton.headHeight)

            // 1. Preview: docked (with foot = 596, without foot = 568), floating, narrow (960x600 checked in 1b-narrow);
            //    head 52 -> close at 19/19; kind glyph 8 pt from circle; Open 14 from right centered in 52; body height 336 preserved.
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))

            let peek = user.controller.peekContainerController
            let header = peek.headerAndTabsView
            let peekClose = header.closeButton
            let peekDisc = peekClose.convert(peekClose.discFrame, to: peek.cardView)
            #expect(abs(peekDisc.width - 14.0) <= 0.01 && abs(peekDisc.height - 14.0) <= 0.01)
            #expect(abs(peekClose.bounds.width - 28.0) <= 0.01 && abs(peekClose.bounds.height - 28.0) <= 0.01)
            #expect(!peekClose.mouseDownCanMoveWindow)
            #expect(abs(peekDisc.minX - 19.0) <= 0.01 && abs(peekDisc.minY - 19.0) <= 0.01,
                    "\(textSize) Preview docked close at (\(peekDisc.minX), \(peekDisc.minY))")
            #expect(abs(header.kindGlyphRect.minX - header.closeButtonRect.maxX - 8.0) <= 0.01,
                    "\(textSize) Preview kind glyph gap = \(header.kindGlyphRect.minX - header.closeButtonRect.maxX)")
            #expect(abs(peek.preferredPanelHeight - 596.0) <= 0.01 && abs(peek.cardView.frame.height - 596.0) <= 0.01)
            #expect(abs(peek.middleScrollView.frame.height - CGFloat(PeekPanelMetrics.bodyHeight)) <= 0.5,
                    "Preview body height must stay 336 when window has room")

            let openInCard = header.convert(header.openButtonRect, to: peek.cardView)
            #expect(abs((peek.cardView.bounds.width - openInCard.maxX) - 14.0) <= 0.01,
                    "\(textSize) Preview Open right = \(peek.cardView.bounds.width - openInCard.maxX)")
            #expect(abs(openInCard.midY - 26.0) <= 0.01, "\(textSize) Preview Open midY = \(openInCard.midY)")

            // Preview floating form: still 19/19 in 52 pt head and 596 pt height.
            let titleSpot = Spot.at(peek.view.frame.minX + 180, peek.view.frame.minY + 26)
            try await user.drag(titleSpot, by: CGVector(dx: -80, dy: 40))
            #expect(user.store.overlays.isPeekFloating)
            let floatDisc = peekClose.convert(peekClose.discFrame, to: peek.cardView)
            #expect(abs(floatDisc.minX - 19.0) <= 0.01 && abs(floatDisc.minY - 19.0) <= 0.01,
                    "\(textSize) Preview floating close at (\(floatDisc.minX), \(floatDisc.minY))")
            #expect(abs(peek.cardView.frame.height - 596.0) <= 0.01)
            user.store.dockPeekHome()
            await user.settle()

            // Preview on a symbol kind (Kind 3 AMZN): still 19/19 in 52 pt head and matches expected height for footer presence.
            user.store.setSelection(.symbol("AMZN"))
            await user.settle()
            let expectedSymH: CGFloat = peek.viewModel.footer.isVisible ? 596.0 : 568.0
            #expect(abs(peek.preferredPanelHeight - expectedSymH) <= 0.01)
            let symDisc = peekClose.convert(peekClose.discFrame, to: peek.cardView)
            #expect(abs(symDisc.minX - 19.0) <= 0.01 && abs(symDisc.minY - 19.0) <= 0.01)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekHeaderAndTabsView.self)))

            // 2. Order Window: Buy form, Review, AND Modify form (head 52 -> 19 and 19; title 10 pt from circle)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let orderCtrl = user.controller.orderWindowSheetController
            let orderOverlay = orderCtrl.view
            let orderCardMinX = orderCtrl.leftColumnView.frame.minX
            let orderCardMinY = orderCtrl.leftColumnView.frame.minY - KeelPanelCloseButton.headHeight
            let orderClose = try #require(
                user.sight.views(of: KeelPanelCloseButton.self, in: orderOverlay).first as? KeelPanelCloseButton
            )
            let orderDisc = orderClose.convert(orderClose.discFrame, to: orderOverlay)
            #expect(abs(orderDisc.width - 14.0) <= 0.01 && abs(orderDisc.height - 14.0) <= 0.01)
            #expect(abs((orderDisc.minX - orderCardMinX) - 19.0) <= 0.01)
            #expect(abs((orderDisc.minY - orderCardMinY) - 19.0) <= 0.01)
            #expect(abs((orderCtrl.headerTitleLeadingX - orderDisc.maxX) - 10.0) <= 0.01,
                    "\(textSize) Order title gap = \(orderCtrl.headerTitleLeadingX - orderDisc.maxX)")

            try await user.click("Review\u{2026}")
            #expect(await user.waits { user.store.isOrderReviewOpen })
            await user.settle()
            let reviewDisc = orderClose.convert(orderClose.discFrame, to: orderOverlay)
            #expect(abs((reviewDisc.minX - orderCardMinX) - 19.0) <= 0.01)
            #expect(abs((reviewDisc.minY - orderCardMinY) - 19.0) <= 0.01)
            await user.press(.escape)
            #expect(await user.waits { !user.store.isOrderReviewOpen })
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))

            // Order Window Modify form
            if let working = user.store.liveOpenOrders.first {
                _ = await user.store.openOrderChange(id: working.id)
                await user.settle()
                let modMinX = orderCtrl.leftColumnView.frame.minX
                let modMinY = orderCtrl.leftColumnView.frame.minY - KeelPanelCloseButton.headHeight
                let modDisc = orderClose.convert(orderClose.discFrame, to: orderOverlay)
                #expect(abs((modDisc.minX - modMinX) - 19.0) <= 0.01)
                #expect(abs((modDisc.minY - modMinY) - 19.0) <= 0.01)
                await user.press(.escape)
                await user.settle()
            }

            // 3. Make Card (head 52 -> 19 and 19)
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            #expect(await user.nowSees(.kind(MakeCardSheet.self)))
            let cardSheet = try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
            let cardDisc = cardSheet.body.closeButton.convert(cardSheet.body.closeButton.discFrame, to: cardSheet.body)
            #expect(abs(cardDisc.width - 14.0) <= 0.01 && abs(cardDisc.height - 14.0) <= 0.01)
            #expect(abs(cardDisc.minX - 19.0) <= 0.01 && abs(cardDisc.minY - 19.0) <= 0.01)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))

            // 4. New Alert: normal form AND index refusal form (head 52 -> 19 and 19; title 10 pt from circle)
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let alertBody = user.controller.alertWindowSheetController.bodyView
            let alertClose = alertBody.closeButton
            let alertDisc = alertClose.convert(alertClose.discFrame, to: alertBody)
            #expect(abs(alertDisc.width - 14.0) <= 0.01 && abs(alertDisc.height - 14.0) <= 0.01)
            #expect(abs(alertDisc.minX - 19.0) <= 0.01 && abs(alertDisc.minY - 19.0) <= 0.01,
                    "\(textSize) New Alert close at (\(alertDisc.minX), \(alertDisc.minY))")
            #expect(abs((alertBody.titleLabel.frame.minX - alertDisc.maxX) - 10.0) <= 0.5,
                    "\(textSize) New Alert title gap = \(alertBody.titleLabel.frame.minX - alertDisc.maxX)")
            #expect(alertClose.accessibilityLabel() == user.store.localizer.string("panel.close"))
            #expect(alertClose.accessibilityPerformPress())
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))

            // New Alert index refusal form (SPX)
            user.store.openAlertWindow(.symbol("SPX"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let refusalDisc = alertClose.convert(alertClose.discFrame, to: alertBody)
            #expect(abs(refusalDisc.minX - 19.0) <= 0.01 && abs(refusalDisc.minY - 19.0) <= 0.01)
            #expect(abs((alertBody.titleLabel.frame.minX - refusalDisc.maxX) - 10.0) <= 0.5)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))
        }
    }

    @Test("A147-1b: Click 5 pt outside the 14 pt circle closes and cannot drag; click 9 pt outside does not close")
    func closeHitTarget5PtCloses9PtDoesNotAndNoDrag() async throws {
        try await AppUser.opensKeel { user in
            let root = user.controller.workspaceRootView
            try await user.click(.row("NVDA", in: PortfolioTableView.self))

            // Preview: click 9 pt outside does NOT close; drag from 5 pt outside does NOT float/drag; click 5 pt outside DOES close.
            for (dx, dy) in [(5.0, 0.0), (-5.0, 0.0), (0.0, 5.0), (0.0, -5.0)] as [(CGFloat, CGFloat)] {
                await user.press(.space)
                #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))
                let close = user.controller.peekContainerController.headerAndTabsView.closeButton
                let discInRoot = close.convert(close.discFrame, to: root)

                // 9 pt outside on the right (x = maxX + 9) and below (y = maxY + 9): neither closes.
                try await user.click(.at(discInRoot.maxX + 9.0, discInRoot.midY))
                #expect(user.store.overlays.isPeekOpen, "9 pt right of circle must not close Preview")
                try await user.click(.at(discInRoot.midX, discInRoot.maxY + 9.0))
                #expect(user.store.overlays.isPeekOpen, "9 pt below circle must not close Preview")

                // Drag starting 5 pt outside the circle must NOT start dragging/floating the panel.
                let edgeX = dx > 0 ? discInRoot.maxX + dx : dx < 0 ? discInRoot.minX + dx : discInRoot.midX
                let edgeY = dy > 0 ? discInRoot.maxY + dy : dy < 0 ? discInRoot.minY + dy : discInRoot.midY
                try await user.drag(.at(edgeX, edgeY), by: CGVector(dx: -40, dy: 40))
                #expect(!user.store.overlays.isPeekFloating, "dragging from 5 pt outside close circle must not drag Preview")
                // Re-open if mouseUp fell outside button (expected to stay open since drag moved 40 pt away).
                if !user.store.overlays.isPeekOpen {
                    await user.press(.space)
                    #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))
                }

                // Click 5 pt outside the circle closes Preview.
                try await user.click(.at(edgeX, edgeY))
                #expect(await user.waits { !user.store.overlays.isPeekOpen },
                        "5 pt outside circle (\(dx), \(dy)) must close Preview")
            }

            // Order Window, Make Card, New Alert: 9 pt outside does not close; 5 pt outside closes.
            // Order Window
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let orderClose = try #require(
                user.sight.views(of: KeelPanelCloseButton.self, in: user.controller.orderWindowSheetController.view).first as? KeelPanelCloseButton
            )
            let orderDisc = orderClose.convert(orderClose.discFrame, to: root)
            try await user.click(.at(orderDisc.maxX + 9.0, orderDisc.midY))
            #expect(user.sees("Buy NVDA"))
            try await user.click(.at(orderDisc.maxX + 5.0, orderDisc.midY))
            #expect(await user.nowMisses("Buy NVDA"))

            // Make Card
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            #expect(await user.nowSees(.kind(MakeCardSheet.self)))
            let cardSheet = try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
            let cardDisc = cardSheet.body.closeButton.convert(cardSheet.body.closeButton.discFrame, to: root)
            try await user.click(.at(cardDisc.maxX + 9.0, cardDisc.midY))
            #expect(user.sees(.kind(MakeCardSheet.self)))
            try await user.click(.at(cardDisc.maxX + 5.0, cardDisc.midY))
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))

            // New Alert
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let alertDisc = user.controller.alertWindowSheetController.bodyView.closeButton.convert(
                user.controller.alertWindowSheetController.bodyView.closeButton.discFrame, to: root
            )
            try await user.click(.at(alertDisc.maxX + 9.0, alertDisc.midY))
            #expect(user.sees(.kind(AlertWindowBodyView.self)))
            try await user.click(.at(alertDisc.maxX + 5.0, alertDisc.midY))
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))
        }
    }

    @Test("A147-1c: 14 pt round close renders crisp readable cross and real Liquid Glass at 3x across all surfaces and states",
          arguments: [true, false])
    func closeGlassAt3xCameraAndCrossReadability(dark: Bool) throws {
        let mode = dark ? "dark" : "light"
        let states: [(name: String, theme: KeelTheme, hover: Bool, press: Bool, activeWindow: Bool)] = [
            ("rest", .default, false, false, true),
            ("hover", .default, true, false, true),
            ("press", .default, true, true, true),
            ("reduce-transparency", KeelTheme(reduceTransparency: true), false, false, true),
            ("increase-contrast", KeelTheme(increaseContrast: true), false, false, true),
            ("inactive", KeelTheme(isWindowInactive: true), false, false, false)
        ]

        try GlassStage.withActiveStage {
            for (groundName, useCardGround) in [("panel", false), ("card", true)] {
                let cellW: CGFloat = 56
                let cellH: CGFloat = 56

                var activeShots: [String: GlassPixels] = [:]
                for state in states {
                    let tileSize = NSSize(width: cellW, height: cellH)
                    let tileWin = GlassHiddenWindow(size: tileSize, dark: dark)
                    tileWin.fakedScale = 3
                    tileWin.pretendsActive = state.activeWindow
                    defer { tileWin.finish() }

                    let bg = KeelPaintView(frame: CGRect(origin: .zero, size: tileSize))
                    bg.wantsLayer = true
                    bg.onDraw = { rect in
                        let fill = useCardGround ? state.theme.sunk : state.theme.panel
                        fill.setFill()
                        rect.fill()
                    }
                    tileWin.contentView = bg

                    let button = KeelPanelCloseButton(spokenTitle: "Close this panel", theme: state.theme)
                    button.place(discLeft: (cellW - KeelPanelCloseButton.discSize) * 0.5, midY: cellH * 0.5)
                    bg.addSubview(button)
                    bg.layoutSubtreeIfNeeded()
                    GlassStage.pass(0.25)

                    if state.hover { button.mouseEntered(with: NSEvent()) }
                    if state.press {
                        let down = NSEvent.mouseEvent(
                            with: .leftMouseDown,
                            location: CGPoint(x: cellW * 0.5, y: cellH * 0.5),
                            modifierFlags: [],
                            timestamp: 0,
                            windowNumber: tileWin.windowNumber,
                            context: nil,
                            eventNumber: 1,
                            clickCount: 1,
                            pressure: 1
                        )
                        if let down { button.mouseDown(with: down) }
                    }
                    GlassStage.pass(0.15)

                    let shot = try #require(GlassCamera.photo(bg, scale: 3))
                    try Self.saveCamera(shot, name: "a147-close-\(groundName)-\(state.name)-\(mode).png")
                    activeShots[state.name] = shot

                    // Check cross readability: sample center of cross (midX, midY) vs empty glass wedge inside disc (midX, midY - 4.5).
                    let center = shot.color(atPointX: cellW * 0.5, y: cellH * 0.5)
                    let wedge = shot.color(atPointX: cellW * 0.5, y: cellH * 0.5 - 4.5)
                    let centerLum = relativeLuminance(r: center.r, g: center.g, b: center.b)
                    let wedgeLum = relativeLuminance(r: wedge.r, g: wedge.g, b: wedge.b)
                    let delta = abs(centerLum - wedgeLum)
                    let minDelta = state.activeWindow ? 0.10 : 0.03
                    #expect(delta >= minDelta,
                            "\(mode) \(groundName) \(state.name): cross not clearly readable (centerLum=\(centerLum), wedgeLum=\(wedgeLum), delta=\(delta))")
                }

                // Active glass at rest must visibly differ from Reduce Transparency plain fallback (rim/body/shadow present).
                let restShot = try #require(activeShots["rest"])
                let rtShot = try #require(activeShots["reduce-transparency"])
                let discRect = CGRect(x: (cellW - 22) * 0.5, y: (cellH - 22) * 0.5, width: 22, height: 22)
                let diff = restShot.maxDifference(from: rtShot, in: discRect)
                #expect(diff >= 6.0, "\(mode) \(groundName): 14 pt glass rest must differ from plain Reduce Transparency (diff=\(diff))")

                // Hovered cross is stronger ink than rest cross.
                let hoverShot = try #require(activeShots["hover"])
                let restCenter = restShot.color(atPointX: cellW * 0.5, y: cellH * 0.5)
                let hoverCenter = hoverShot.color(atPointX: cellW * 0.5, y: cellH * 0.5)
                let restCenterLum = relativeLuminance(r: restCenter.r, g: restCenter.g, b: restCenter.b)
                let hoverCenterLum = relativeLuminance(r: hoverCenter.r, g: hoverCenter.g, b: hoverCenter.b)
                if dark {
                    #expect(hoverCenterLum > restCenterLum + 0.05, "\(mode) \(groundName): hover cross should brighten")
                } else {
                    #expect(hoverCenterLum < restCenterLum - 0.03, "\(mode) \(groundName): hover cross should darken")
                }

                // Nothing cut off: top and bottom rim bands of the 14 pt glass circle are both distinctly visible against the ground.
                let groundRef = restShot.color(atPointX: 4, y: 4)
                func bandMaxDelta(yFrom: CGFloat, yTo: CGFloat) -> Double {
                    var best = 0.0
                    var y = yFrom
                    while y <= yTo {
                        let px = restShot.color(atPointX: cellW * 0.5, y: y)
                        best = max(best, abs(px.r - groundRef.r) + abs(px.g - groundRef.g) + abs(px.b - groundRef.b))
                        y += 0.5
                    }
                    return best
                }
                let topDelta = bandMaxDelta(yFrom: cellH * 0.5 - 8.0, yTo: cellH * 0.5 - 5.5)
                let bottomDelta = bandMaxDelta(yFrom: cellH * 0.5 + 5.5, yTo: cellH * 0.5 + 8.0)
                #expect(topDelta >= 6.0 && bottomDelta >= 6.0,
                        "\(mode) \(groundName): 14 pt glass rim should be intact at top and bottom (topDelta=\(topDelta), bottomDelta=\(bottomDelta))")
            }
        }
    }

    @Test("A147-1e: Photograph all four real heads (Preview, Order Window, Make Card, New Alert) at 3x with GlassCamera",
          arguments: [true, false])
    func fourHeadsAt3xGlassCamera(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        // 1. Preview head (520 x 180)
        store.toggleQuickLook()
        let peekCtrl = PeekContainerController(store: store, theme: .default)
        let peekWinSize = CGSize(width: 560, height: 220)
        let peekWin = GlassHiddenWindow(size: peekWinSize, dark: dark)
        peekWin.fakedScale = 3
        defer { peekWin.finish() }
        let peekRoot = KeelPaintView(frame: CGRect(origin: .zero, size: peekWinSize))
        peekRoot.wantsLayer = true
        peekRoot.onDraw = { rect in KeelTheme.default.background.setFill(); rect.fill() }
        peekWin.contentView = peekRoot
        peekCtrl.view.frame = CGRect(x: 20, y: 20, width: PeekContainerController.dockedWidth, height: PeekContainerController.floatingHeight)
        peekRoot.addSubview(peekCtrl.view)
        peekRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)
        let peekShot = try #require(GlassCamera.photo(peekRoot, scale: 3))
        try Self.saveCamera(peekShot, name: "a147-head-preview-\(mode).png")
        store.toggleQuickLook()

        // 2. Order Window head
        store.openOrderTicket(symbol: "NVDA", side: .buy)
        let orderCtrl = OrderWindowSheetController(store: store, theme: .default)
        let orderWinSize = CGSize(width: 1080, height: 120)
        let orderWin = GlassHiddenWindow(size: orderWinSize, dark: dark)
        orderWin.fakedScale = 3
        defer { orderWin.finish() }
        let orderRoot = KeelFlippedView(frame: CGRect(origin: .zero, size: orderWinSize))
        orderRoot.wantsLayer = true
        orderWin.contentView = orderRoot
        orderCtrl.view.frame = CGRect(x: 0, y: 0, width: 1080, height: 720)
        orderRoot.addSubview(orderCtrl.view)
        orderRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)
        let orderShot = try #require(GlassCamera.photo(orderRoot, scale: 3))
        try Self.saveCamera(orderShot, name: "a147-head-order-\(mode).png")
        store.closeOrderWindowParkingDraft()

        // 3. Make Card head
        store.cards.open()
        let cardWinSize = CGSize(width: 820, height: 120)
        let cardWin = GlassHiddenWindow(size: cardWinSize, dark: dark)
        cardWin.fakedScale = 3
        defer { cardWin.finish() }
        let cardRoot = KeelFlippedView(frame: CGRect(origin: .zero, size: cardWinSize))
        cardRoot.wantsLayer = true
        cardWin.contentView = cardRoot
        let cardSheet = MakeCardSheet(store: store, theme: .default)
        cardSheet.frame = CGRect(x: 0, y: 0, width: 820, height: 560)
        cardRoot.addSubview(cardSheet)
        cardRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)
        let cardShot = try #require(GlassCamera.photo(cardRoot, scale: 3))
        try Self.saveCamera(cardShot, name: "a147-head-card-\(mode).png")
        cardSheet.end()

        // 4. New Alert head
        store.openAlertWindow(.symbol("NVDA"))
        let alertCtrl = AlertWindowSheetController(store: store, theme: .default)
        let alertWinSize = CGSize(width: 1200, height: 120)
        let alertWin = GlassHiddenWindow(size: alertWinSize, dark: dark)
        alertWin.fakedScale = 3
        defer { alertWin.finish() }
        let alertRoot = KeelFlippedView(frame: CGRect(origin: .zero, size: alertWinSize))
        alertRoot.wantsLayer = true
        alertWin.contentView = alertRoot
        alertCtrl.view.frame = CGRect(x: 0, y: 0, width: 1200, height: 780)
        alertRoot.addSubview(alertCtrl.view)
        alertRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)
        let alertShot = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertShot, name: "a147-head-alert-\(mode).png")
        alertCtrl.stop()

        await store.shutdown()
    }

    @Test("A147-1d: Own windows (Settings, Keyboard Shortcuts, About, Chart pop-out) use macOS's own unmoved close button and draw none of their own")
    func ownWindowsKeepMacOSCloseButtons() async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let settingsCtrl = SettingsWindowController(store: store, theme: .default)
        let shortcutsCtrl = ShortcutsWindowController(store: store, theme: .default)
        let aboutCtrl = AboutWindowController(store: store, theme: .default)

        let host = AuxiliaryWindowHost(
            store: store,
            mainWindow: nil,
            contents: [
                .init(id: "settings", card: settingsCtrl.card, title: { "Settings" }),
                .init(id: "settings.shortcuts", card: shortcutsCtrl.card, title: { "Keyboard Shortcuts" }),
                .init(id: "settings.about", card: aboutCtrl.card, title: { "About Keel" })
            ]
        )
        defer { host.stop() }

        store.openSettings(pane: .general)
        store.openAuxiliaryWindow("settings.shortcuts")
        store.openAuxiliaryWindow("settings.about")
        host.sync(appearance: NSAppearance(named: .darkAqua))

        for (id, card) in [("settings", settingsCtrl.card), ("settings.shortcuts", shortcutsCtrl.card), ("settings.about", aboutCtrl.card)] {
            #expect(card.isInOwnWindow, "\(id) card must be marked isInOwnWindow so it draws no custom close button")
            let win = try #require(host.windows[id], "\(id) auxiliary NSWindow should exist")
            #expect(win.styleMask.contains(.closable))
            let closeBtn = try #require(win.standardWindowButton(.closeButton), "\(id) must have macOS close button")
            #expect(!closeBtn.isHidden)

            // Compare close button frame against a fresh system window with the same styleMask & content size: Keel never moves it.
            let ref = NSWindow(contentRect: CGRect(origin: .zero, size: card.frame.size), styleMask: win.styleMask, backing: .buffered, defer: true)
            ref.titlebarAppearsTransparent = true
            ref.titleVisibility = .hidden
            let refClose = try #require(ref.standardWindowButton(.closeButton))
            #expect(closeBtn.frame == refClose.frame, "\(id) close button was moved: \(closeBtn.frame) vs \(refClose.frame)")
            #expect(findViews(of: KeelPanelCloseButton.self, in: card as NSView).isEmpty, "\(id) must not contain a KeelPanelCloseButton")
        }

        // Chart pop-out window
        let pane = ChartPopoutContentView(localizer: store.localizer, theme: .default)
        let popout = ChartPopoutWindowController(setId: "mine", pane: pane, frame: NSRect(x: 100, y: 100, width: 640, height: 460))
        let chartWin = try #require(popout.window)
        #expect(chartWin.styleMask.contains(.closable))
        let chartClose = try #require(chartWin.standardWindowButton(.closeButton))
        #expect(!chartClose.isHidden)
        let chartRef = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 460), styleMask: chartWin.styleMask, backing: .buffered, defer: true)
        chartRef.titlebarAppearsTransparent = true
        chartRef.titleVisibility = .hidden
        let chartRefClose = try #require(chartRef.standardWindowButton(.closeButton))
        #expect(chartClose.frame == chartRefClose.frame, "Chart window close button was moved")
        #expect(findViews(of: KeelPanelCloseButton.self, in: pane).isEmpty, "Chart window must not contain a KeelPanelCloseButton")

        await store.shutdown()
    }

    // MARK: - 2. Search Fields: Glass Everywhere Except .panel, Plain Value Fields, Contrast & Focus Ring

    @Test("A147-2a: Every search field stands on real Liquid Glass on every surface it occurs on; .panel has no box of its own; value fields stay plain")
    func searchFieldsOnGlassEverywhere() async throws {
        try await AppUser.opensKeel { user in
            let mainWindow = user.window

            // 1. Main toolbar search field (.toolbar, opens Command Palette -> glass + interactive)
            let tbSearch = user.controller.toolbarController.toolbarView.searchField
            #expect(tbSearch.glassBody?.isPlain == false && containsGlassEffectView(tbSearch))
            #expect(tbSearch.glassBody?.isInteractive == true && tbSearch.onOpenPanel != nil)

            // 2. Command Palette first line (.panel -> NO glass body of its own)
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            let palField = user.controller.commandPalettePopover.panel.field
            #expect(palField.surfaceStyle == .panel)
            #expect(palField.glassBody == nil && !containsGlassEffectView(palField))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))

            // 3. Columns popover ("Find a column" -> now KeelSearchField on glass, height 28, non-interactive)
            try await user.click("Columns\u{2026}")
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            let colPop = user.controller.portfolioPageViewController.columnChooserPopover
            let colSearch = try #require(findViews(of: KeelSearchField.self, in: colPop).first)
            #expect(colSearch.glassBody?.isPlain == false && containsGlassEffectView(colSearch))
            #expect(colSearch.glassBody?.isInteractive == false)
            #expect(abs(colSearch.frame.height - 28.0) <= 0.01)
            await user.type("beta")
            #expect(colSearch.text == "beta")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ColumnChooserPopover.self)))

            // 4. Sidebar "+" add symbol field ("Add to …" -> now KeelSearchField on glass, height 28, non-interactive; Esc & leaving work)
            let listPane = user.controller.sidebarViewController.listPaneView
            let plusBtn = try #require(findViews(of: KeelIconButton.self, in: listPane).first { $0.symbolName == "plus" })
            try await user.click(.view(plusBtn))
            #expect(await user.waits { !findViews(of: KeelSearchField.self, in: listPane).isEmpty })
            let addSearch = try #require(findViews(of: KeelSearchField.self, in: listPane).first)
            #expect(addSearch.glassBody?.isPlain == false && containsGlassEffectView(addSearch))
            #expect(addSearch.glassBody?.isInteractive == false)
            #expect(abs(addSearch.frame.height - 28.0) <= 0.01)
            await user.type("NV")
            #expect(addSearch.text == "NV")
            await user.press(.escape)
            #expect(await user.waits { findViews(of: KeelSearchField.self, in: listPane).isEmpty })

            // Clicking outside leaves and closes the sidebar add search field.
            try await user.click(.view(plusBtn))
            #expect(await user.waits { !findViews(of: KeelSearchField.self, in: listPane).isEmpty })
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            #expect(await user.waits { findViews(of: KeelSearchField.self, in: listPane).isEmpty })

            // 5. History page search field ("Symbol" -> on glass, height 28, non-interactive)
            await user.press("4", .command)
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let historyView = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            #expect(historyView.search.glassBody?.isPlain == false && containsGlassEffectView(historyView.search))
            #expect(historyView.search.glassBody?.isInteractive == false)
            #expect(abs(historyView.search.frame.height - 28.0) <= 0.01)

            // 6. Charts Add Symbol popover search field (on glass, height 28, non-interactive)
            await user.press("3", .command)
            #expect(await user.waits { user.store.navigation.page == .charts })
            _ = await user.store.openChartsAddSymbolPopover()
            await user.settle()
            let chartsPop = user.controller.chartsPageViewController.addPopover
            #expect(chartsPop.searchField.glassBody?.isPlain == false && containsGlassEffectView(chartsPop.searchField))
            #expect(chartsPop.searchField.glassBody?.isInteractive == false)
            #expect(abs(chartsPop.searchField.frame.height - 28.0) <= 0.01)
            await user.press(.escape)

            // 7. Keyboard Shortcuts window search field (on glass, height 28, non-interactive)
            try await user.chooses("Help", "Keyboard Shortcuts")
            let shortcutsWin = try #require(await user.opensWindow("settings.shortcuts"))
            await user.turns(to: shortcutsWin)
            let shortcutsSearch = user.controller.shortcutsWindowController.searchField
            #expect(shortcutsSearch.glassBody?.isPlain == false && containsGlassEffectView(shortcutsSearch))
            #expect(shortcutsSearch.glassBody?.isInteractive == false)
            #expect(abs(shortcutsSearch.frame.height - 28.0) <= 0.01)
            await user.press(.escape)
            await user.turns(to: mainWindow)

            // 8. Settings Symbol Search popover (Market Strip "+")
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            user.controller.settingsWindowController.opensPopoversInWindows(false)
            let strip = try #require(user.controller.settingsWindowController.marketStripReorderView)
            strip.scrollToVisible(strip.bounds)
            await user.settle()
            try await user.click(.view(strip.addButton))
            #expect(await user.nowSees(.kind(SymbolSearchPopoverContentView.self)))
            let symPop = try #require(user.sight.views(of: SymbolSearchPopoverContentView.self).first as? SymbolSearchPopoverContentView)
            #expect(symPop.searchField.glassBody?.isPlain == false && containsGlassEffectView(symPop.searchField))
            #expect(symPop.searchField.glassBody?.isInteractive == false)
            #expect(abs(symPop.searchField.frame.height - 28.0) <= 0.01)
            await user.press(.escape)
            await user.press(.escape)
            await user.turns(to: mainWindow)

            // 9. Every KeelTextField across app surfaces stands on the shared KeelFieldGlassView (live glass, capsule, no press give).
            @MainActor func assertFieldGlass(_ field: KeelTextField, label: String) {
                #expect(!field.isBare, "\(label): field must not be bare")
                #expect(!field.fieldGlass.isHidden, "\(label): fieldGlass must be visible")
                #expect(!field.fieldGlass.glassBody.isPlain && containsGlassEffectView(field.fieldGlass),
                        "\(label): field must stand on live Liquid Glass")
                #expect(field.fieldGlass.cornerRadius == nil, "\(label): single-line field must be capsule")
                #expect(!field.fieldGlass.isInteractive, "\(label): editable field must not give under press")
            }

            // 9a. Alert Window note field
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            assertFieldGlass(user.controller.alertWindowSheetController.bodyView.form.noteField, label: "Alert noteField")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))

            // 9b. Settings (Trading + Connection panes contain KeelTextField inputs)
            for pane in [SettingsPane.trading, .connection] {
                user.store.openSettings(pane: pane)
                let win = try #require(await user.opensWindow("settings"))
                await user.turns(to: win)
                let root = try #require(win.contentView)
                let fields = findViews(of: KeelTextField.self, in: root)
                #expect(!fields.isEmpty, "Settings \(pane) should contain KeelTextField")
                for field in fields { assertFieldGlass(field, label: "Settings.\(pane)") }
            }
            await user.press(.escape)
            await user.turns(to: mainWindow)

            // 9c. What If move field
            await user.press("1", .command)
            await user.settle()
            try await user.chooses("Trade", "What-If\u{2026}")
            #expect(await user.nowSees(.kind(WhatIfStressView.self)))
            let whatIfFields = findViews(of: KeelTextField.self, in: user.controller.portfolioPageViewController.whatIfStressView)
            #expect(!whatIfFields.isEmpty)
            for field in whatIfFields { assertFieldGlass(field, label: "WhatIf.moveField") }
            try await user.chooses("Trade", "What-If\u{2026}")

            // 9d. Modify Order popover (price + quantity)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            if let working = user.store.liveOpenOrders.first {
                _ = user.store.openModifyOrderPopover(orderId: working.id, anchor: OverlayAnchorRect(x: 400, y: 200, width: 60, height: 24))
                #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
                let mod = user.controller.portfolioPageViewController.modifyOrderPopover
                if !mod.priceField.isHidden { assertFieldGlass(mod.priceField, label: "Modify.priceField") }
                assertFieldGlass(mod.quantityField, label: "Modify.quantityField")
                await user.press(.escape)
            }
            user.store.selectPortfolioTab(.positions)
            await user.settle()

            // 9e. Order Conditions popover (symbol + price)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            user.controller.orderWindowSheetController.openConditionsEditorPopover()
            await user.settle()
            let condPop = user.controller.orderWindowSheetController.conditionsPopover
            let condFields = findViews(of: KeelTextField.self, in: condPop)
            #expect(condFields.count == 2)
            for field in condFields { assertFieldGlass(field, label: "OrderConditions") }
            await user.press(.escape)
            await user.press(.escape)

            // 9f. Manage Lists sheet rename field & Sidebar title rename field
            user.store.openManageWatchlistsSheet()
            await user.settle()
            if let custom = user.store.watchlists.first(where: { !$0.isAutomatic }) {
                await user.store.beginManageListsRename(listId: custom.id)
                await user.settle()
                if let sheet = user.sight.views(of: ManageListsSheet.self).first {
                    let renameFields = findViews(of: KeelTextField.self, in: sheet)
                    #expect(!renameFields.isEmpty)
                    for field in renameFields { assertFieldGlass(field, label: "ManageLists.renameField") }
                }
            }
            await user.press(.escape)
            await user.press(.escape)

            // 9g. Charts set rename field (must also stand on KeelFieldGlassView, NOT bare)
            await user.press("3", .command)
            await user.settle()
            let tabs = user.controller.chartsPageViewController.setTabs
            if let setId = tabs.tabs.first(where: { $0.kind == .user })?.setId {
                await user.store.beginChartsSetRename(id: setId)
                await user.settle()
                let setRename = try #require(tabs.renameField)
                assertFieldGlass(setRename, label: "ChartsSetTabs.renameField")
                user.store.cancelChartsSetRename()
                await user.settle()
            }
        }
    }

    @Test("A147-2b: Shared KeelFieldGlassView states (rest, weak hover vs interactive hover, unclipped focus ring, 1.5 pt red error ring, disabled, selected row), >= 4.5:1 contrast, and zero churn on keystroke/caret/price tick",
          arguments: [true, false])
    func sharedFieldGlassStatesContrastAndZeroChurn(dark: Bool) throws {
        let mode = dark ? "dark" : "light"
        try GlassStage.withActiveStage {
            let size = NSSize(width: 680, height: 320)
            let win = GlassHiddenWindow(size: size, dark: dark)
            defer { win.finish() }

            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                KeelTheme.default.panel.setFill()
                rect.fill()
                // Selected blue table row strip at bottom
                KeelTheme.default.selectedRowFocused.setFill()
                CGRect(x: 16, y: 248, width: 320, height: 48).fill()
            }
            win.contentView = bg

            let searchEmpty = KeelSearchField(placeholder: "Symbol", surfaceStyle: .content, theme: .default)
            searchEmpty.textSize = 12
            searchEmpty.frame = CGRect(x: 20, y: 20, width: 160, height: 28)

            let textRest = KeelTextField(text: "184.35", placeholder: "Price", size: .medium, alignment: .right, theme: .default)
            textRest.frame = CGRect(x: 20, y: 66, width: 140, height: 24)

            let textFocused = KeelTextField(text: "NVDA", placeholder: "Symbol", size: .medium, alignment: .left, theme: .default)
            textFocused.frame = CGRect(x: 200, y: 20, width: 160, height: 24)

            let textError = KeelTextField(text: "999999", errorText: " ", size: .medium, alignment: .right, theme: .default)
            textError.frame = CGRect(x: 200, y: 66, width: 140, height: 24)

            let textDisabled = KeelTextField(text: "Disabled", size: .medium, isEnabled: false, theme: .default)
            textDisabled.frame = CGRect(x: 380, y: 20, width: 140, height: 24)

            let numField = KeelNumberField(value: 172.50, decimals: 2, increment: 0.05, placeholder: "Price", size: .medium, theme: .default)
            numField.frame = CGRect(x: 380, y: 66, width: 160, height: 24)

            let bareText = KeelTextField(text: "", placeholder: "", size: .medium, theme: .default)
            bareText.frame = CGRect(x: 20, y: 112, width: 140, height: 24)

            let panelTrigger = KeelSearchField(placeholder: "Search", surfaceStyle: .toolbar, theme: .default)
            panelTrigger.onOpenPanel = {}
            panelTrigger.frame = CGRect(x: 200, y: 112, width: 200, height: 36)

            // Multi-line (corner 14) and PIN (corner 11) shapes supported by the same shared KeelFieldGlassView for A148.
            let multiGlass = KeelFieldGlassView(cornerRadius: 14, isInteractive: false, theme: .default)
            multiGlass.frame = CGRect(x: 20, y: 166, width: 180, height: 60)
            let pinGlass = KeelFieldGlassView(cornerRadius: 11, isInteractive: false, theme: .default)
            pinGlass.frame = CGRect(x: 220, y: 166, width: 42, height: 48)

            // Selected-row frosted field on blue row
            let rowField = KeelTextField(text: "600", placeholder: "Qty", size: .small, alignment: .right, theme: .default)
            rowField.isOnSelectedRow = true
            rowField.frame = CGRect(x: 30, y: 262, width: 110, height: 20)
            let rowBare = KeelTextField(text: "", placeholder: "", size: .small, theme: .default)
            rowBare.isOnSelectedRow = true
            rowBare.frame = CGRect(x: 160, y: 262, width: 110, height: 20)

            let all: [NSView] = [
                searchEmpty, textRest, textFocused, textError, textDisabled,
                numField, bareText, panelTrigger, multiGlass, pinGlass, rowField, rowBare
            ]
            for v in all { bg.addSubview(v) }
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.35)

            // Structural checks on shared body
            #expect(!textRest.fieldGlass.glassBody.isPlain && containsGlassEffectView(textRest.fieldGlass))
            #expect(!numField.fieldGlass.glassBody.isPlain && containsGlassEffectView(numField.fieldGlass))
            #expect(textDisabled.fieldGlass.glassBody.isPlain && !containsGlassEffectView(textDisabled.fieldGlass))
            #expect(!textRest.fieldGlass.isInteractive && !numField.fieldGlass.isInteractive)
            #expect(searchEmpty.fieldGlass?.isInteractive == false && panelTrigger.fieldGlass?.isInteractive == true)
            #expect(multiGlass.cornerRadius == 14 && pinGlass.cornerRadius == 11)

            // Hover check: editable fields get weak hover light (0.5 strength, no press give); launcher gets full glow (1.0); disabled gets 0.
            let beforeHover = try #require(GlassCamera.photo(bg, scale: 2))
            textRest.mouseEntered(with: NSEvent())
            searchEmpty.mouseEntered(with: NSEvent())
            textDisabled.mouseEntered(with: NSEvent())
            panelTrigger.mouseEntered(with: NSEvent())
            GlassStage.pass(0.12)
            let afterHover = try #require(GlassCamera.photo(bg, scale: 2))
            #expect(textRest.fieldGlass.hoverGlowStrength == 0.5)
            #expect(searchEmpty.fieldGlass?.hoverGlowStrength == 0.5)
            #expect(panelTrigger.fieldGlass?.hoverGlowStrength == 1.0)
            #expect(textDisabled.fieldGlass.hoverGlowStrength == 0.0)
            let textHoverDiff = beforeHover.maxDifference(from: afterHover, in: textRest.frame)
            let triggerHoverDiff = beforeHover.maxDifference(from: afterHover, in: panelTrigger.frame)
            let disabledHoverDiff = beforeHover.maxDifference(from: afterHover, in: textDisabled.frame)
            #expect(textHoverDiff >= 1.5, "\(mode) editable field should show weak hover light (diff=\(textHoverDiff))")
            #expect(triggerHoverDiff > textHoverDiff, "\(mode) interactive launcher glow (\(triggerHoverDiff)) should exceed weak editable glow (\(textHoverDiff))")
            #expect(disabledHoverDiff < 1.0, "\(mode) disabled field must not glow under pointer (diff=\(disabledHoverDiff))")
            textRest.mouseExited(with: NSEvent())
            searchEmpty.mouseExited(with: NSEvent())
            panelTrigger.mouseExited(with: NSEvent())
            GlassStage.pass(0.1)

            // Focus ring outside all 4 edges of KeelTextField (never clipped)
            let unfocusedShot = try #require(GlassCamera.photo(bg, scale: 2))
            _ = win.makeFirstResponder(textFocused.fieldForKeyboard)
            GlassStage.pass(0.15)
            let focusedShot = try #require(GlassCamera.photo(bg, scale: 2))
            try Self.saveCamera(focusedShot, name: "a147-fields-states-\(mode).png")

            let f = textFocused.frame
            let edges: [(String, CGRect)] = [
                ("top", CGRect(x: f.minX + 20, y: f.minY - 4, width: 40, height: 3)),
                ("bottom", CGRect(x: f.minX + 20, y: f.maxY + 1, width: 40, height: 3)),
                ("left", CGRect(x: f.minX - 4, y: f.midY - 4, width: 3, height: 8)),
                ("right", CGRect(x: f.maxX + 1, y: f.midY - 4, width: 3, height: 8))
            ]
            for (name, rect) in edges {
                let d = unfocusedShot.maxDifference(from: focusedShot, in: rect)
                #expect(d >= 12.0, "\(mode) KeelTextField focus ring missing or clipped on \(name) edge (diff=\(d))")
            }

            // Red error ring visibly drawn along rim of textError (compare rim against clean textRest)
            let errRim = focusedShot.color(atPointX: textError.frame.midX, y: textError.frame.minY + 0.75)
            #expect(errRim.r > errRim.g + 25 && errRim.r > errRim.b + 25,
                    "\(mode) error field rim should be red, got RGB(\(errRim.r), \(errRim.g), \(errRim.b))")

            // Contrast >= 4.5 : 1 for words AND placeholder against real rendered glass backdrop (normal & selected blue row)
            let backdropSample = unfocusedShot.color(atPointX: bareText.frame.midX, y: bareText.frame.midY)
            let bgLum = relativeLuminance(r: backdropSample.r, g: backdropSample.g, b: backdropSample.b)
            let rowSample = unfocusedShot.color(atPointX: rowBare.frame.midX, y: rowBare.frame.midY)
            let rowLum = relativeLuminance(r: rowSample.r, g: rowSample.g, b: rowSample.b)

            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
            var inkLum = 0.0
            var phLum = 0.0
            appearance.performAsCurrentDrawingAppearance {
                let ink = KeelTheme.default.glassInk.usingColorSpace(.sRGB)!
                let ph = KeelTheme.default.glassSecondaryInk.usingColorSpace(.sRGB)!
                inkLum = relativeLuminance(r: ink.redComponent * 255, g: ink.greenComponent * 255, b: ink.blueComponent * 255)
                phLum = relativeLuminance(r: ph.redComponent * 255, g: ph.greenComponent * 255, b: ph.blueComponent * 255)
            }
            #expect(contrastRatio(inkLum, bgLum) >= 4.5, "\(mode) field words contrast \(contrastRatio(inkLum, bgLum)) < 4.5")
            #expect(contrastRatio(phLum, bgLum) >= 4.5, "\(mode) field placeholder contrast \(contrastRatio(phLum, bgLum)) < 4.5")
            #expect(contrastRatio(inkLum, rowLum) >= 4.5, "\(mode) selected-row field words contrast \(contrastRatio(inkLum, rowLum)) < 4.5")
            #expect(contrastRatio(phLum, rowLum) >= 4.5, "\(mode) selected-row field placeholder contrast \(contrastRatio(phLum, rowLum)) < 4.5")

            // Zero glass churn on keystrokes, caret blink, and price/value ticks!
            textFocused.fieldGlass.glassBody.resetActivityCounters()
            numField.fieldGlass.glassBody.resetActivityCounters()
            let searchBody = try #require(searchEmpty.fieldGlass?.glassBody)
            searchEmpty.text = "A"
            bg.layoutSubtreeIfNeeded()
            searchBody.resetActivityCounters()

            // Simulate keystrokes in focused text field + value updates in number field + subsequent letters in search field + caret wait
            if let editor = textFocused.fieldForKeyboard.currentEditor() as? NSTextView {
                editor.insertText("2", replacementRange: editor.selectedRange())
                editor.insertText("5", replacementRange: editor.selectedRange())
            }
            textRest.text = "185.10"
            textRest.text = "185.25"
            numField.value = 172.55
            numField.value = 172.60
            searchEmpty.text = "AA"
            searchEmpty.text = "AAPL"
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)

            #expect(textFocused.fieldGlass.glassBody.layoutCount == 0 && textFocused.fieldGlass.glassBody.moveCount == 0,
                    "\(mode) keystroke/caret churned KeelTextField glass: L=\(textFocused.fieldGlass.glassBody.layoutCount) M=\(textFocused.fieldGlass.glassBody.moveCount)")
            #expect(numField.fieldGlass.glassBody.layoutCount == 0 && numField.fieldGlass.glassBody.moveCount == 0,
                    "\(mode) price tick churned KeelNumberField glass: L=\(numField.fieldGlass.glassBody.layoutCount) M=\(numField.fieldGlass.glassBody.moveCount)")
            #expect(searchBody.layoutCount == 0 && searchBody.moveCount == 0,
                    "\(mode) subsequent keystrokes churned KeelSearchField glass: L=\(searchBody.layoutCount) M=\(searchBody.moveCount)")
        }
    }

    // MARK: - 3. One Row, One Height: Portfolio Bar & History Bar in All States, Languages, Large Text, Narrow Window

    @Test("A147-3a: Portfolio bar keeps every control 28 pt high across Positions, Orders, Filled, Cancelled, and Gallery heads, with bar height 36 when there is room")
    func portfolioBarUnifiedHeightAllStates() async throws {
        try await AppUser.opensKeel { user in
            let page = user.controller.portfolioPageViewController
            let table = page.tableView
            let gallery = page.galleryView
            let tools = try #require(findViews(of: PortfolioPageTools.self, in: page.view).first)

            // 1. Positions tab (List)
            let tabBar = try #require(findViews(of: KeelTabBar.self, in: table).first)
            let filter = try #require(findViews(of: KeelSegmentedControl.self, in: table).first)
            let colsBtn = try #require(findViews(of: KeelButton.self, in: table).first { !$0.isHidden && $0.title.contains("Columns") })
            #expect(abs(tabBar.frame.height - 28.0) <= 0.01)
            #expect(abs(filter.frame.height - 28.0) <= 0.01)
            #expect(abs(colsBtn.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.modes.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.eye.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.frame.height - 36.0) <= 0.01, "bar height stays 36 when there is room")
            #expect(abs(tabBar.frame.minY - filter.frame.minY) <= 0.01 && abs(tabBar.frame.minY - colsBtn.frame.minY) <= 0.01)

            // 2. Orders tab with symbol filter chip + Cancel All...
            user.store.selectPortfolioTab(.orders, symbolFilter: "NVDA")
            await user.settle()
            let chip = try #require(findViews(of: KeelChip.self, in: table).first { !$0.isHidden })
            let cancelAll = try #require(findViews(of: KeelButton.self, in: table).first { !$0.isHidden && $0.role == .destructive })
            #expect(abs(tabBar.frame.height - 28.0) <= 0.01)
            #expect(abs(chip.frame.height - 28.0) <= 0.01)
            #expect(abs(cancelAll.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.modes.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.eye.frame.height - 28.0) <= 0.01)

            // 3. Filled & Cancelled tabs
            for tab in [PortfolioTabId.filled, .cancelled] {
                user.store.selectPortfolioTab(tab)
                await user.settle()
                #expect(abs(tabBar.frame.height - 28.0) <= 0.01)
                #expect(abs(tools.modes.frame.height - 28.0) <= 0.01)
                #expect(abs(tools.eye.frame.height - 28.0) <= 0.01)
            }

            // 4. Gallery heads (Positions & Orders with symbol filter chip)
            user.store.selectPortfolioTab(.positions)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            let galTabs = try #require(findViews(of: KeelTabBar.self, in: gallery).first)
            let galFilter = try #require(findViews(of: KeelSegmentedControl.self, in: gallery).first)
            #expect(abs(galTabs.frame.height - 28.0) <= 0.01)
            #expect(abs(galFilter.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.modes.frame.height - 28.0) <= 0.01)
            #expect(abs(tools.eye.frame.height - 28.0) <= 0.01)
            #expect(abs(galTabs.frame.minY - galFilter.frame.minY) <= 0.01)

            user.store.selectPortfolioTab(.orders, symbolFilter: "NVDA")
            await user.settle()
            let galChip = try #require(findViews(of: KeelChip.self, in: gallery).first { !$0.isHidden })
            #expect(abs(galChip.frame.height - 28.0) <= 0.01)
        }
    }

    @Test("A147-3b: History bar keeps every control 28 pt high across default, Custom two days, multi-account, and marked range, with bar height 44 when there is room")
    func historyBarUnifiedHeightAllStates() async throws {
        try await AppUser.opensKeel { user in
            await user.press("4", .command)
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)

            // Default state: search, periodButton, statementsButton, cardButton, importButton all 28 pt on one row of height 44.
            for view in [page.search, page.periodButton, page.cardButton, page.importButton] as [NSView] {
                #expect(!view.isHidden)
                #expect(abs(view.frame.height - 28.0) <= 0.01, "\(view) height=\(view.frame.height)")
            }
            if !page.statementsButton.isHidden {
                #expect(abs(page.statementsButton.frame.height - 28.0) <= 0.01)
            }
            // Bar stays 44 pt high on one row at default width (controls centered vertically at y = 8).
            #expect(abs(page.search.frame.minY - 8.0) <= 0.01)
            #expect(abs(page.importButton.frame.minY - 8.0) <= 0.01)

            // Custom period -> the two days (28 pt drawn field boxes)
            user.store.tradeHistory.choose(.dates(
                TradeDate(year: 2025, month: 1, day: 2)...TradeDate(year: 2026, month: 12, day: 4)
            ))
            await user.settle()
            #expect(!page.firstDay.isHidden && !page.lastDay.isHidden)
            #expect(abs(page.firstDayRect.height - 28.0) <= 0.01, "firstDay box height=\(page.firstDayRect.height)")
            #expect(abs(page.lastDayRect.height - 28.0) <= 0.01, "lastDay box height=\(page.lastDayRect.height)")

            // Marked piece of time in the curve -> markChip is 28 pt high and stands on real glass.
            user.store.tradeHistory.mark(TradeDate(year: 2025, month: 4, day: 9)...TradeDate(year: 2025, month: 9, day: 14))
            await user.settle()
            #expect(!page.markChip.isHidden)
            #expect(abs(page.markChip.frame.height - 28.0) <= 0.01, "markChip height=\(page.markChip.frame.height)")
            #expect(!page.markChip.glassBody.isPlain && containsGlassEffectView(page.markChip))

            // Multi-account -> accountButton is 28 pt high.
            let extraData = StatementWriter(
                account: "U0000000",
                period: "December 1, 2026 - December 3, 2026",
                generated: "2026-12-04, 06:00:00 EST",
                rows: [
                    StatementWriter.Row(symbol: "MSFT", time: "2026-12-01, 10:15:00", quantity: "10", price: "400", commission: "-1.0")
                ]
            ).data
            #expect(await user.store.tradeHistory.importStatement(extraData))
            user.store.tradeHistory.closeNote()
            await user.settle()
            #expect(!page.accountButton.isHidden)
            #expect(abs(page.accountButton.frame.height - 28.0) <= 0.01, "accountButton height=\(page.accountButton.frame.height)")
        }
    }

    @Test("A147-3c: Portfolio and History bars keep 28 pt height and fold cleanly without overlap in Chinese, Large text, and narrowest window (960x600)",
          arguments: [
            (language: AppLanguageChoice.english, textSize: TextSizeChoice.default, width: 960.0),
            (language: .simplifiedChinese, textSize: .default, width: 1440.0),
            (language: .simplifiedChinese, textSize: .large, width: 960.0),
            (language: .english, textSize: .large, width: 960.0)
          ])
    func barsInChineseLargeTextAndNarrowWindow(
        config: (language: AppLanguageChoice, textSize: TextSizeChoice, width: Double)
    ) async throws {
        var settings = KeelSettings()
        settings.language = config.language
        settings.textSize = config.textSize
        try await AppUser.opensKeel(width: config.width, height: 600, settings: settings) { user in
            let page = user.controller.portfolioPageViewController
            let table = page.tableView
            let gallery = page.galleryView
            let tools = try #require(findViews(of: PortfolioPageTools.self, in: page.view).first)

            // Portfolio List (Positions)
            let listControls: [NSView] = (findViews(of: KeelTabBar.self, in: table) as [NSView])
                + (findViews(of: KeelSegmentedControl.self, in: table) as [NSView])
                + (findViews(of: KeelButton.self, in: table).filter { !$0.isHidden } as [NSView])
            for c in listControls where !c.isHidden {
                #expect(abs(c.frame.height - 28.0) <= 0.01)
                #expect(table.bounds.contains(c.frame), "\(config) portfolio list control out of bounds: \(c.frame)")
            }
            let toolsInTable = table.convert(tools.bounds, from: tools)
            for c in listControls where !c.isHidden {
                #expect(!c.frame.intersects(toolsInTable), "\(config) portfolio control overlaps tools: \(c.frame) vs \(toolsInTable)")
            }
            for i in 0..<listControls.count {
                for j in (i + 1)..<listControls.count where !listControls[i].isHidden && !listControls[j].isHidden {
                    #expect(!listControls[i].frame.intersects(listControls[j].frame),
                            "\(config) portfolio controls overlap: \(listControls[i].frame) vs \(listControls[j].frame)")
                }
            }

            // Portfolio Gallery (Positions)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            let galControls: [NSView] = (findViews(of: KeelTabBar.self, in: gallery) as [NSView])
                + (findViews(of: KeelSegmentedControl.self, in: gallery) as [NSView])
            let toolsInGallery = gallery.convert(tools.bounds, from: tools)
            for c in galControls where !c.isHidden {
                #expect(abs(c.frame.height - 28.0) <= 0.01)
                #expect(gallery.bounds.contains(c.frame), "\(config) gallery control out of bounds: \(c.frame)")
                #expect(!c.frame.intersects(toolsInGallery), "\(config) gallery control overlaps tools: \(c.frame) vs \(toolsInGallery)")
            }
            user.store.setDisplayMode(.list, for: .portfolio)

            // History (with Custom two days + markChip)
            await user.press("4", .command)
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let history = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            user.store.tradeHistory.choose(.dates(
                TradeDate(year: 2025, month: 1, day: 2)...TradeDate(year: 2026, month: 12, day: 4)
            ))
            user.store.tradeHistory.mark(TradeDate(year: 2025, month: 4, day: 9)...TradeDate(year: 2025, month: 9, day: 14))
            await user.settle()

            let histFrames: [(String, CGRect)] = [
                ("search", history.search.frame),
                ("period", history.periodButton.frame),
                ("firstDay", history.firstDayRect),
                ("lastDay", history.lastDayRect),
                ("markChip", history.markChip.frame),
                ("card", history.cardButton.frame),
                ("import", history.importButton.frame)
            ] + (history.statementsButton.isHidden ? [] : [("statements", history.statementsButton.frame)])
            for (name, rect) in histFrames {
                #expect(abs(rect.height - 28.0) <= 0.01, "\(config) History \(name) height=\(rect.height)")
                #expect(history.bounds.contains(rect), "\(config) History \(name) out of bounds: \(rect)")
            }
            for i in 0..<histFrames.count {
                for j in (i + 1)..<histFrames.count {
                    #expect(!histFrames[i].1.intersects(histFrames[j].1),
                            "\(config) History \(histFrames[i].0) \(histFrames[i].1) overlaps \(histFrames[j].0) \(histFrames[j].1)")
                }
            }
        }
    }

    // MARK: - 4. Switches, Sliders, Tick Boxes, and Round Choices (Addendum C)

    @Test("A147-4a: Switch at rest costs zero NSGlassEffectView, on/off differ by track color and knob side (including Increase Contrast), slider keeps zero glass at rest and clear lens while held, 3x GlassCamera",
          arguments: [true, false])
    func switchesSlidersCheckboxesRadiosAt3xCamera(dark: Bool) throws {
        let mode = dark ? "dark" : "light"
        try GlassStage.withActiveStage {
            let size = NSSize(width: 420, height: 260)
            let win = GlassHiddenWindow(size: size, dark: dark)
            win.fakedScale = 3
            defer { win.finish() }

            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                KeelTheme.default.panel.setFill()
                rect.fill()
            }
            win.contentView = bg

            // Row 1: Normal switches (ON & OFF) + Held switch + Increase Contrast switches (ON & OFF)
            let swOn = KeelSwitch(isOn: true, theme: .default)
            swOn.frame = CGRect(x: 20, y: 20, width: 36, height: 20)
            let swOff = KeelSwitch(isOn: false, theme: .default)
            swOff.frame = CGRect(x: 76, y: 20, width: 36, height: 20)

            let hcTheme = KeelTheme(increaseContrast: true)
            let swHcOn = KeelSwitch(isOn: true, theme: hcTheme)
            swHcOn.frame = CGRect(x: 140, y: 20, width: 36, height: 20)
            let swHcOff = KeelSwitch(isOn: false, theme: hcTheme)
            swHcOff.frame = CGRect(x: 196, y: 20, width: 36, height: 20)

            let rtTheme = KeelTheme(reduceTransparency: true)
            let swRtOn = KeelSwitch(isOn: true, theme: rtTheme)
            swRtOn.frame = CGRect(x: 260, y: 20, width: 36, height: 20)
            let swRtOff = KeelSwitch(isOn: false, theme: rtTheme)
            swRtOff.frame = CGRect(x: 316, y: 20, width: 36, height: 20)

            // Row 2: Slider at rest & Slider held
            let sliderRest = KeelSlider(value: -5, minValue: -20, maxValue: 20, theme: .default)
            sliderRest.neutralValue = 0
            sliderRest.frame = CGRect(x: 20, y: 70, width: 170, height: 26)
            let sliderHeld = KeelSlider(value: -5, minValue: -20, maxValue: 20, theme: .default)
            sliderHeld.neutralValue = 0
            sliderHeld.frame = CGRect(x: 210, y: 70, width: 170, height: 26)

            // Row 3: Checkboxes (off, on, mixed, Increase Contrast off/on)
            let chkOff = KeelCheckbox(state: .off, labelText: "Off", theme: .default)
            chkOff.frame = CGRect(x: 20, y: 122, width: 70, height: 20)
            let chkOn = KeelCheckbox(state: .on, labelText: "On", theme: .default)
            chkOn.frame = CGRect(x: 96, y: 122, width: 70, height: 20)
            let chkMix = KeelCheckbox(state: .mixed, labelText: "Mix", theme: .default)
            chkMix.frame = CGRect(x: 172, y: 122, width: 70, height: 20)
            let chkHcOff = KeelCheckbox(state: .off, labelText: "HC", theme: hcTheme)
            chkHcOff.frame = CGRect(x: 254, y: 122, width: 64, height: 20)
            let chkHcOn = KeelCheckbox(state: .on, labelText: "HC", theme: hcTheme)
            chkHcOn.frame = CGRect(x: 326, y: 122, width: 64, height: 20)

            // Row 4: Radio circles (selected, empty, Increase Contrast selected/empty)
            let radioStrip = KeelPaintView(frame: CGRect(x: 20, y: 170, width: 360, height: 32))
            radioStrip.wantsLayer = true
            radioStrip.onDraw = { _ in
                KeelDrawing.drawGlassRadioCircle(in: CGRect(x: 0, y: 8, width: 16, height: 16), isSelected: true, theme: .default)
                KeelDrawing.drawGlassRadioCircle(in: CGRect(x: 32, y: 8, width: 16, height: 16), isSelected: false, theme: .default)
                KeelDrawing.drawGlassRadioCircle(in: CGRect(x: 80, y: 8, width: 16, height: 16), isSelected: true, theme: hcTheme)
                KeelDrawing.drawGlassRadioCircle(in: CGRect(x: 112, y: 8, width: 16, height: 16), isSelected: false, theme: hcTheme)
            }

            let all: [NSView] = [
                swOn, swOff, swHcOn, swHcOff, swRtOn, swRtOff,
                sliderRest, sliderHeld,
                chkOff, chkOn, chkMix, chkHcOff, chkHcOn,
                radioStrip
            ]
            for v in all { bg.addSubview(v) }
            bg.layoutSubtreeIfNeeded()

            // Zero glass views at rest on switches, sliders, checkboxes!
            for v in [swOn, swOff, swHcOn, swHcOff, sliderRest, chkOff, chkOn, chkMix] as [NSView] {
                #expect(!containsGlassEffectView(v), "\(mode) \(type(of: v)) at rest must NOT cost an NSGlassEffectView")
                #expect(glassBodies(in: v).isEmpty)
            }

            // Hold sliderHeld to verify clear lens mounts only while held.
            sliderHeld.setHeldForPreview(true)
            bg.layoutSubtreeIfNeeded()
            #expect(containsGlassEffectView(sliderHeld), "\(mode) held KeelSlider should mount clear glass lens")

            GlassStage.pass(0.3)
            let shot = try #require(GlassCamera.photo(bg, scale: 3))
            try Self.saveCamera(shot, name: "a147-choices-3x-\(mode).png")

            // Verify ON vs OFF differ by BOTH track color (exposed side) AND knob position, in normal AND Increase Contrast!
            for (label, onView, offView) in [("normal", swOn, swOff), ("increase-contrast", swHcOn, swHcOff)] {
                let onRect = onView.frame
                let offRect = offView.frame
                // Left side of ON switch shows exposed blue track; left side of OFF switch shows bright white/milky knob.
                let onLeft = shot.color(atPointX: onRect.minX + 7, y: onRect.midY)
                let offLeft = shot.color(atPointX: offRect.minX + 7, y: offRect.midY)
                // Right side of ON switch shows bright white/milky knob; right side of OFF switch shows exposed neutral track.
                let onRight = shot.color(atPointX: onRect.maxX - 7, y: onRect.midY)
                let offRight = shot.color(atPointX: offRect.maxX - 7, y: offRect.midY)

                // Exposed ON track is distinctly blue (b > r + 30) and differs from exposed OFF track.
                #expect(onLeft.b > onLeft.r + 30, "\(mode) \(label) ON track must be blue accent, got RGB(\(onLeft.r), \(onLeft.g), \(onLeft.b))")
                let trackDiff = abs(onLeft.r - offRight.r) + abs(onLeft.g - offRight.g) + abs(onLeft.b - offRight.b)
                #expect(trackDiff >= 60, "\(mode) \(label) ON track and OFF track must visibly differ (diff=\(trackDiff))")

                // Knob is brighter on right side of ON switch and on left side of OFF switch.
                let onLeftLum = relativeLuminance(r: onLeft.r, g: onLeft.g, b: onLeft.b)
                let onRightLum = relativeLuminance(r: onRight.r, g: onRight.g, b: onRight.b)
                let offLeftLum = relativeLuminance(r: offLeft.r, g: offLeft.g, b: offLeft.b)
                let offRightLum = relativeLuminance(r: offRight.r, g: offRight.g, b: offRight.b)
                #expect(onRightLum > onLeftLum + 0.15, "\(mode) \(label) ON switch knob must be on the right")
                #expect(offLeftLum > offRightLum + 0.15, "\(mode) \(label) OFF switch knob must be on the left")
            }

            // Releasing sliderHeld removes its glass lens so zero glass views remain.
            sliderHeld.setHeldForPreview(false)
            bg.layoutSubtreeIfNeeded()
            #expect(!containsGlassEffectView(sliderHeld), "\(mode) released KeelSlider must remove its glass lens")
        }
    }

    // MARK: - 5. Glass Body Counts & Open/Tick Costs (Settings, Order Window, Portfolio)

    @Test("A147-5: Measure and record glass body counts and open/tick costs on Portfolio, Order Window, and Settings")
    func measureGlassCountsAndTimings() async throws {
        func physicalMemoryMB() -> Double {
            var info = rusage_info_v4()
            let rc = withUnsafeMutablePointer(to: &info) { ptr in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
            }
            return rc == 0 ? Double(info.ri_phys_footprint) / (1024.0 * 1024.0) : 0
        }
        func durationMS(_ d: Duration) -> Double {
            Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
        }
        @MainActor func countGlass(in root: NSView) -> (bodies: Int, liveBodies: Int, effects: Int, fieldGlass: Int) {
            var bodies = 0, liveBodies = 0, effects = 0, fieldGlass = 0
            @MainActor func walk(_ v: NSView) {
                guard !v.isHidden else { return }
                if let b = v as? KeelGlassBody {
                    bodies += 1
                    if !b.isPlain { liveBodies += 1 }
                }
                if v is NSGlassEffectView { effects += 1 }
                if v is KeelFieldGlassView { fieldGlass += 1 }
                for sub in v.subviews { walk(sub) }
            }
            walk(root)
            return (bodies, liveBodies, effects, fieldGlass)
        }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            var lines: [String] = []

            @MainActor func measure(
                _ name: String,
                viewProvider: @MainActor () -> NSView,
                open: @MainActor () async throws -> Void
            ) async throws {
                let tOpen0 = ContinuousClock.now
                try await open()
                await user.settle()
                let view = viewProvider()
                view.wantsLayer = true
                view.layoutSubtreeIfNeeded()
                view.window?.displayIfNeeded()
                CATransaction.flush()
                _ = GlassCamera.photo(view, scale: 2)
                let openMS = durationMS(ContinuousClock.now - tOpen0)
                let c = countGlass(in: view)

                await user.marketMovesOnce()
                view.layoutSubtreeIfNeeded()
                view.window?.displayIfNeeded()
                CATransaction.flush()

                let bodies = glassBodies(in: view).filter { !$0.isHiddenOrHasHiddenAncestor }
                for b in bodies { b.resetActivityCounters() }

                var appTicks: [Double] = []
                var frameTicks: [Double] = []
                for _ in 0..<5 {
                    let t0 = ContinuousClock.now
                    await user.marketMovesOnce()
                    view.layoutSubtreeIfNeeded()
                    view.window?.displayIfNeeded()
                    CATransaction.flush()
                    let t1 = ContinuousClock.now
                    _ = GlassCamera.photo(view, scale: 2)
                    let t2 = ContinuousClock.now
                    appTicks.append(durationMS(t1 - t0))
                    frameTicks.append(durationMS(t2 - t0))
                }
                let churned = bodies.filter { $0.layoutCount > 0 || $0.moveCount > 0 || $0.drawCount > 0 }.map { b in
                    let owner = b.superview.map { String(describing: type(of: $0)) } ?? "nil"
                    return "\(owner)(L=\(b.layoutCount),M=\(b.moveCount),D=\(b.drawCount))"
                }
                let avgApp = appTicks.reduce(0, +) / Double(appTicks.count)
                let avgFrame = frameTicks.reduce(0, +) / Double(frameTicks.count)
                let mem = physicalMemoryMB()
                let line = "A147-BENCH | \(name.padding(toLength: 20, withPad: " ", startingAt: 0)) | bodies=\(c.bodies) (live=\(c.liveBodies), fieldGlass=\(c.fieldGlass)) effects=\(c.effects) | open=\(String(format: "%.1f", openMS))ms | appTick=\(String(format: "%.1f", avgApp))ms | tickFrame=\(String(format: "%.1f", avgFrame))ms | mem=\(String(format: "%.1f", mem))MB | churn=\(churned.isEmpty ? "0" : churned.joined(separator: ","))"
                lines.append(line)
                print(line)
                #expect(churned.isEmpty, "\(name): glass bodies churned on price ticks: \(churned.joined(separator: ", "))")
            }

            let rootView: @MainActor () -> NSView = { user.controller.workspaceRootView }

            // 1. Portfolio with a chosen row
            try await measure("Portfolio+Row", viewProvider: rootView) {
                try await user.chooses("View", "Portfolio")
                try await user.click(.row("NVDA", in: PortfolioTableView.self))
            }

            // 2. Order Window (on Trade page, matching A142)
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            try await measure("OrderWindow", viewProvider: rootView) {
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
            }
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // 3. Settings (General + Connection panes)
            let mainWindow = user.window
            try await measure("Settings-General", viewProvider: {
                user.window.contentView ?? user.controller.settingsWindowController.embeddedCardView
            }) {
                user.store.openSettings(pane: .general)
                let win = try #require(await user.opensWindow("settings"))
                await user.turns(to: win)
            }
            try await measure("Settings-Connection", viewProvider: {
                user.window.contentView ?? user.controller.settingsWindowController.embeddedCardView
            }) {
                user.store.openSettings(pane: .connection)
            }
            await user.press(.escape)
            await user.turns(to: mainWindow)

            let dir = URL(fileURLWithPath: Self.picturesDir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(
                to: dir.appendingPathComponent("a147-bench.txt"),
                atomically: true,
                encoding: .utf8
            )
        }
    }

    private func findViews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var out: [T] = []
        if let v = root as? T { out.append(v) }
        for sub in root.subviews { out.append(contentsOf: findViews(of: type, in: sub)) }
        return out
    }
}
