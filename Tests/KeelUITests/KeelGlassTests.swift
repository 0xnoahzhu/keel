import AppKit
import QuartzCore
import Testing
@testable import KeelUI

@Suite("KeelGlassBody and KeelGlassLens")
@MainActor
struct KeelGlassTests {
    private func makeHiddenWindow() -> NSWindow {
        OffscreenRenderer.prepareHeadlessApplication()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        host.wantsLayer = true
        window.contentView = host
        return window
    }

    private func containsGlassEffectView(_ view: NSView) -> Bool {
        if view is NSGlassEffectView { return true }
        return view.subviews.contains(where: containsGlassEffectView)
    }

    private func firstGlassEffectView(in view: NSView) -> NSGlassEffectView? {
        if let glass = view as? NSGlassEffectView { return glass }
        return view.subviews.lazy.compactMap(firstGlassEffectView).first
    }

    // MARK: - KeelDropWay

    @Test("The way of the drop begins and ends where it should and never leaves its edges")
    func dropWayBoundsAndEndpoints() {
        let cases: [(from: KeelDropWay.Place, to: KeelDropWay.Place, low: CGFloat, high: CGFloat)] = [
            (.init(middle: 40, width: 64), .init(middle: 220, width: 88), 8, 264),
            (.init(middle: 220, width: 88), .init(middle: 40, width: 64), 8, 264),
            (.init(middle: 50, width: 60, height: 1.3), .init(middle: 110, width: 60, height: 1.0), 20, 140),
            (.init(middle: 50, width: 60), .init(middle: 50, width: 60), 20, 80)
        ]

        for entry in cases {
            let drop = KeelDropWay(from: entry.from, to: entry.to, low: entry.low, high: entry.high)
            #expect(drop.place(after: -0.1) == entry.from)
            #expect(drop.place(after: 0) == entry.from)
            #expect(drop.place(after: KeelDropWay.duration) == entry.to)
            #expect(drop.place(after: KeelDropWay.duration + 0.5) == entry.to)

            var sawLift = false
            for step in 1..<100 {
                let t = KeelDropWay.duration * Double(step) / 100.0
                let p = drop.place(after: t)
                #expect(p.middle.isFinite && p.width.isFinite && p.height.isFinite)
                #expect(p.width >= 4)
                #expect(p.height > 0)
                let left = p.middle - p.width * 0.5
                let right = p.middle + p.width * 0.5
                #expect(left >= entry.low - 0.001, "left edge \(left) left low \(entry.low) at t=\(t)")
                #expect(right <= entry.high + 0.001, "right edge \(right) passed high \(entry.high) at t=\(t)")
                if p.height > 1.01 { sawLift = true }
            }
            if entry.from.middle != entry.to.middle {
                #expect(sawLift)
            }
        }

        // Zero-width degenerate input never produces NaN.
        let degenerate = KeelDropWay(from: .init(middle: 20, width: 0), to: .init(middle: 60, width: 0), low: 0, high: 80)
        let mid = degenerate.place(after: 0.15)
        #expect(mid.middle.isFinite && mid.width.isFinite && mid.height.isFinite)
    }

    // MARK: - KeelGlassBody

    @Test("KeelGlassBody is plain in every case its comment names and glass in a window")
    func glassBodyPlainAndGlassStates() throws {
        let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: .default)
        body.frame = CGRect(x: 20, y: 20, width: 120, height: 36)

        // 1. Without a window: plain
        #expect(body.isPlain)
        #expect(!containsGlassEffectView(body))

        // In a window under default theme: real glass
        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)
        host.addSubview(body)
        #expect(!body.isPlain)
        #expect(containsGlassEffectView(body))

        // 2. On glass (popover / menu / alert): real glass stays live (A142)
        body.theme = KeelTheme.default.onGlass
        #expect(!body.isPlain)
        #expect(containsGlassEffectView(body))

        // 3. Reduce Transparency: plain
        body.theme = KeelTheme(reduceTransparency: true)
        #expect(body.isPlain)
        #expect(!containsGlassEffectView(body))

        // 4. Increase Contrast: plain
        body.theme = KeelTheme(increaseContrast: true)
        #expect(body.isPlain)
        #expect(!containsGlassEffectView(body))

        // Back to normal: glass again
        body.theme = .default
        #expect(!body.isPlain)
        #expect(containsGlassEffectView(body))

        // 5. While the control cannot be used: plain
        body.isUsable = false
        #expect(body.isPlain)
        #expect(!containsGlassEffectView(body))
        body.isUsable = true
        #expect(!body.isPlain)
        #expect(containsGlassEffectView(body))

        // 6. During OffscreenRenderer picture capture: plain (and draws onDraw)
        var drewWhilePlain = false
        body.onDraw = { rect in
            if OffscreenRenderer.isRenderingOffscreen {
                drewWhilePlain = body.isPlain && !self.containsGlassEffectView(body)
            }
            KeelDrawing.fillRoundedRect(rect.insetBy(dx: 8, dy: 8), radius: 4, color: .white)
        }
        let bitmap = try OffscreenRenderer.renderBitmap(view: host, size: host.bounds.size, appearance: .darkAqua, scale: 2)
        #expect(drewWhilePlain)
        #expect(OffscreenRenderer.inspect(bitmap: bitmap).distinctQuantizedColors >= 2)

        // After offscreen capture ends, next layout in window restores glass
        body.needsLayout = true
        body.layoutSubtreeIfNeeded()
        #expect(!body.isPlain)
        #expect(containsGlassEffectView(body))

        // Hiding surface leaves content mounted at full size, removes glass, and keeps clicks working.
        body.showsSurface = false
        host.layoutSubtreeIfNeeded()
        #expect(!containsGlassEffectView(body))
        #expect(body.contentView.superview === body)
        #expect(body.contentView.frame == body.bounds)
        body.showsSurface = true
        host.layoutSubtreeIfNeeded()
        #expect(containsGlassEffectView(body))
        #expect(body.contentView.frame == body.bounds)

        // Removed from window: plain again
        body.removeFromSuperview()
        #expect(body.isPlain)
        #expect(!containsGlassEffectView(body))
    }

    @Test("A click in the middle of KeelGlassBody reaches the control that owns it")
    func glassBodyClickReachesControl() throws {
        final class TestControl: NSView {
            let body = KeelGlassBody(cornerRadius: nil, isInteractive: true)
            var downCount = 0
            var upCount = 0

            override init(frame: NSRect) {
                super.init(frame: frame)
                body.frame = bounds
                body.autoresizingMask = [.width, .height]
                addSubview(body)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError() }

            override var isFlipped: Bool { true }
            override func mouseDown(with event: NSEvent) { downCount += 1 }
            override func mouseUp(with event: NSEvent) { upCount += 1 }
        }

        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)
        let control = TestControl(frame: CGRect(x: 40, y: 40, width: 110, height: 36))
        host.addSubview(control)
        host.layoutSubtreeIfNeeded()

        #expect(!control.body.isPlain)
        let midInHost = CGPoint(x: control.frame.midX, y: control.frame.midY)
        let hit = try #require(host.hitTest(midInHost))
        #expect(hit.isDescendant(of: control))
        #expect(hit === control.body.contentView)

        let midInWindow = host.convert(midInHost, to: nil)
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: midInWindow, modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp, location: midInWindow, modifierFlags: [], timestamp: 1.05,
            windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0
        ))
        hit.mouseDown(with: down)
        hit.mouseUp(with: up)
        #expect(control.downCount == 1)
        #expect(control.upCount == 1)
    }

    // MARK: - KeelGlassLens

    @Test("KeelGlassLens is plain when required, removes NSGlassEffectView when plain, and glides or holds with companions")
    func glassLensStatesAndMotion() throws {
        let lens = KeelGlassLens(theme: .default)
        let companion = CALayer()
        lens.companions = [companion]

        // Without window: plain and no NSGlassEffectView in subview hierarchy
        #expect(lens.isPlain)
        #expect(!containsGlassEffectView(lens))

        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)
        host.layer?.addSublayer(companion)
        host.addSubview(lens)

        #expect(!lens.isPlain)
        #expect(containsGlassEffectView(lens))

        // Put sets frame and companion without animation
        lens.put(.init(middle: 40, width: 60), y: 10, height: 24)
        #expect(lens.frame == CGRect(x: 10, y: 10, width: 60, height: 24))
        #expect(companion.frame == lens.frame)
        #expect(lens.layer?.animation(forKey: "keel.drop") == nil)

        // Glide adds matching animation to lens and companion
        lens.glide(to: .init(middle: 160, width: 80), low: 10, high: 200)
        #expect(lens.place == .init(middle: 160, width: 80))
        #expect(lens.frame == CGRect(x: 120, y: 10, width: 80, height: 24))
        #expect(companion.frame == lens.frame)
        #expect(lens.layer?.animation(forKey: "keel.drop") != nil)
        #expect(companion.animation(forKey: "keel.drop") != nil)

        // Hold cancels animation and sets stretched place immediately
        lens.hold(at: .init(middle: 100, width: 70, height: 1.3))
        #expect(lens.layer?.animation(forKey: "keel.drop") == nil)
        #expect(companion.animation(forKey: "keel.drop") == nil)
        #expect(abs(lens.frame.midX - 100) < 0.01)
        #expect(abs(lens.frame.height - 24 * 1.3) < 0.01)

        // Reduce Motion: glide settles immediately with no animation
        lens.theme = KeelTheme(reduceMotion: true)
        lens.glide(to: .init(middle: 40, width: 60), low: 10, high: 200)
        #expect(lens.layer?.animation(forKey: "keel.drop") == nil)
        #expect(lens.frame == CGRect(x: 10, y: 10, width: 60, height: 24))

        // On glass (popover / alert), lens stays live glass (A142); Reduce Transparency and Increase Contrast remove NSGlassEffectView.
        lens.theme = KeelTheme.default.onGlass
        #expect(!lens.isPlain)
        #expect(containsGlassEffectView(lens))
        for theme in [KeelTheme(reduceTransparency: true), KeelTheme(increaseContrast: true)] {
            lens.theme = theme
            #expect(lens.isPlain)
            #expect(!containsGlassEffectView(lens))
        }

        // Hit-testing and accessibility stay transparent
        #expect(lens.hitTest(CGPoint(x: 40, y: 20)) == nil)
        let lensKids = lens.accessibilityChildren() ?? []
        #expect(lensKids.isEmpty)
    }

    // MARK: - KeelButton & KeelIconButton glass property

    @Test("KeelButton and KeelIconButton default to glass by role, allow explicit .none, and handle clicks through glass content")
    func buttonAndIconButtonGlass() throws {
        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)

        var pressedCount = 0
        let primaryDefault = KeelButton(title: "Connect", role: .primary, size: .small) { pressedCount += 1 }
        #expect(primaryDefault.glass == .tinted)
        primaryDefault.frame = CGRect(x: 10, y: 10, width: 80, height: 24)
        host.addSubview(primaryDefault)
        #expect(containsGlassEffectView(primaryDefault))

        let plainNone = KeelButton(title: "In Group", role: .plain, size: .small, glass: .none)
        #expect(plainNone.glass == .none)
        host.addSubview(plainNone)
        #expect(!containsGlassEffectView(plainNone))

        let regularBtn = KeelButton(title: "Columns\u{2026}", role: .standard, size: .small) { pressedCount += 1 }
        regularBtn.frame = CGRect(x: 100, y: 10, width: 90, height: 20)
        host.addSubview(regularBtn)
        host.layoutSubtreeIfNeeded()
        #expect(regularBtn.glass == .regular)
        #expect(containsGlassEffectView(regularBtn))

        // Clicking the middle of a glass button lands on the glass content and reaches the button action.
        let mid = CGPoint(x: regularBtn.frame.midX, y: regularBtn.frame.midY)
        let hit = try #require(host.hitTest(mid))
        #expect(hit.isDescendant(of: regularBtn))
        let midInWin = host.convert(mid, to: nil)
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: midInWin, modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp, location: midInWin, modifierFlags: [], timestamp: 1.05,
            windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0
        ))
        hit.mouseDown(with: down)
        hit.mouseUp(with: up)
        #expect(pressedCount == 1)

        // Disabled glass button turns plain.
        regularBtn.isEnabled = false
        #expect(!containsGlassEffectView(regularBtn))
        regularBtn.isEnabled = true
        #expect(containsGlassEffectView(regularBtn))

        // Tinted glass button and glass icon button default to glass.
        let tintedBtn = KeelButton(title: "Review\u{2026}", role: .primary, size: .medium)
        tintedBtn.frame = CGRect(x: 200, y: 10, width: 90, height: 24)
        host.addSubview(tintedBtn)
        #expect(tintedBtn.glass == .tinted)
        #expect(containsGlassEffectView(tintedBtn))

        let iconBtn = KeelIconButton(symbolName: "eye", accessibilityTitle: "Quick Look", sizeStyle: .compact20)
        #expect(iconBtn.glass == .regular)
        iconBtn.frame = CGRect(x: 10, y: 50, width: 20, height: 20)
        host.addSubview(iconBtn)
        #expect(containsGlassEffectView(iconBtn))
        iconBtn.glass = .none
        #expect(!containsGlassEffectView(iconBtn))
    }

    @Test("Every glass button is a capsule at every size and role")
    func shapeOfTheMainButton() throws {
        let window = makeHiddenWindow()
        let host = try #require(window.contentView)
        window.orderFrontRegardless()
        defer { window.close() }

        func radius(_ title: String, _ role: KeelButtonRole, _ size: KeelControlSize) throws -> CGFloat {
            let button = KeelButton(title: title, role: role, size: size)
            button.frame = CGRect(x: 10, y: 10, width: 90, height: size.height)
            host.addSubview(button)
            defer { button.removeFromSuperview() }
            button.layoutSubtreeIfNeeded()
            return try #require(firstGlassEffectView(in: button)).cornerRadius
        }
        for size in [KeelControlSize.mini, .small, .medium, .largeCapsule, .extraLargeCapsule] {
            #expect(try radius("Review\u{2026}", .primary, size) == size.height * 0.5, "\(size)")
        }
        #expect(try radius("Buy", .buy, .small) == KeelControlSize.small.height * 0.5)
        #expect(try radius("Sell", .sell, .small) == KeelControlSize.small.height * 0.5)
        #expect(try radius("Options", .standard, .small) == KeelControlSize.small.height * 0.5)
        #expect(try radius("Unpin", .plain, .small) == KeelControlSize.small.height * 0.5)
        #expect(try radius("Delete", .destructive, .medium) == KeelControlSize.medium.height * 0.5)
    }

    @Test("KeelGlassCapsuleGroup stands on KeelGlassBody, keeps views across updates, and swings only the bell icon")
    func capsuleGroupGlassAndBellSwing() throws {
        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)

        let group = KeelGlassCapsuleGroup(
            items: [
                KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications", badgeText: "3", badgeIsUrgent: true)
            ],
            theme: .default
        )
        group.frame = CGRect(x: 20, y: 20, width: 36, height: 36)
        host.addSubview(group)
        host.layoutSubtreeIfNeeded()

        #expect(!group.glassBody.isPlain)
        #expect(containsGlassEffectView(group.glassBody))
        let originalIconLayer = try #require(group.iconLayer(for: "bell"))

        // Updating badge count keeps the same underlying button view and icon layer.
        group.items = [
            KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications", badgeText: "4", badgeIsUrgent: true)
        ]
        #expect(group.iconLayer(for: "bell") === originalIconLayer)

        // Swinging the bell turns ONLY the icon layer, never the group or its glass body.
        group.swingItem(id: "bell")
        #expect(originalIconLayer.animation(forKey: "keel.icon.swing") != nil)
        let groupAnims = group.layer?.animationKeys() ?? []
        let bodyAnims = group.glassBody.layer?.animationKeys() ?? []
        #expect(groupAnims.isEmpty)
        #expect(bodyAnims.isEmpty)

        // Reduce Motion suppresses the swing.
        originalIconLayer.removeAllAnimations()
        group.theme = KeelTheme(reduceMotion: true)
        group.swingItem(id: "bell")
        #expect(originalIconLayer.animation(forKey: "keel.icon.swing") == nil)

        // Hiding the glass surface leaves room for a message capsule growing out of the bell.
        group.theme = .default
        group.showsGlassBody = false
        #expect(!containsGlassEffectView(group.glassBody))
        group.showsGlassBody = true
        #expect(containsGlassEffectView(group.glassBody))
    }

    @Test("A single-item KeelGlassCapsuleGroup acts on rim presses and releases inside the capsule, never when released outside")
    func singleItemCapsuleRimClicks() throws {
        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)

        var selected: [String] = []
        let iconGroup = KeelGlassCapsuleGroup(
            items: [KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications")],
            theme: .default
        ) { selected.append($0) }
        iconGroup.frame = CGRect(x: 20, y: 20, width: 36, height: 36)
        host.addSubview(iconGroup)

        let titleGroup = KeelGlassCapsuleGroup(
            items: [KeelGlassCapsuleItem(id: "today", title: "Back to Today", accessibilityLabel: "Back to Today")],
            prominence: .tintedPrimary,
            theme: .default
        ) { selected.append($0) }
        let titleSize = titleGroup.intrinsicContentSize
        titleGroup.frame = CGRect(x: 80, y: 20, width: titleSize.width, height: titleSize.height)
        host.addSubview(titleGroup)
        host.layoutSubtreeIfNeeded()

        func click(in group: KeelGlassCapsuleGroup, from start: CGPoint, to end: CGPoint) throws {
            let startInHost = group.convert(start, to: host)
            let hit = try #require(host.hitTest(startInHost), "expected hit at \(start) in \(group.frame)")
            #expect(hit.isDescendant(of: group))
            let startInWin = group.convert(start, to: nil)
            let endInWin = group.convert(end, to: nil)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: startInWin, modifierFlags: [], timestamp: 10,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            let drag = try #require(NSEvent.mouseEvent(
                with: .leftMouseDragged, location: endInWin, modifierFlags: [], timestamp: 10.02,
                windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1
            ))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: endInWin, modifierFlags: [], timestamp: 10.05,
                windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0
            ))
            hit.mouseDown(with: down)
            hit.mouseDragged(with: drag)
            hit.mouseUp(with: up)
        }

        // All four rims of the 36x36 icon capsule (outside the 28x28 inner button) must act.
        let iconRims = [CGPoint(x: 2, y: 18), CGPoint(x: 34, y: 18), CGPoint(x: 18, y: 2), CGPoint(x: 18, y: 34)]
        for rim in iconRims {
            try click(in: iconGroup, from: rim, to: rim)
        }
        #expect(selected == ["bell", "bell", "bell", "bell"])

        // Center press released on the rim acts; rim press released outside does not act.
        try click(in: iconGroup, from: CGPoint(x: 18, y: 18), to: CGPoint(x: 2, y: 18))
        #expect(selected.count == 5)
        try click(in: iconGroup, from: CGPoint(x: 2, y: 18), to: CGPoint(x: -10, y: 18))
        #expect(selected.count == 5)
        try click(in: iconGroup, from: CGPoint(x: 18, y: 18), to: CGPoint(x: 50, y: 18))
        #expect(selected.count == 5)

        // Title capsule (Back to Today) acts on top/bottom/left/right rims and ignores release outside.
        selected.removeAll()
        let tw = titleGroup.bounds.width
        for rim in [CGPoint(x: 2, y: 18), CGPoint(x: tw - 2, y: 18), CGPoint(x: tw * 0.5, y: 2), CGPoint(x: tw * 0.5, y: 34)] {
            try click(in: titleGroup, from: rim, to: rim)
        }
        #expect(selected == ["today", "today", "today", "today"])
        try click(in: titleGroup, from: CGPoint(x: 2, y: 18), to: CGPoint(x: tw * 0.5, y: -12))
        #expect(selected.count == 4)
    }

    @Test("KeelSearchField uses glass only for toolbar or when usesGlass is set")
    func searchFieldGlassScope() throws {
        let window = makeHiddenWindow()
        defer { window.contentView = nil }
        let host = try #require(window.contentView)

        let toolbarField = KeelSearchField(placeholder: "Search", surfaceStyle: .toolbar)
        let contentField = KeelSearchField(placeholder: "Filter", surfaceStyle: .content)
        let flatField = KeelSearchField(placeholder: "History", surfaceStyle: .flat)
        let panelField = KeelSearchField(placeholder: "Search", surfaceStyle: .panel)

        for (index, field) in [toolbarField, contentField, flatField, panelField].enumerated() {
            field.frame = CGRect(x: 10, y: CGFloat(index) * 30, width: 180, height: 28)
            host.addSubview(field)
        }
        #expect(containsGlassEffectView(toolbarField))
        #expect(!containsGlassEffectView(contentField))
        #expect(!containsGlassEffectView(flatField))
        #expect(!containsGlassEffectView(panelField))

        // Enabling `usesGlass` (as Keyboard Shortcuts does) turns a content search field into glass; Reduce Transparency turns it plain.
        contentField.usesGlass = true
        #expect(containsGlassEffectView(contentField))
        contentField.theme = KeelTheme(reduceTransparency: true)
        #expect(!containsGlassEffectView(contentField))
    }
}
