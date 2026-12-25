import AppKit
import Metal
import ObjectiveC
import QuartzCore
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A142 ("Every Button Is Glass: the Shared Controls") UI-layer verification tests:
/// default glass roles & capsule geometry, segmented control glass bar + tinted glass thumb,
/// pop-up / pull-down glass capsules in all styles, clickable/removable chip glass vs plain tags/badges,
/// finite bounds under 0x0 and 1x1 layout (coordinator note), focus rings, states, contrast >= 4.5:1,
/// and VoiceOver hygiene.
@Suite("KeelUI A142: Every Button Is Glass", .serialized)
@MainActor
struct GlassAllA142UITests {
    private static let picturesDir = ".build/pictures-of-mine"

    private final class StageWindow: NSWindow {
        var pretendsActive = true
        private var pretendsVisible = true

        init(size: NSSize, dark: Bool) {
            OffscreenRenderer.prepareHeadlessApplication()
            super.init(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            alphaValue = 0
            ignoresMouseEvents = true
            isReleasedWhenClosed = false
            colorSpace = .sRGB
            animationBehavior = .none
            let sel = NSSelectorFromString("_setVisible:")
            if let method = class_getInstanceMethod(NSWindow.self, sel) {
                typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(method_getImplementation(method), to: Fn.self)(self, sel, true)
            }
        }

        func finish() {
            pretendsVisible = false
            let sel = NSSelectorFromString("_setVisible:")
            if let method = class_getInstanceMethod(NSWindow.self, sel) {
                typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(method_getImplementation(method), to: Fn.self)(self, sel, false)
            }
            contentView = nil
        }

        override var canBecomeKey: Bool { pretendsActive }
        override var canBecomeMain: Bool { pretendsActive }
        override var isKeyWindow: Bool { pretendsActive }
        override var isMainWindow: Bool { pretendsActive }
        override var isVisible: Bool { pretendsVisible }
        override var occlusionState: NSWindow.OcclusionState { pretendsVisible ? .visible : [] }
        override var backingScaleFactor: CGFloat { 2 }

        @objc func _hasActiveAppearance() -> Bool { pretendsActive }
        @objc func _hasKeyAppearance() -> Bool { pretendsActive }
        @objc func _hasMainAppearance() -> Bool { pretendsActive }
        @objc func hasKeyAppearance() -> Bool { pretendsActive }
        @objc func hasMainAppearance() -> Bool { pretendsActive }
        @objc func _reallyIsVisible() -> Bool { pretendsVisible }
        @objc func _isEffectivelyVisible() -> Bool { pretendsVisible }

        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
        override func makeKeyAndOrderFront(_ sender: Any?) {}
        override func orderFront(_ sender: Any?) {}
        override func orderFrontRegardless() {}
    }

    private func glassBodies(in root: NSView) -> [KeelGlassBody] {
        var found: [KeelGlassBody] = []
        if let body = root as? KeelGlassBody { found.append(body) }
        for sub in root.subviews { found.append(contentsOf: glassBodies(in: sub)) }
        return found
    }

    private func firstEffect(in root: NSView) -> NSGlassEffectView? {
        if let g = root as? NSGlassEffectView { return g }
        return root.subviews.lazy.compactMap(firstEffect).first
    }

    private func assertAllFramesFinite(in root: NSView, context: String) {
        let f = root.frame
        let ok = !f.isNull && !f.isInfinite
            && f.origin.x.isFinite && f.origin.y.isFinite
            && f.size.width.isFinite && f.size.height.isFinite
            && abs(f.origin.x) < 1e6 && abs(f.origin.y) < 1e6
            && abs(f.size.width) < 1e6 && abs(f.size.height) < 1e6
        #expect(ok, "\(context): non-finite or huge frame \(f) on \(type(of: root))")
        for sub in root.subviews {
            assertAllFramesFinite(in: sub, context: context)
        }
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView, window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type,
            location: view.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }

    private func enterExitEvent(_ type: NSEvent.EventType, at point: CGPoint, in view: NSView, window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.enterExitEvent(
            with: type,
            location: view.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            trackingNumber: 1,
            userData: nil
        ))
    }

    private func luminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = min(max(c / 255.0, 0), 1)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func renderCARenderer(_ view: NSView, scale: CGFloat = 2) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw NSError(domain: "A142Camera", code: 1)
        }
        view.window?.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        view.wantsLayer = true
        let layer = try #require(view.layer)
        let w = max(1, Int((view.bounds.width * scale).rounded()))
        let h = max(1, Int((view.bounds.height * scale).rounded()))
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead, .shaderWrite]
        desc.storageMode = .shared
        let tex = try #require(device.makeTexture(descriptor: desc))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let renderer = CARenderer(mtlTexture: tex, options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: space])
        let superlayer = layer.superlayer
        let idx = superlayer?.sublayers?.firstIndex(of: layer)
        let saved = (layer.anchorPoint, layer.position, layer.transform)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.layer = layer
        renderer.bounds = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
        layer.anchorPoint = .zero
        layer.position = .zero
        layer.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        if let cmd = queue.makeCommandBuffer() {
            cmd.commit()
            cmd.waitUntilCompleted()
        }
        renderer.layer = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        (layer.anchorPoint, layer.position, layer.transform) = saved
        if let superlayer, let idx {
            superlayer.insertSublayer(layer, at: UInt32(min(idx, superlayer.sublayers?.count ?? 0)))
        }
        CATransaction.commit()

        var raw = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&raw, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var flipped = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let src = (h - 1 - y) * w * 4
            flipped.replaceSubrange(y * w * 4..<(y + 1) * w * 4, with: raw[src..<src + w * 4])
        }
        return (w, h, flipped)
    }

    private func writePNG(_ img: (width: Int, height: Int, bytes: [UInt8]), to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var copy = img.bytes
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &copy,
                width: img.width,
                height: img.height,
                bitsPerComponent: 8,
                bytesPerRow: img.width * 4,
                space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let cg = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            return
        }
        try png.write(to: url)
    }

    private func pixelRGB(_ img: (width: Int, height: Int, bytes: [UInt8]), x: Int, y: Int) -> (Double, Double, Double) {
        let cx = min(max(x, 0), img.width - 1)
        let cy = min(max(y, 0), img.height - 1)
        let i = (cy * img.width + cx) * 4
        return (Double(img.bytes[i + 2]), Double(img.bytes[i + 1]), Double(img.bytes[i]))
    }

    private func pumpRunLoop(_ seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        CATransaction.flush()
    }

    // MARK: - Coordinator Note: 0x0 and 1x1 layout never produces infinite frames

    @Test("Coordinator note: KeelTabBar, KeelSegmentedControl, and all shared glass controls stay finite at 0x0, 1x1, and intrinsic size")
    func zeroAndTinyBoundsKeepFiniteFramesAndPlaceLensAtEnd() throws {
        let window = StageWindow(size: NSSize(width: 480, height: 220), dark: true)
        defer { window.finish() }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 480, height: 220))
        host.wantsLayer = true
        window.contentView = host

        let tabs = KeelTabBar(
            tabs: [
                KeelTabItem(id: "notif", title: "Notifications", countText: "3"),
                KeelTabItem(id: "alerts", title: "Alerts", countText: "5")
            ],
            selectedTabId: "alerts",
            style: .toolbarGlass
        )
        let segContent = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "all", title: "All"),
                KeelSegmentItem(id: "stocks", title: "Stocks"),
                KeelSegmentItem(id: "options", title: "Options")
            ],
            selectedId: "stocks",
            visualStyle: .content,
            size: .small
        )
        let btn = KeelButton(title: "Save", role: .primary, size: .medium)
        let icon = KeelIconButton(symbolName: "plus", accessibilityTitle: "Add", sizeStyle: .compact20)
        let popup = KeelPopUpButton(options: [.init(id: "a", title: "Immediate")], style: .plainFormRow)
        let pull = KeelPullDownButton(title: "Statements", style: .plain, size: .small)
        let chip = KeelChip(title: "NVDA", showsRemoveButton: true)
        let num = KeelNumberField(value: 100)

        let all: [NSView] = [tabs, segContent, btn, icon, popup, pull, chip, num]
        for view in all { host.addSubview(view) }

        // Lay out at 0x0, then 1x1: every subview frame must remain finite and lenses must be hidden.
        for tiny in [CGSize.zero, CGSize(width: 1, height: 1)] {
            for view in all {
                view.frame = CGRect(origin: .zero, size: tiny)
                view.layoutSubtreeIfNeeded()
                assertAllFramesFinite(in: view, context: "\(type(of: view)) at \(tiny)")
            }
            #expect(tabs.tabFrames().isEmpty && tabs.lens.isHidden)
            #expect(segContent.cellRects().isEmpty && segContent.lens.isHidden && segContent.selectedBody.isHidden)
        }

        // Now lay out at intrinsic size: every subview stays finite and each lens sits on its chosen cell.
        var y: CGFloat = 10
        for view in all {
            view.frame = CGRect(origin: CGPoint(x: 16, y: y), size: view.intrinsicContentSize)
            view.layoutSubtreeIfNeeded()
            assertAllFramesFinite(in: view, context: "\(type(of: view)) at intrinsic")
            y += view.intrinsicContentSize.height + 6
        }

        let tabFrames = tabs.tabFrames()
        #expect(tabFrames.count == 2 && !tabs.lens.isHidden)
        #expect(abs(tabs.lens.place.middle - tabFrames[1].midX) < 0.5)

        let contentCells = segContent.cellRects()
        #expect(contentCells.count == 3 && !segContent.lens.isHidden && !segContent.selectedBody.isHidden)
        #expect(abs(segContent.lens.place.middle - contentCells[1].midX) < 0.5)
        #expect(abs(segContent.selectedBody.frame.midX - contentCells[1].midX) < 0.5)
    }

    // MARK: - Point 1: KeelButton & KeelIconButton roles, capsule shape, circle symbol, group .none

    @Test("Point 1: KeelButton defaults from role, tracks role changes, is always a capsule or circle, and KeelGlassCapsuleGroup stays .none inside")
    func buttonRolesCapsuleShapeAndGroupNone() throws {
        let window = StageWindow(size: NSSize(width: 400, height: 140), dark: true)
        defer { window.finish() }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 400, height: 140))
        host.wantsLayer = true
        window.contentView = host

        // Default glass per role
        #expect(KeelButton(title: "Primary", role: .primary).glass == .tinted)
        #expect(KeelButton(title: "Buy", role: .buy).glass == .tinted)
        #expect(KeelButton(title: "Sell", role: .sell).glass == .tinted)
        #expect(KeelButton(title: "Standard", role: .standard).glass == .regular)
        #expect(KeelButton(title: "Plain", role: .plain).glass == .regular)
        #expect(KeelButton(title: "Delete", role: .destructive).glass == .regular)

        // Role mutation updates glass automatically unless explicitly overridden
        let dynamicBtn = KeelButton(title: "Preset", role: .standard, size: .small)
        #expect(dynamicBtn.glass == .regular)
        dynamicBtn.role = .primary
        #expect(dynamicBtn.glass == .tinted)
        dynamicBtn.role = .destructive
        #expect(dynamicBtn.glass == .regular)
        let body = try #require(glassBodies(in: dynamicBtn).first)
        #expect(body.tint != nil, "destructive button must carry breath of red tint")

        // Explicit .none stays .none even when role mutates
        let explicitNone = KeelButton(title: "Inside", role: .plain, size: .small, glass: .none)
        explicitNone.role = .primary
        #expect(explicitNone.glass == .none)
        #expect(glassBodies(in: explicitNone).isEmpty)

        // Single-symbol button is a circle
        let symbolBtn = KeelButton(title: "", leadingSymbolName: "chevron.left", size: .small)
        #expect(symbolBtn.intrinsicContentSize.width == symbolBtn.intrinsicContentSize.height)
        symbolBtn.frame = CGRect(origin: CGPoint(x: 16, y: 16), size: symbolBtn.intrinsicContentSize)
        host.addSubview(symbolBtn)
        symbolBtn.layoutSubtreeIfNeeded()
        #expect(try #require(firstEffect(in: symbolBtn)).cornerRadius == symbolBtn.bounds.height * 0.5)

        // KeelIconButton defaults to .regular circle; destructive icon button stays neutral at rest and gets red tint only on hover/press.
        let iconBtn = KeelIconButton(symbolName: "plus", accessibilityTitle: "Add", sizeStyle: .compact20)
        #expect(iconBtn.glass == .regular)
        iconBtn.frame = CGRect(origin: CGPoint(x: 50, y: 16), size: iconBtn.intrinsicContentSize)
        host.addSubview(iconBtn)
        iconBtn.layoutSubtreeIfNeeded()
        #expect(try #require(firstEffect(in: iconBtn)).cornerRadius == 10)

        let trashBtn = KeelIconButton(symbolName: "trash", accessibilityTitle: "Delete", sizeStyle: .compact20)
        trashBtn.isDestructive = true
        trashBtn.frame = CGRect(origin: CGPoint(x: 76, y: 16), size: trashBtn.intrinsicContentSize)
        host.addSubview(trashBtn)
        trashBtn.layoutSubtreeIfNeeded()
        let trashBody = try #require(glassBodies(in: trashBtn).first)
        #expect(trashBody.tint == nil, "destructive icon button must stay neutral glass at rest")
        let trashMid = CGPoint(x: trashBtn.bounds.midX, y: trashBtn.bounds.midY)
        trashBtn.mouseEntered(with: try enterExitEvent(.mouseEntered, at: trashMid, in: trashBtn, window: window))
        #expect(trashBody.tint != nil, "destructive icon button must take breath of red under pointer")
        trashBtn.mouseDown(with: try mouseEvent(.leftMouseDown, at: trashMid, in: trashBtn, window: window))
        #expect(trashBody.tint != nil, "destructive icon button must keep breath of red while pressed")
        trashBtn.mouseUp(with: try mouseEvent(.leftMouseUp, at: trashMid, in: trashBtn, window: window))
        trashBtn.mouseExited(with: try enterExitEvent(.mouseExited, at: CGPoint(x: -10, y: -10), in: trashBtn, window: window))
        #expect(trashBody.tint == nil, "destructive icon button must return to neutral glass after pointer leaves")

        // KeelGlassCapsuleGroup mounts only its own glassBody; its inner buttons keep glass == .none
        let group = KeelGlassCapsuleGroup(items: [
            KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Bell"),
            KeelGlassCapsuleItem(id: "today", title: "Back to Today", accessibilityLabel: "Back to Today")
        ])
        group.frame = CGRect(origin: CGPoint(x: 100, y: 16), size: group.intrinsicContentSize)
        host.addSubview(group)
        group.layoutSubtreeIfNeeded()
        #expect(glassBodies(in: group).count == 1, "KeelGlassCapsuleGroup must own the single glass body, never nest a second one")
    }

    // MARK: - Point 2: KeelSegmentedControl glass bar + tinted glass thumb with 2 pt air

    @Test("Point 2: KeelSegmentedControl .content has a glass capsule row and a tinted glass chosen capsule with 2 pt air on every side")
    func segmentedControlGlassCapsuleAndTintedThumb() throws {
        let window = StageWindow(size: NSSize(width: 420, height: 100), dark: true)
        defer { window.finish() }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 420, height: 100))
        host.wantsLayer = true
        window.contentView = host

        let seg = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "all", title: "All"),
                KeelSegmentItem(id: "stocks", title: "Stocks"),
                KeelSegmentItem(id: "options", title: "Options")
            ],
            selectedId: "all",
            visualStyle: .content,
            size: .small
        )
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 30), size: seg.intrinsicContentSize)
        host.addSubview(seg)
        seg.layoutSubtreeIfNeeded()

        #expect(!seg.glassBar.isPlain && seg.glassBar.cornerRadius == nil)
        #expect(!seg.selectedBody.isPlain && seg.selectedBody.cornerRadius == nil && seg.selectedBody.tint != nil)
        #expect(seg.selectedBody.alphaValue == 1 && seg.lens.alphaValue == 0)

        // Verify exact 2 pt air around the chosen capsule on top, bottom, leading, and trailing edges.
        let cells = seg.cellRects()
        #expect(abs(cells[0].minX - seg.glassBar.frame.minX - 2) < 0.1)
        #expect(abs(cells[0].minY - seg.glassBar.frame.minY - 2) < 0.1)
        #expect(abs(seg.glassBar.frame.maxY - cells[0].maxY - 2) < 0.1)
        #expect(abs(seg.glassBar.frame.maxX - cells[2].maxX - 2) < 0.1)
        #expect(abs(seg.selectedBody.frame.minX - cells[0].minX) < 0.5)
        #expect(abs(seg.selectedBody.frame.height - cells[0].height) < 0.5)

        // Holding switches from tinted capsule to clear glass lens; releasing returns to tinted capsule.
        let pt1 = CGPoint(x: cells[1].midX, y: cells[1].midY)
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: pt1, in: seg, window: window))
        #expect(seg.lens.alphaValue == 1 && seg.selectedBody.alphaValue == 0)
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: pt1, in: seg, window: window))
        #expect(seg.selectedId == "stocks")
        #expect(seg.lens.alphaValue == 0 && seg.selectedBody.alphaValue == 1)
        #expect(abs(seg.selectedBody.frame.midX - cells[1].midX) < 0.5)

        // Disabled turns both glassBar and selectedBody plain; inactive turns selectedBody flat without active tint.
        seg.isEnabled = false
        #expect(seg.glassBar.isPlain && seg.selectedBody.isPlain)
        seg.isEnabled = true
        seg.theme = KeelTheme(isWindowInactive: true)
        #expect(seg.selectedBody.isPlain && seg.selectedBody.tint == nil)
    }

    // MARK: - Point 3: KeelPopUpButton & KeelPullDownButton glass capsules in every style

    @Test("Point 3: KeelPopUpButton and KeelPullDownButton are glass capsules in every style including Settings rows")
    func popUpAndPullDownGlassInEveryStyle() throws {
        let window = StageWindow(size: NSSize(width: 520, height: 140), dark: true)
        defer { window.finish() }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 520, height: 140))
        host.wantsLayer = true
        window.contentView = host

        var popOpened = 0
        let borderedPop = KeelPopUpButton(options: [.init(id: "a", title: "Market")], style: .bordered, size: .small)
        let settingsPop = KeelPopUpButton(options: [.init(id: "b", title: "After 5 minutes")], style: .plainFormRow, size: .medium)
        settingsPop.onOpenCustomMenu = { _ in popOpened += 1 }

        var pullOpened = 0
        let borderedPull = KeelPullDownButton(title: "Sync", style: .bordered, size: .small) { _ in pullOpened += 1 }
        let plainPull = KeelPullDownButton(title: "Statements", style: .plain, size: .small) { _ in pullOpened += 1 }
        let headerPull = KeelPullDownButton(title: "Watchlist", style: .prominentHeader, size: .medium) { _ in pullOpened += 1 }

        let controls: [NSView] = [borderedPop, settingsPop, borderedPull, plainPull, headerPull]
        var x: CGFloat = 16
        for c in controls {
            let s = c.intrinsicContentSize
            c.frame = CGRect(x: x, y: 30, width: s.width, height: c === settingsPop ? 21 : s.height)
            host.addSubview(c)
            x += s.width + 12
        }
        host.layoutSubtreeIfNeeded()

        for c in controls {
            let body = try #require(glassBodies(in: c).first, "\(type(of: c)) missing KeelGlassBody")
            #expect(!body.isPlain && body.isInteractive && body.cornerRadius == nil)
            let effect = try #require(firstEffect(in: c))
            #expect(abs(effect.cornerRadius - body.bounds.height * 0.5) < 0.25)
            #expect((c.accessibilityChildren() ?? []).isEmpty, "\(type(of: c)) must not expose internal glass views to VoiceOver")
        }

        // Clicks through glass content reach settingsPop and plainPull
        let popMid = CGPoint(x: settingsPop.bounds.midX, y: settingsPop.bounds.midY)
        let popHit = try #require(host.hitTest(settingsPop.convert(popMid, to: nil)))
        #expect(popHit.isDescendant(of: settingsPop))
        popHit.mouseDown(with: try mouseEvent(.leftMouseDown, at: popMid, in: settingsPop, window: window))
        #expect(popOpened == 1)

        let pullMid = CGPoint(x: plainPull.bounds.midX, y: plainPull.bounds.midY)
        let pullHit = try #require(host.hitTest(plainPull.convert(pullMid, to: nil)))
        #expect(pullHit.isDescendant(of: plainPull))
        pullHit.mouseDown(with: try mouseEvent(.leftMouseDown, at: pullMid, in: plainPull, window: window))
        #expect(pullOpened == 1)
    }

    // MARK: - Point 4: KeelChip glass vs KeelTagView and KeelBadgeView no glass

    @Test("Point 4: Clickable or removable KeelChip is glass, passive chip / KeelTagView / KeelBadgeView have no glass")
    func chipGlassVsTagAndBadgeNoGlass() throws {
        let window = StageWindow(size: NSSize(width: 480, height: 120), dark: true)
        defer { window.finish() }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 480, height: 120))
        host.wantsLayer = true
        window.contentView = host

        var selected = 0
        var removed = 0
        let removableChip = KeelChip(title: "NVDA", isSelected: true, showsRemoveButton: true, onSelect: { selected += 1 }, onRemove: { removed += 1 })
        let clickableChip = KeelChip(title: "Unread", isSelected: false, showsRemoveButton: false, onSelect: { selected += 1 })
        let passiveChip = KeelChip(title: "Static", isSelected: false, showsRemoveButton: false)
        let tag = KeelTagView(text: "PAPER", tone: .warning)
        let badge = KeelBadgeView(style: .urgentRedCount("3"))

        for (idx, v) in ([removableChip, clickableChip, passiveChip, tag, badge] as [NSView]).enumerated() {
            v.frame = CGRect(origin: CGPoint(x: 16 + CGFloat(idx) * 90, y: 30), size: v.intrinsicContentSize)
            host.addSubview(v)
        }
        host.layoutSubtreeIfNeeded()

        #expect(removableChip.usesGlass && glassBodies(in: removableChip).first?.isPlain == false)
        // Chosen value chip takes full accent tint (`theme.tint`); reorder-focus chip stays neutral glass.
        let chosenTint = try #require(glassBodies(in: removableChip).first?.tint)
        #expect(chosenTint.looksLike(KeelTheme.default.tint), "selected value chip must use accent capsule tint")
        removableChip.showsSelectionAsFocus = true
        #expect(glassBodies(in: removableChip).first?.tint == nil, "reorder-focus chip must stay neutral glass when isSelected")
        removableChip.showsSelectionAsFocus = false
        #expect(glassBodies(in: removableChip).first?.tint?.looksLike(KeelTheme.default.tint) == true)

        #expect(clickableChip.usesGlass && glassBodies(in: clickableChip).first?.isPlain == false)
        #expect(!passiveChip.usesGlass && glassBodies(in: passiveChip).isEmpty)
        #expect(glassBodies(in: tag).isEmpty && firstEffect(in: tag) == nil)
        #expect(glassBodies(in: badge).isEmpty && firstEffect(in: badge) == nil)

        // Clicking body selects; clicking × removes
        let bodyPt = CGPoint(x: 14, y: removableChip.bounds.midY)
        let hitBody = try #require(host.hitTest(removableChip.convert(bodyPt, to: nil)))
        hitBody.mouseDown(with: try mouseEvent(.leftMouseDown, at: bodyPt, in: removableChip, window: window))
        hitBody.mouseUp(with: try mouseEvent(.leftMouseUp, at: bodyPt, in: removableChip, window: window))
        #expect(selected == 1 && removed == 0)

        let crossPt = CGPoint(x: removableChip.removeHitRect.midX, y: removableChip.removeHitRect.midY)
        let hitCross = try #require(host.hitTest(removableChip.convert(crossPt, to: nil)))
        hitCross.mouseDown(with: try mouseEvent(.leftMouseDown, at: crossPt, in: removableChip, window: window))
        #expect(removed == 1)

        // Setting onSelect later activates glass automatically (as BellPopoverController does)
        passiveChip.onSelect = { selected += 1 }
        host.layoutSubtreeIfNeeded()
        #expect(passiveChip.usesGlass && glassBodies(in: passiveChip).first?.isPlain == false)
    }

    // MARK: - Point 6: Contrast >= 4.5:1 across controls in Dark & Light + Focus rings + Text sizes

    @Test("Point 6: All shared glass controls keep >= 4.5:1 word contrast in dark and light and draw unclipped focus rings",
          arguments: [true, false])
    func sharedGlassControlsContrastAndGallery(dark: Bool) throws {
        let mode = dark ? "dark" : "light"
        let theme = KeelTheme.default
        let size = NSSize(width: 680, height: 320)
        let window = StageWindow(size: size, dark: dark)
        defer { window.finish() }

        let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
        bg.wantsLayer = true
        bg.onDraw = { rect in
            theme.background.setFill()
            rect.fill()
        }
        window.contentView = bg

        let std = KeelButton(title: "Cancel", role: .standard, size: .medium, theme: theme)
        let plain = KeelButton(title: "Unpin", role: .plain, size: .small, theme: theme)
        let pri = KeelButton(title: "Review Order", role: .primary, size: .medium, theme: theme)
        let buy = KeelButton(title: "Buy", role: .buy, size: .small, theme: theme)
        let sell = KeelButton(title: "Sell", role: .sell, size: .small, theme: theme)
        let dest = KeelButton(title: "Cancel All", role: .destructive, size: .small, theme: theme)
        let tog = KeelButton(title: "Extended", role: .standard, size: .small, isToggled: true, theme: theme)
        let off = KeelButton(title: "Disabled", role: .standard, size: .medium, isEnabled: false, theme: theme)
        let icon = KeelIconButton(symbolName: "eye", accessibilityTitle: "Quick Look", sizeStyle: .regular24, theme: theme)
        let seg = KeelSegmentedControl(
            segments: [.init(id: "all", title: "All"), .init(id: "stocks", title: "Stocks"), .init(id: "options", title: "Options")],
            selectedId: "all",
            visualStyle: .content,
            size: .small,
            theme: theme
        )
        let tabs = KeelTabBar(
            tabs: [.init(id: "pos", title: "Positions", countText: "8"), .init(id: "ord", title: "Orders", countText: "4")],
            selectedTabId: "pos",
            theme: theme
        )
        let pop = KeelPopUpButton(options: [.init(id: "a", title: "After 5 minutes")], style: .plainFormRow, size: .medium, theme: theme)
        let pull = KeelPullDownButton(title: "Statements", style: .plain, size: .small, theme: theme)
        let chip = KeelChip(title: "NVDA", isSelected: true, showsRemoveButton: true, theme: theme)
        let chipOff = KeelChip(title: "Unread", isSelected: false, showsRemoveButton: false, theme: theme, onSelect: {})
        let tag = KeelTagView(text: "PAPER", tone: .warning, theme: theme)

        std.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: std.intrinsicContentSize)
        plain.frame = CGRect(origin: CGPoint(x: 120, y: 22), size: plain.intrinsicContentSize)
        pri.frame = CGRect(origin: CGPoint(x: 200, y: 20), size: pri.intrinsicContentSize)
        buy.frame = CGRect(origin: CGPoint(x: 340, y: 22), size: buy.intrinsicContentSize)
        sell.frame = CGRect(origin: CGPoint(x: 410, y: 22), size: sell.intrinsicContentSize)
        dest.frame = CGRect(origin: CGPoint(x: 480, y: 22), size: dest.intrinsicContentSize)

        tog.frame = CGRect(origin: CGPoint(x: 20, y: 66), size: tog.intrinsicContentSize)
        off.frame = CGRect(origin: CGPoint(x: 120, y: 64), size: off.intrinsicContentSize)
        icon.frame = CGRect(origin: CGPoint(x: 230, y: 64), size: icon.intrinsicContentSize)

        seg.frame = CGRect(origin: CGPoint(x: 20, y: 112), size: seg.intrinsicContentSize)
        tabs.frame = CGRect(origin: CGPoint(x: 240, y: 108), size: tabs.intrinsicContentSize)

        pop.frame = CGRect(origin: CGPoint(x: 20, y: 162), size: CGSize(width: pop.intrinsicContentSize.width, height: 21))
        pull.frame = CGRect(origin: CGPoint(x: 200, y: 162), size: pull.intrinsicContentSize)
        chip.frame = CGRect(origin: CGPoint(x: 340, y: 162), size: chip.intrinsicContentSize)
        chipOff.frame = CGRect(origin: CGPoint(x: 440, y: 162), size: chipOff.intrinsicContentSize)
        tag.frame = CGRect(origin: CGPoint(x: 530, y: 165), size: tag.intrinsicContentSize)

        for v in [std, plain, pri, buy, sell, dest, tog, off, icon, seg, tabs, pop, pull, chip, chipOff, tag] as [NSView] {
            bg.addSubview(v)
        }
        bg.layoutSubtreeIfNeeded()
        pumpRunLoop(0.25)

        let shot = try renderCARenderer(bg, scale: 2)
        try writePNG(shot, to: URL(fileURLWithPath: Self.picturesDir).appendingPathComponent("a142-controls-\(mode).png"))

        func assertContrast(in img: (width: Int, height: Int, bytes: [UInt8]), rect r: CGRect, label: String) {
            let x0 = max(0, Int((r.minX + 4) * 2)), x1 = min(img.width - 1, Int((r.maxX - 4) * 2))
            let y0 = max(0, Int((r.minY + 3) * 2)), y1 = min(img.height - 1, Int((r.maxY - 3) * 2))
            var lums: [Double] = []
            for py in y0...y1 {
                for px in x0...x1 {
                    let c = pixelRGB(img, x: px, y: py)
                    lums.append(luminance(r: c.0, g: c.1, b: c.2))
                }
            }
            lums.sort()
            let bgLum = lums[lums.count / 2]
            let highLum = lums[min(lums.count - 1, Int(Double(lums.count) * 0.99))]
            let lowLum = lums[max(0, Int(Double(lums.count) * 0.01))]
            let fgLum = abs(highLum - bgLum) >= abs(lowLum - bgLum) ? highLum : lowLum
            let cr = (max(bgLum, fgLum) + 0.05) / (min(bgLum, fgLum) + 0.05)
            #expect(cr >= 4.5, "\(mode) \(label) contrast \(String(format: "%.2f", cr)) < 4.5")
        }

        // Check rendered foreground-vs-background contrast >= 4.5:1 on every enabled worded glass control (at rest).
        let checked: [(String, NSView)] = [
            ("standard", std), ("plain", plain), ("primary", pri),
            ("buy", buy), ("sell", sell), ("destructive", dest),
            ("toggled", tog), ("popup", pop), ("pulldown", pull),
            ("chip-selected", chip), ("chip-normal", chipOff)
        ]
        for (name, view) in checked {
            assertContrast(in: shot, rect: view.frame, label: name)
        }
        let segCells = seg.cellRects()
        assertContrast(in: shot, rect: seg.convert(segCells[0], to: bg), label: "seg-chosen")
        assertContrast(in: shot, rect: seg.convert(segCells[1], to: bg), label: "seg-unchosen")

        // Check hovered and pressed contrast >= 4.5:1 across buttons & chips (selected accent chip and unselected chip).
        let interactiveControls: [(String, NSView)] = [
            ("standard", std), ("primary", pri), ("buy", buy), ("sell", sell), ("destructive", dest), ("chip-selected", chip), ("chip-normal", chipOff)
        ]
        for (name, view) in interactiveControls {
            let mid = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            view.mouseEntered(with: try enterExitEvent(.mouseEntered, at: mid, in: view, window: window))
            pumpRunLoop(0.05)
            let hoverShot = try renderCARenderer(bg, scale: 2)
            assertContrast(in: hoverShot, rect: view.frame, label: "\(name)-hovered")

            view.mouseDown(with: try mouseEvent(.leftMouseDown, at: mid, in: view, window: window))
            pumpRunLoop(0.05)
            let pressShot = try renderCARenderer(bg, scale: 2)
            assertContrast(in: pressShot, rect: view.frame, label: "\(name)-pressed")

            view.mouseUp(with: try mouseEvent(.leftMouseUp, at: mid, in: view, window: window))
            view.mouseExited(with: try enterExitEvent(.mouseExited, at: CGPoint(x: -10, y: -10), in: view, window: window))
        }

        // Check inactive window, Reduce Transparency, and Increase Contrast states keep >= 4.5:1 contrast.
        let altThemes: [(String, KeelTheme)] = [
            ("inactive", KeelTheme(isWindowInactive: true)),
            ("reduceTransparency", KeelTheme(reduceTransparency: true)),
            ("increaseContrast", KeelTheme(increaseContrast: true))
        ]
        for (stateName, altTheme) in altThemes {
            for v in [std, pri, buy, sell, dest, seg, pop, pull, chip] as [KeelThemeable] {
                v.theme = altTheme
            }
            bg.layoutSubtreeIfNeeded()
            pumpRunLoop(0.1)
            let stateShot = try renderCARenderer(bg, scale: 2)
            for (name, view) in [("standard", std), ("primary", pri), ("buy", buy), ("sell", sell), ("destructive", dest), ("popup", pop), ("pulldown", pull), ("chip", chip)] as [(String, NSView)] {
                assertContrast(in: stateShot, rect: view.frame, label: "\(stateName)-\(name)")
            }
            assertContrast(in: stateShot, rect: seg.convert(segCells[0], to: bg), label: "\(stateName)-seg-chosen")
        }
        for v in [std, pri, buy, sell, dest, seg, pop, pull, chip] as [KeelThemeable] {
            v.theme = theme
        }
        bg.layoutSubtreeIfNeeded()

        // Check focus ring visibility on all 4 edges for new glass controls (KeelPopUpButton, KeelChip, KeelSegmentedControl.content)
        for (name, view) in [("KeelPopUpButton", pop), ("KeelChip", chip), ("KeelSegmentedControl.content", seg)] as [(String, NSView)] {
            #expect(window.makeFirstResponder(view), "\(name) refused first responder")
            view.needsDisplay = true
            bg.layoutSubtreeIfNeeded()
            pumpRunLoop(0.05)
            let ringShot = try renderCARenderer(bg, scale: 2)
            func hasRing(in rect: CGRect) -> Bool {
                let rx0 = max(0, Int((rect.minX * 2).rounded(.down)))
                let rx1 = min(ringShot.width - 1, Int((rect.maxX * 2).rounded(.up)))
                let ry0 = max(0, Int((rect.minY * 2).rounded(.down)))
                let ry1 = min(ringShot.height - 1, Int((rect.maxY * 2).rounded(.up)))
                guard rx1 >= rx0, ry1 >= ry0 else { return false }
                for py in ry0...ry1 {
                    for px in rx0...rx1 {
                        let c = pixelRGB(ringShot, x: px, y: py)
                        if (c.2 - c.0) > 25 { return true }
                    }
                }
                return false
            }
            let f = view.frame
            let l = hasRing(in: CGRect(x: f.minX - 5, y: f.midY - 2, width: 4, height: 4))
            let r = hasRing(in: CGRect(x: f.maxX + 1, y: f.midY - 2, width: 4, height: 4))
            let t = hasRing(in: CGRect(x: f.midX - 2, y: f.minY - 5, width: 4, height: 4))
            let b = hasRing(in: CGRect(x: f.midX - 2, y: f.maxY + 1, width: 4, height: 4))
            #expect(l && r && t && b, "\(mode) \(name) clipped focus ring: L=\(l) R=\(r) T=\(t) B=\(b)")
        }

        // Check all 3 text sizes adjust intrinsic widths cleanly without NaN or zero height
        for step in [CGFloat(-1), 0, 3] {
            KeelTypography.$textSizeScope.withValue(KeelTextSizeScope(step: step)) {
                for v in [std, plain, pri, seg, pop, pull, chip] as [NSView] {
                    v.measureTextsAgain()
                    let s = v.intrinsicContentSize
                    #expect(s.width > 0 && s.height > 0 && s.width.isFinite && s.height.isFinite)
                }
            }
        }
    }
}
