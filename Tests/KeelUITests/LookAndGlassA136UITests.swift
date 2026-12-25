import AppKit
import KeelDomain
import Metal
import ObjectiveC
import QuartzCore
import Testing
@testable import KeelUI

/// Step A136 ("What it looks like") UI-layer tests proving visual, glass, contrast, clipping, and layout faults before repair.
@Suite("A136: UI visual, glass, contrast, and focus ring checks", .serialized)
@MainActor
struct LookAndGlassA136UITests {
    // MARK: - Helpers

    private final class VisibleHiddenWindow: NSWindow {
        var pretendsKey = true
        var pretendsActive = true
        private var pretendsVisible = true

        init(size: NSSize, dark: Bool, isOpaque: Bool = true) {
            OffscreenRenderer.prepareHeadlessApplication()
            super.init(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            self.isOpaque = isOpaque
            backgroundColor = isOpaque ? .windowBackgroundColor : .clear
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

        override var canBecomeKey: Bool { pretendsKey }
        override var canBecomeMain: Bool { pretendsKey }
        override var isKeyWindow: Bool { pretendsKey }
        override var isMainWindow: Bool { pretendsKey }
        override var isVisible: Bool { pretendsVisible }
        override var occlusionState: NSWindow.OcclusionState { pretendsVisible ? .visible : [] }
        override var backingScaleFactor: CGFloat { 2 }

        @objc func _hasActiveAppearance() -> Bool { pretendsActive }
        @objc func _hasKeyAppearance() -> Bool { pretendsKey }
        @objc func _hasMainAppearance() -> Bool { pretendsKey }
        @objc func hasKeyAppearance() -> Bool { pretendsKey }
        @objc func hasMainAppearance() -> Bool { pretendsKey }
        @objc func _reallyIsVisible() -> Bool { pretendsVisible }
        @objc func _isEffectivelyVisible() -> Bool { pretendsVisible }

        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
        override func makeKeyAndOrderFront(_ sender: Any?) {}
        override func orderFront(_ sender: Any?) {}
        override func orderFrontRegardless() {}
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

    private func luminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = min(max(c / 255.0, 0), 1)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let l1 = luminance(r: a.0, g: a.1, b: a.2)
        let l2 = luminance(r: b.0, g: b.1, b: b.2)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private func renderCARenderer(_ view: NSView, scale: CGFloat = 2) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw NSError(domain: "A136Camera", code: 1)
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

    /// Samples max blue-channel excess (`b - r`) along a 1 pt strip outside each of the 4 sides of `controlFrame` in a real `CARenderer` layer render.
    private func focusRingVisibleOutsideAllSides(
        img: (width: Int, height: Int, bytes: [UInt8]),
        controlFrame: CGRect,
        scale: CGFloat = 2
    ) -> (left: Bool, right: Bool, top: Bool, bottom: Bool) {
        func hasFocusPixel(in rect: CGRect) -> Bool {
            let x0 = max(0, Int((rect.minX * scale).rounded(.down)))
            let x1 = min(img.width - 1, Int((rect.maxX * scale).rounded(.up)))
            let y0 = max(0, Int((rect.minY * scale).rounded(.down)))
            let y1 = min(img.height - 1, Int((rect.maxY * scale).rounded(.up)))
            guard x1 >= x0, y1 >= y0 else { return false }
            for py in y0...y1 {
                for px in x0...x1 {
                    let c = pixelRGB(img, x: px, y: py)
                    if (c.2 - c.0) > 30 {
                        return true
                    }
                }
            }
            return false
        }
        let midX = controlFrame.midX
        let midY = controlFrame.midY
        let left = hasFocusPixel(in: CGRect(x: controlFrame.minX - 5, y: midY - 2, width: 4, height: 4))
        let right = hasFocusPixel(in: CGRect(x: controlFrame.maxX + 1, y: midY - 2, width: 4, height: 4))
        let top = hasFocusPixel(in: CGRect(x: midX - 2, y: controlFrame.minY - 5, width: 4, height: 4))
        let bottom = hasFocusPixel(in: CGRect(x: midX - 2, y: controlFrame.maxY + 1, width: 4, height: 4))
        return (left, right, top, bottom)
    }

    // MARK: - K1: KeelSwitch glass knob shrinks on release instead of snapping

    @Test("K1: KeelSwitch glass knob shrinks smoothly on release in a visible window and snaps only under Reduce Motion")
    func switchKnobShrinksOnRelease() throws {
        let sw = KeelSwitch(isOn: false, labelText: nil, theme: .default)
        sw.frame = CGRect(x: 20, y: 20, width: sw.intrinsicContentSize.width, height: sw.intrinsicContentSize.height)
        let window = VisibleHiddenWindow(size: NSSize(width: 140, height: 64), dark: true)
        defer { window.finish() }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 140, height: 64))
        host.wantsLayer = true
        window.contentView = host
        host.addSubview(sw)
        host.layoutSubtreeIfNeeded()

        let pt = CGPoint(x: 8, y: 10)
        sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: pt, in: sw, window: window))
        #expect(!sw.knobLens.isHidden && sw.knobLens.superview === sw)

        // Release in a visible window with motion enabled: knobLens stays mounted while shrinking back (not hidden at once).
        sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: pt, in: sw, window: window))
        #expect(sw.isOn)
        #expect(!sw.knobLens.isHidden && sw.knobLens.superview === sw, "KeelSwitch knobLens must shrink back instead of snapping hidden immediately on release")
        let hasShrinkAnim = sw.knobLens.layer?.animation(forKey: "keel.drop") != nil
            || sw.knobLens.layer?.animation(forKey: "keel.switch.shrink") != nil
        #expect(hasShrinkAnim, "KeelSwitch knobLens must animate shrinking back on release")

        // Mid-shrink offscreen capture removes NSGlassEffectView cleanly.
        let rep = try OffscreenRenderer.renderBitmap(view: host, size: host.bounds.size, appearance: .darkAqua, scale: 2)
        #expect(rep.pixelsWide > 0)

        // Under Reduce Motion, release hides immediately with no animation.
        sw.theme = KeelTheme(reduceMotion: true)
        sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: CGPoint(x: 28, y: 10), in: sw, window: window))
        sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: CGPoint(x: 28, y: 10), in: sw, window: window))
        #expect(sw.knobLens.isHidden)
    }

    // MARK: - K5: Tinted buttons contrast when window is behind

    @Test("K5: Inactive .primary and .buy/.sell buttons maintain >= 4.5:1 text contrast in dark and light")
    func inactiveTintedButtonsContrast() throws {
        let inactive = KeelTheme(isWindowInactive: true)
        for dark in [true, false] {
            let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
            let window = VisibleHiddenWindow(size: NSSize(width: 420, height: 80), dark: dark)
            window.pretendsKey = false
            window.pretendsActive = false
            defer { window.finish() }

            let bg = KeelPaintView(frame: CGRect(x: 0, y: 0, width: 420, height: 80))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                inactive.background.setFill()
                rect.fill()
            }
            window.contentView = bg

            let primary = KeelButton(title: "Review Order", role: .primary, size: .medium, theme: inactive, glass: .tinted)
            primary.frame = CGRect(x: 20, y: 28, width: 120, height: 24)
            let buy = KeelButton(title: "Buy", role: .buy, size: .small, theme: inactive, glass: .tinted)
            buy.frame = CGRect(x: 160, y: 30, width: 64, height: 20)
            let sell = KeelButton(title: "Sell", role: .sell, size: .small, theme: inactive, glass: .tinted)
            sell.frame = CGRect(x: 236, y: 30, width: 64, height: 20)
            [primary, buy, sell].forEach(bg.addSubview)
            bg.layoutSubtreeIfNeeded()
            pumpRunLoop(0.1)

            // Capture rendered button fill and text contrast.
            let img = try renderCARenderer(bg, scale: 2)
            for (name, btn) in [("primary", primary), ("buy", buy), ("sell", sell)] {
                let r = btn.frame
                let x0 = Int((r.minX + 6) * 2), x1 = Int((r.maxX - 6) * 2)
                let y0 = Int((r.minY + 4) * 2), y1 = Int((r.maxY - 4) * 2)
                var lums: [Double] = []
                for py in y0...y1 {
                    for px in x0...x1 {
                        let rgb = pixelRGB(img, x: px, y: py)
                        lums.append(luminance(r: rgb.0, g: rgb.1, b: rgb.2))
                    }
                }
                lums.sort()
                let bgLum = lums[lums.count / 2]
                let fgLum = dark ? lums[min(lums.count - 1, Int(Double(lums.count) * 0.99))] : lums[max(0, Int(Double(lums.count) * 0.01))]
                let cr = (max(bgLum, fgLum) + 0.05) / (min(bgLum, fgLum) + 0.05)
                #expect(cr >= 4.5, "\(dark ? "dark" : "light") inactive \(name) contrast \(String(format: "%.2f", cr)) < 4.5 (bg=\(bgLum), fg=\(fgLum))")
            }
            _ = appearance
        }
    }

    // MARK: - K7: Off-scale last-price arrow tag for shares > 1,000

    @Test("K7: Off-scale last-price arrow tag for shares > 1,000 fits full text without truncation in .full, .tile, and .order",
          arguments: [ChartStyle.full, .tile, .order], [1_240.50, 6_151.40])
    func offScaleLastPriceAbove1000FitsWithoutTruncation(style: ChartStyle, price: Double) throws {
        for textStep in [CGFloat(0), 3] {
            try KeelTypography.$textSizeScope.withValue(KeelTextSizeScope(step: textStep)) {
                let day = TradeDate(year: 2026, month: 12, day: 22)
                let start = day.easternDate(hour: 9, minute: 30)
                let lowBars = (0..<40).map { i -> Bar in
                    let c = price - 80 + Double(i % 4) * 0.5
                    return Bar(timestamp: start.addingTimeInterval(Double(i) * 300), open: c - 0.3, high: c + 0.6, low: c - 0.6, close: c, volume: 1_000, interval: .minute5)
                }
                let highBars = (0..<40).map { i -> Bar in
                    let c = price + Double(i % 3) * 0.25
                    return Bar(timestamp: start.addingTimeInterval(Double(40 + i) * 300), open: c - 0.2, high: c + 0.5, low: c - 0.5, close: c, volume: 1_000, interval: .minute5)
                }
                var model = ChartCanvasModel(
                    bars: lowBars + highBars,
                    interval: .minute5,
                    lastPrice: price,
                    countdownText: style == .order ? nil : "02:15"
                )
                model.part = ChartPart(left: 0, count: 30)
                let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 640, height: 320), model: model, style: style, theme: .default)
                canvas.layoutSubtreeIfNeeded()
                let pill = try #require(canvas.currentOverlayPlan.priceAxisPills.first { $0.id == "axis-last-price" })
                let font = KeelTypography.systemFont(ofSize: 11, weight: .regular)
                let neededTextWidth = KeelTypography.measureSingleLine(pill.primaryText, font: font).width
                let hasSecondary = pill.secondaryText?.isEmpty == false
                let innerWidth = pill.rect.width - (hasSecondary ? 6.0 : 6.5)
                #expect(innerWidth >= neededTextWidth - 0.25, "\(style) step=\(textStep) pill '\(pill.primaryText)' innerWidth \(innerWidth) < textWidth \(neededTextWidth) (pillRect=\(pill.rect))")

                if textStep == 0, price == 6_151.40 {
                    let dir = ".build/pictures-of-mine/a136-camera"
                    if FileManager.default.fileExists(atPath: dir) {
                        for dark in [true, false] {
                            let data = try OffscreenRenderer.renderPNGData(view: canvas, size: canvas.bounds.size, appearance: dark ? .darkAqua : .aqua, scale: 2)
                            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("offscale-\(style)-\(dark ? "dark" : "light").png"))
                        }
                    }
                }
            }
        }
    }

    // MARK: - N1: Focus rings are not clipped on Step-2 layer-backed controls

    @Test("N1: Layer-backed KeelUI controls draw focus rings visibly outside all four edges without clipping")
    func step2ControlsFocusRingsUnclipped() throws {
        let hostSize = CGSize(width: 360, height: 100)
        let window = VisibleHiddenWindow(size: hostSize, dark: true)
        defer { window.finish() }

        let controls: [(String, NSView)] = [
            ("KeelSegmentedControl.content", {
                let s = KeelSegmentedControl(segments: [.init(id: "a", title: "All"), .init(id: "b", title: "Stocks")], selectedId: "a", visualStyle: .content, size: .small)
                s.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: s.intrinsicContentSize)
                return s
            }()),
            ("KeelSegmentedControl.tabs", {
                let s = KeelSegmentedControl(segments: [.init(id: "1m", title: "1m"), .init(id: "5m", title: "5m")], selectedId: "1m", visualStyle: .tabs, size: .small)
                s.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: s.intrinsicContentSize)
                return s
            }()),
            ("KeelTabBar", {
                let t = KeelTabBar(tabs: [.init(id: "p", title: "Positions", countText: "8"), .init(id: "o", title: "Orders", countText: "4")], selectedTabId: "p")
                t.frame = CGRect(origin: CGPoint(x: 30, y: 34), size: t.intrinsicContentSize)
                return t
            }()),
            ("KeelPullDownButton.glass", {
                let p = KeelPullDownButton(title: "Sync", size: .small, theme: .default)
                p.glass = .regular
                p.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: p.intrinsicContentSize)
                return p
            }()),
            ("KeelSwitch", {
                let sw = KeelSwitch(isOn: false, labelText: nil, theme: .default)
                sw.frame = CGRect(origin: CGPoint(x: 30, y: 38), size: sw.intrinsicContentSize)
                return sw
            }()),
            ("ChartFitButton", {
                let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 140, height: 80), style: .full, theme: .default)
                let f = ChartFitButton()
                f.frame = CGRect(x: 30, y: 38, width: 44, height: 18)
                canvas.addSubview(f)
                f.show(title: "Auto", toolTip: "Fit", theme: .default)
                return canvas
            }())
        ]

        for (name, control) in controls {
            let host = KeelPaintView(frame: CGRect(origin: .zero, size: hostSize))
            host.wantsLayer = true
            host.onDraw = { rect in
                KeelTheme.default.background.setFill()
                rect.fill()
            }
            window.contentView = host
            host.addSubview(control)
            host.layoutSubtreeIfNeeded()
            let responder: NSView = (control as? ChartCanvasView)?.subviews.first(where: { $0 is ChartFitButton }) ?? control
            #expect(window.makeFirstResponder(responder), "\(name) refused first responder")
            responder.needsDisplay = true
            host.layoutSubtreeIfNeeded()

            pumpRunLoop(0.05)
            let img = try renderCARenderer(host, scale: 2)
            let checkFrame: CGRect
            if name == "KeelSwitch" {
                checkFrame = CGRect(x: control.frame.minX, y: control.frame.midY - KeelMetrics.switchSize.height * 0.5, width: KeelMetrics.switchSize.width, height: KeelMetrics.switchSize.height)
            } else {
                checkFrame = responder.convert(responder.bounds, to: host)
            }
            let sides = focusRingVisibleOutsideAllSides(img: img, controlFrame: checkFrame)
            #expect(sides.left && sides.right && sides.top && sides.bottom, "\(name) clipped focus ring in layer-backed window: \(sides)")
        }
    }

    // MARK: - N3: Disabled .tabs KeelSegmentedControl stays visible in light mode

    @Test("N3: Disabled .tabs KeelSegmentedControl keeps a visible track in light mode")
    func disabledTabsSegmentVisibleInLightMode() throws {
        let host = KeelPaintView(frame: CGRect(x: 0, y: 0, width: 220, height: 60))
        host.onDraw = { rect in
            KeelTheme.default.background.setFill()
            rect.fill()
        }
        let seg = KeelSegmentedControl(
            segments: [.init(id: "1m", title: "1m"), .init(id: "5m", title: "5m"), .init(id: "15m", title: "15m")],
            selectedId: "5m",
            visualStyle: .tabs,
            size: .small,
            isEnabled: false
        )
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: seg.intrinsicContentSize)
        host.addSubview(seg)
        host.layoutSubtreeIfNeeded()

        let bitmap = try OffscreenRenderer.renderBitmap(view: host, size: host.bounds.size, appearance: .aqua, scale: 2)
        let bg = try #require(bitmap.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        // Sample inside the disabled unselected first segment track (away from text).
        let trackPt = CGPoint(x: seg.frame.minX + 4, y: seg.frame.minY + 3)
        let track = try #require(bitmap.colorAt(x: Int(trackPt.x * 2), y: Int(trackPt.y * 2))?.usingColorSpace(.sRGB))
        let diff = abs(bg.redComponent - track.redComponent) + abs(bg.greenComponent - track.greenComponent) + abs(bg.blueComponent - track.blueComponent)
        #expect(diff > 0.03, "Disabled .tabs track in light mode is invisible against ground (bg=\(bg), track=\(track))")
    }

    // MARK: - N6: glassSecondaryInk contrast in light mode + neutral light popover glass tint

    @Test("N6: Light popover glass stays neutral (no sage-green cast) in transparent windows and keeps glassSecondaryInk >= 4.5:1 over bright charts")
    func lightPopoverGlassNeutralAndSecondaryInkReadable() throws {
        let theme = KeelTheme.default

        // 1. Transparent window light popover must not cast sage green (G - R >= 10).
        let clearWin = VisibleHiddenWindow(size: NSSize(width: 340, height: 220), dark: false, isOpaque: false)
        defer { clearWin.finish() }
        let clearRoot = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 340, height: 220))
        clearRoot.wantsLayer = true
        clearWin.contentView = clearRoot
        let clearPop = KeelPopoverView(contentView: KeelFlippedView(), arrowDirection: .top, arrowCenterOffset: 48, theme: theme)
        clearPop.frame = CGRect(x: 30, y: 30, width: 280, height: 160)
        clearRoot.addSubview(clearPop)
        clearRoot.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)
        let clearImg = try renderCARenderer(clearRoot, scale: 2)
        let centerRGB = pixelRGB(clearImg, x: 170 * 2, y: 110 * 2)
        #expect(abs(centerRGB.1 - centerRGB.0) <= 6.0 && abs(centerRGB.1 - centerRGB.2) <= 6.0,
                "Transparent light popover has green cast: RGB(\(Int(centerRGB.0)), \(Int(centerRGB.1)), \(Int(centerRGB.2)))")

        // 2. Popover over bright chart with dark horizontal stripe: glassSecondaryInk >= 4.5:1.
        let chartWin = VisibleHiddenWindow(size: NSSize(width: 420, height: 240), dark: false)
        defer { chartWin.finish() }
        let bg = KeelPaintView(frame: CGRect(x: 0, y: 0, width: 420, height: 240))
        bg.wantsLayer = true
        bg.onDraw = { rect in
            NSColor.white.setFill()
            rect.fill()
            KeelTheme.srgb(0x1D, 0x1D, 0x1F).setFill()
            NSRect(x: 0, y: rect.midY - 12, width: rect.width, height: 24).fill()
        }
        chartWin.contentView = bg
        let pop = KeelPopoverView(contentView: KeelFlippedView(), arrowDirection: .top, arrowCenterOffset: 80, theme: theme)
        pop.frame = CGRect(x: 40, y: 36, width: 340, height: 169)
        bg.addSubview(pop)
        bg.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)
        let img = try renderCARenderer(bg, scale: 2)

        var secRGB = (0.0, 0.0, 0.0)
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            let c = theme.glassSecondaryInk.usingColorSpace(.sRGB) ?? theme.glassSecondaryInk
            secRGB = (Double(c.redComponent * 255), Double(c.greenComponent * 255), Double(c.blueComponent * 255))
        }
        var worst = Double.greatestFiniteMagnitude
        for py in stride(from: 60 * 2, through: 185 * 2, by: 4) {
            for px in stride(from: 56 * 2, through: 360 * 2, by: 4) {
                worst = min(worst, contrast(secRGB, pixelRGB(img, x: px, y: py)))
            }
        }
        #expect(worst >= 4.5, "Light popover glassSecondaryInk contrast over chart stripe \(String(format: "%.2f", worst)) < 4.5")
    }

    // MARK: - N7: KeelPopoverView.place keeps arrow inside window bounds at all 4 edges

    @Test("N7: KeelPopoverView.place never lets its arrow protrude outside bounds at top, bottom, left, or right window edges")
    func popoverPlaceKeepsArrowInsideWindowBounds() {
        let bounds = CGRect(x: 8, y: 8, width: 944, height: 584)
        let body = CGSize(width: 280, height: 320)
        let cases: [(String, CGRect, KeelPopoverSide)] = [
            ("top edge", CGRect(x: 400, y: 10, width: 40, height: 24), .top),
            ("bottom edge", CGRect(x: 400, y: 560, width: 40, height: 24), .bottom),
            ("left edge", CGRect(x: 10, y: 260, width: 32, height: 24), .left),
            ("right edge", CGRect(x: 910, y: 260, width: 32, height: 24), .right),
            ("tall near middle-bottom", CGRect(x: 400, y: 310, width: 40, height: 24), .bottom)
        ]
        for (name, anchor, pref) in cases {
            let pop = KeelPopoverView(contentView: KeelFlippedView(), theme: .default)
            _ = pop.place(at: anchor, bodySize: body, preferredSide: pref, alignment: .center, bounds: bounds)
            #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(pop.frame),
                    "\(name): popover frame \(pop.frame) with arrow \(pop.arrowDirection) protrudes outside \(bounds)")
        }
    }
}
