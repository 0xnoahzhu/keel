import AppKit
import KeelCore
@testable import KeelUI
import Metal
import ObjectiveC
import QuartzCore
import Testing

// MARK: - Hidden Window & CARenderer Camera (adapted from sample/Sources/Stage.swift)

@MainActor
private enum LayerGlassStage {
    static var pretendActiveOverride: Bool?
    private static var isPrepared = false

    static func prepare() {
        OffscreenRenderer.prepareHeadlessApplication()
        guard !isPrepared else { return }
        isPrepared = true
        let sel = #selector(getter: NSApplication.isActive)
        if let m = class_getInstanceMethod(NSApplication.self, sel) {
            let orig = unsafeBitCast(
                method_getImplementation(m),
                to: (@convention(c) (AnyObject, Selector) -> Bool).self
            )
            let block: @convention(block) (AnyObject) -> Bool = { obj in
                MainActor.assumeIsolated {
                    LayerGlassStage.pretendActiveOverride ?? orig(obj, sel)
                }
            }
            let imp = imp_implementationWithBlock(block)
            if !class_addMethod(NSApplication.self, sel, imp, method_getTypeEncoding(m)) {
                method_setImplementation(m, imp)
            }
        }
    }

    static func pass(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let event = NSApp.nextEvent(
                matching: .any,
                until: min(end, Date().addingTimeInterval(0.004)),
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
            }
            CATransaction.flush()
        } while Date() < end
    }
}

@MainActor
private final class LayerGlassHiddenWindow: NSWindow {
    var pretendsKey = true
    var pretendsActiveAppearance = true

    init(
        size: NSSize,
        dark: Bool,
        style: NSWindow.StyleMask = [.borderless],
        isOpaque: Bool = true
    ) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        self.isOpaque = isOpaque
        backgroundColor = isOpaque ? .windowBackgroundColor : .clear
        alphaValue = 0
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        colorSpace = .sRGB
        animationBehavior = .none
        markVisible()
    }

    override var canBecomeKey: Bool { pretendsKey }
    override var canBecomeMain: Bool { pretendsKey }
    override var isKeyWindow: Bool { pretendsKey }
    override var isMainWindow: Bool { pretendsKey }
    override var isVisible: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { .visible }
    override var backingScaleFactor: CGFloat { 2 }

    @objc func _hasActiveAppearance() -> Bool { pretendsActiveAppearance }
    @objc func _hasKeyAppearance() -> Bool { pretendsKey }
    @objc func _hasMainAppearance() -> Bool { pretendsKey }
    @objc func hasKeyAppearance() -> Bool { pretendsKey }
    @objc func hasMainAppearance() -> Bool { pretendsKey }
    @objc func _reallyIsVisible() -> Bool { true }
    @objc func _isEffectivelyVisible() -> Bool { true }

    private func markVisible() {
        let sel = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(self, sel, true)
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
}

@MainActor
private struct LayerGlassPixels {
    let width: Int
    let height: Int
    let scale: CGFloat
    let bytes: [UInt8] // BGRA premultiplied, top-down

    init(_ texture: MTLTexture, scale: CGFloat) {
        let w = texture.width
        let h = texture.height
        var raw = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&raw, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var flipped = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let src = (h - 1 - y) * w * 4
            flipped.replaceSubrange(y * w * 4..<(y + 1) * w * 4, with: raw[src..<src + w * 4])
        }
        self.width = w
        self.height = h
        self.scale = scale
        self.bytes = flipped
    }

    func rgb(pixelX: Int, pixelY: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        let cx = min(max(pixelX, 0), width - 1)
        let cy = min(max(pixelY, 0), height - 1)
        let i = (cy * width + cx) * 4
        return (Double(bytes[i + 2]), Double(bytes[i + 1]), Double(bytes[i]), Double(bytes[i + 3]))
    }

    static func luminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = c / 255.0
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func contrast(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double)) -> Double {
        let la = luminance(r: a.r, g: a.g, b: a.b)
        let lb = luminance(r: b.r, g: b.g, b: b.b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Worst-case (minimum) contrast of `textColor` (composited onto each backdrop pixel when translucent) across `rect` (points, y down).
    func minContrast(inPointRect rect: CGRect, against textColor: NSColor, appearance: NSAppearance.Name) -> (min: Double, mean: Double, worstRGB: (Int, Int, Int)) {
        var fg = (r: 255.0, g: 255.0, b: 255.0, a: 1.0)
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            let c = textColor.usingColorSpace(.sRGB) ?? textColor
            fg = (Double(c.redComponent * 255), Double(c.greenComponent * 255), Double(c.blueComponent * 255), Double(c.alphaComponent))
        }
        let x0 = max(0, Int((rect.minX * scale).rounded(.up)))
        let x1 = min(width - 1, Int((rect.maxX * scale).rounded(.down)))
        let y0 = max(0, Int((rect.minY * scale).rounded(.up)))
        let y1 = min(height - 1, Int((rect.maxY * scale).rounded(.down)))
        var worst = Double.greatestFiniteMagnitude
        var worstColor = (0, 0, 0)
        var sum = 0.0
        var count = 0
        for y in stride(from: y0, through: y1, by: 2) {
            for x in stride(from: x0, through: x1, by: 2) {
                let p = rgb(pixelX: x, pixelY: y)
                let blendedFg = (
                    r: fg.r * fg.a + p.r * (1 - fg.a),
                    g: fg.g * fg.a + p.g * (1 - fg.a),
                    b: fg.b * fg.a + p.b * (1 - fg.a)
                )
                let cr = Self.contrast(blendedFg, (p.r, p.g, p.b))
                if cr < worst {
                    worst = cr
                    worstColor = (Int(p.r.rounded()), Int(p.g.rounded()), Int(p.b.rounded()))
                }
                sum += cr
                count += 1
            }
        }
        return (worst, count > 0 ? sum / Double(count) : 0, worstColor)
    }

    func writePNG(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var copy = bytes
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &copy,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let cg = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            return
        }
        try data.write(to: url)
    }
}

@MainActor
private enum LayerGlassCamera {
    static func photo(_ view: NSView, scale: CGFloat = 2) throws -> LayerGlassPixels {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw NSError(domain: "LayerGlassCamera", code: 1)
        }
        view.window?.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        view.wantsLayer = true
        guard let layer = view.layer else {
            throw NSError(domain: "LayerGlassCamera", code: 2)
        }
        let size = view.bounds.size
        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: max(1, Int((size.width * scale).rounded())),
            height: max(1, Int((size.height * scale).rounded())),
            mipmapped: false
        )
        td.usage = [.renderTarget, .shaderRead, .shaderWrite]
        td.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: td),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw NSError(domain: "LayerGlassCamera", code: 3)
        }
        let renderer = CARenderer(
            mtlTexture: texture,
            options: [kCARendererMetalCommandQueue: queue, kCARendererColorSpace: space]
        )
        let superlayer = layer.superlayer
        let sublayerIndex = superlayer?.sublayers?.firstIndex(of: layer)
        let saved = (layer.anchorPoint, layer.position, layer.transform)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.layer = layer
        renderer.bounds = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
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
        if let superlayer, let sublayerIndex {
            superlayer.insertSublayer(layer, at: UInt32(min(sublayerIndex, superlayer.sublayers?.count ?? 0)))
        }
        CATransaction.commit()
        return LayerGlassPixels(texture, scale: scale)
    }
}

/// High-contrast bright chart backdrop: bright green/red/amber candles and a bright horizontal bar behind glass.
@MainActor
private final class BrightChartBackdropView: NSView {
    let isDark: Bool
    let isPureWhite: Bool

    init(frame: NSRect, isDark: Bool, isPureWhite: Bool = false) {
        self.isDark = isDark
        self.isPureWhite = isPureWhite
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isPureWhite {
            NSColor.white.setFill()
            bounds.fill()
            return
        }
        let bg = isDark ? KeelTheme.srgb(0x16, 0x16, 0x1C) : KeelTheme.srgb(0xFF, 0xFF, 0xFF)
        bg.setFill()
        bounds.fill()

        let green = isDark ? KeelTheme.srgb(0x4C, 0xC4, 0x7F) : KeelTheme.srgb(0x1E, 0x84, 0x49)
        let red = isDark ? KeelTheme.srgb(0xF2, 0x76, 0x6B) : KeelTheme.srgb(0xC0, 0x39, 0x2B)
        let bright = isDark ? KeelTheme.srgb(0xFF, 0xFF, 0xFF) : KeelTheme.srgb(0x1D, 0x1D, 0x1F)
        let amber = KeelTheme.srgb(0xF5, 0xB8, 0x41)

        var x: CGFloat = 12
        var i = 0
        while x < bounds.width - 12 {
            let color = (i % 3 == 0) ? green : (i % 3 == 1 ? red : amber)
            color.setFill()
            let top: CGFloat = 16 + CGFloat((i * 19) % 70)
            let h: CGFloat = 70 + CGFloat((i * 23) % 80)
            NSRect(x: x, y: top, width: 10, height: h).fill()
            NSRect(x: x + 4, y: max(6, top - 18), width: 2, height: h + 36).fill()
            x += 16
            i += 1
        }
        bright.setFill()
        NSRect(x: 0, y: bounds.midY - 12, width: bounds.width, height: 24).fill()
    }
}

@MainActor
private func descendants<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
    var result: [T] = []
    func walk(_ v: NSView) {
        if let match = v as? T { result.append(match) }
        v.subviews.forEach(walk)
    }
    walk(root)
    return result
}

@Suite("Step A134 — Real Liquid Glass Layer Surfaces & Main Buttons")
@MainActor
struct LayerGlassA134Tests {
    private static var cameraDir: URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine/glass-camera")
    }

    @Test("KeelLayerSurfaceView uses real NSGlassEffectView, melts popover arrows in a container, and falls back to plain in all six cases")
    func layerSurfaceGlassAndPlainFallback() throws {
        LayerGlassStage.prepare()
        LayerGlassStage.pretendActiveOverride = true
        defer { LayerGlassStage.pretendActiveOverride = nil }

        // 1. Without a window -> plain, zero NSGlassEffectView in subtree
        let surface = KeelLayerSurfaceView(kind: .popover, theme: .default)
        surface.place(in: CGRect(x: 0, y: 0, width: 240, height: 140), card: CGRect(x: 0, y: 9, width: 240, height: 131), radius: 14, arrow: .init(side: .top, center: 60), theme: .default)
        #expect(surface.isPlain)
        #expect(descendants(of: NSGlassEffectView.self, in: surface).isEmpty)
        #expect(descendants(of: NSVisualEffectView.self, in: surface).isEmpty)
        #expect(surface.hitTest(CGPoint(x: 50, y: 50)) == nil)
        #expect(surface.accessibilityChildren()?.isEmpty == true)

        // 2. Inside a window with an arrow -> NSGlassEffectContainerView melting card + 12x12 arrow dot
        let win = LayerGlassHiddenWindow(size: NSSize(width: 400, height: 300), dark: true)
        let host = KeelFlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        win.contentView = host
        host.addSubview(surface)
        surface.place(in: CGRect(x: 40, y: 40, width: 240, height: 140), card: CGRect(x: 0, y: 9, width: 240, height: 131), radius: 14, arrow: .init(side: .top, center: 60), theme: .default)
        #expect(!surface.isPlain)
        let containers = descendants(of: NSGlassEffectContainerView.self, in: surface)
        let glasses = descendants(of: NSGlassEffectView.self, in: surface)
        #expect(containers.count == 1)
        #expect(glasses.count == 2)
        #expect(glasses.contains { $0.frame.size == CGSize(width: 12, height: 12) && $0.cornerRadius == 6 })
        #expect(descendants(of: NSVisualEffectView.self, in: surface).isEmpty)

        // 3. Without an arrow -> bare NSGlassEffectView, NO container
        let menuSurface = KeelLayerSurfaceView(kind: .menu, theme: .default)
        host.addSubview(menuSurface)
        menuSurface.place(in: CGRect(x: 40, y: 200, width: 180, height: 80), card: CGRect(x: 0, y: 0, width: 180, height: 80), radius: 13, theme: .default)
        #expect(!menuSurface.isPlain)
        #expect(descendants(of: NSGlassEffectContainerView.self, in: menuSurface).isEmpty)
        #expect(descendants(of: NSGlassEffectView.self, in: menuSurface).count == 1)

        // 4. Opaque sheet (kind == nil) -> always plain, never glass
        let sheetSurface = KeelLayerSurfaceView(kind: nil, theme: .default)
        host.addSubview(sheetSurface)
        sheetSurface.place(in: host.bounds, card: CGRect(x: 60, y: 60, width: 200, height: 120), radius: 16, theme: .default)
        #expect(sheetSurface.isPlain)
        #expect(descendants(of: NSGlassEffectView.self, in: sheetSurface).isEmpty)

        // 5. Reduce Transparency, Increase Contrast, and onGlass -> plain & glass views removed
        for plainTheme in [
            KeelTheme(reduceTransparency: true),
            KeelTheme(increaseContrast: true),
            KeelTheme.default.onGlass
        ] {
            surface.place(in: CGRect(x: 40, y: 40, width: 240, height: 140), card: CGRect(x: 0, y: 9, width: 240, height: 131), radius: 14, arrow: .init(side: .top, center: 60), theme: plainTheme)
            #expect(surface.isPlain)
            #expect(descendants(of: NSGlassEffectView.self, in: surface).isEmpty)
            #expect(descendants(of: NSGlassEffectContainerView.self, in: surface).isEmpty)
        }

        // 6. OffscreenRenderer while still inside a window -> removes glass cleanly before cacheDisplay
        surface.place(in: CGRect(x: 40, y: 40, width: 240, height: 140), card: CGRect(x: 0, y: 9, width: 240, height: 131), radius: 14, arrow: .init(side: .top, center: 60), theme: .default)
        #expect(!surface.isPlain)
        let rep = try OffscreenRenderer.renderBitmap(view: host, size: host.bounds.size, appearance: .darkAqua)
        #expect(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
    }

    @Test("Popovers, menus, and alerts keep >= 4.5:1 text contrast over bright charts, over white, in non-key panels, and in transparent windows")
    func contrastAndRealGlassCamera() throws {
        LayerGlassStage.prepare()
        LayerGlassStage.pretendActiveOverride = true
        defer { LayerGlassStage.pretendActiveOverride = nil }

        let theme = KeelTheme.default
        var logLines: [String] = []

        for dark in [true, false] {
            let word = dark ? "dark" : "light"
            let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua

            // A. Popover over bright chart (and over pure white in light mode) — measure bare glass backdrop inside card (content hidden)
            for isWhite in (dark ? [false] : [false, true]) {
                let win = LayerGlassHiddenWindow(size: NSSize(width: 420, height: 240), dark: dark)
                let bg = BrightChartBackdropView(frame: NSRect(x: 0, y: 0, width: 420, height: 240), isDark: dark, isPureWhite: isWhite)
                win.contentView = bg
                let content = KeelFlippedView()
                let popover = KeelPopoverView(contentView: content, arrowDirection: .top, arrowCenterOffset: 80, theme: theme)
                popover.frame = CGRect(x: 40, y: 36, width: 340, height: 169)
                bg.addSubview(popover)
                bg.layoutSubtreeIfNeeded()
                LayerGlassStage.pass(0.15)

                let pic = try LayerGlassCamera.photo(bg)
                let sample = CGRect(x: 56, y: 60, width: 308, height: 130)
                let ink = pic.minContrast(inPointRect: sample, against: theme.glassInk, appearance: appearance)
                let menu = pic.minContrast(inPointRect: sample, against: theme.menuText, appearance: appearance)
                let sec = pic.minContrast(inPointRect: sample, against: theme.glassSecondaryInk, appearance: appearance)
                logLines.append("popover \(word) \(isWhite ? "white" : "chart"): ink=\(String(format: "%.2f", ink.min)) menu=\(String(format: "%.2f", menu.min)) sec=\(String(format: "%.2f", sec.min)) worst=\(ink.worstRGB)")
                #expect(ink.min >= 4.5, "popover \(word) \(isWhite ? "white" : "chart") ink contrast \(ink.min) < 4.5")
                #expect(menu.min >= 4.5, "popover \(word) \(isWhite ? "white" : "chart") menu contrast \(menu.min) < 4.5")

                // Now add real readable content & plain button on the popover and photograph for visual review
                let words = KeelPaintView(frame: CGRect(x: 0, y: 0, width: 320, height: 70))
                words.wantsLayer = true
                words.onDraw = { _ in
                    KeelTypography.drawSingleLine("Margin Outlook", in: CGRect(x: 12, y: 10, width: 280, height: 20), font: KeelTypography.font(.headline), color: theme.glassInk, alignment: .left)
                    KeelTypography.drawSingleLine("Excess Liquidity $112,480 \u{00B7} Cushion 39.6%", in: CGRect(x: 12, y: 36, width: 290, height: 18), font: KeelTypography.font(.subheadline), color: theme.glassSecondaryInk, alignment: .left)
                }
                let plainBtn = KeelButton(title: "Done", role: .primary, size: .small, theme: theme.onGlass)
                plainBtn.glass = .tinted // must stay plain on glass (no glass on glass)
                plainBtn.frame = CGRect(x: 12, y: 80, width: 64, height: 22)
                content.addSubview(words)
                content.addSubview(plainBtn)
                bg.layoutSubtreeIfNeeded()
                LayerGlassStage.pass(0.1)
                let btnBody = descendants(of: KeelGlassBody.self, in: plainBtn).first
                #expect(btnBody?.isPlain == true, "button on popover must stay plain (no glass on glass)")
                try LayerGlassCamera.photo(bg).writePNG(
                    to: Self.cameraDir.appendingPathComponent("popover-\(word)-\(isWhite ? "white" : "chart").png")
                )
            }

            // B. All four arrow directions melted into card
            let arrowWin = LayerGlassHiddenWindow(size: NSSize(width: 560, height: 340), dark: dark)
            let arrowBg = BrightChartBackdropView(frame: NSRect(x: 0, y: 0, width: 560, height: 340), isDark: dark)
            arrowWin.contentView = arrowBg
            let specs: [(KeelPopoverSide, CGRect, CGFloat, String)] = [
                (.top, CGRect(x: 30, y: 24, width: 220, height: 120), 60, "Arrow Top"),
                (.bottom, CGRect(x: 300, y: 24, width: 220, height: 120), 140, "Arrow Bottom"),
                (.left, CGRect(x: 30, y: 184, width: 220, height: 120), 40, "Arrow Left"),
                (.right, CGRect(x: 300, y: 184, width: 220, height: 120), 80, "Arrow Right")
            ]
            for (side, frame, offset, title) in specs {
                let inner = KeelPaintView()
                inner.wantsLayer = true
                inner.onDraw = { rect in
                    KeelTypography.drawSingleLine(title, in: CGRect(x: 12, y: 14, width: max(0, rect.width - 24), height: 20), font: KeelTypography.font(.headline), color: theme.glassInk, alignment: .left)
                }
                let pop = KeelPopoverView(contentView: inner, arrowDirection: side, arrowCenterOffset: offset, theme: theme)
                pop.frame = frame
                arrowBg.addSubview(pop)
            }
            arrowBg.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.15)
            try LayerGlassCamera.photo(arrowBg).writePNG(to: Self.cameraDir.appendingPathComponent("arrows-4sides-\(word).png"))

            // C. Menu & Confirmation Alert over bright chart
            let menuWin = LayerGlassHiddenWindow(size: NSSize(width: 620, height: 300), dark: dark)
            let menuBg = BrightChartBackdropView(frame: NSRect(x: 0, y: 0, width: 620, height: 300), isDark: dark)
            menuWin.contentView = menuBg
            let menuView = KeelMenuView(
                rows: [
                    .header("NVDA"),
                    .item(.init(id: "buy", title: "Buy\u{2026}", shortcutText: "B")),
                    .item(.init(id: "sell", title: "Sell\u{2026}", shortcutText: "S")),
                    .separator,
                    .item(.init(id: "alert", title: "New Alert\u{2026}", isChecked: true)),
                    .item(.init(id: "cancel", title: "Remove from List", isDestructive: true))
                ],
                highlightedRowIndex: 1,
                theme: theme
            )
            let mSize = menuView.intrinsicContentSize
            menuView.frame = CGRect(x: 24, y: 30, width: mSize.width, height: mSize.height)
            menuBg.addSubview(menuView)

            let alertOverlay = ConfirmationAlertOverlay(
                kind: .cancelSingleOrder(orderId: "ord-1"),
                title: "Cancel this order?",
                message: "Sell 600 NVDA, stop 172.00, good till cancelled.",
                buttons: [
                    AlertButtonSpec(id: "keep", title: "Keep Order", role: .cancel),
                    AlertButtonSpec(id: "cancelOrder", title: "Cancel Order", role: .destructive)
                ],
                suppressionLabel: "Do not ask again today",
                isSuppressionChecked: false
            )
            let alertHost = KeelFlippedView(frame: CGRect(x: 250, y: 0, width: 370, height: 300))
            let alertView = KeelConfirmationAlertView(overlay: alertOverlay, theme: theme)
            alertView.frame = alertHost.bounds
            alertHost.addSubview(alertView)
            menuBg.addSubview(alertHost)
            menuBg.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.15)
            try LayerGlassCamera.photo(menuBg).writePNG(to: Self.cameraDir.appendingPathComponent("menu-and-alert-\(word).png"))

            // D. Non-key window (cannot become key, like floating Peek panel)
            let nonKeyWin = LayerGlassHiddenWindow(size: NSSize(width: 280, height: 180), dark: dark, style: [.borderless, .nonactivatingPanel])
            nonKeyWin.pretendsKey = false
            nonKeyWin.pretendsActiveAppearance = false
            let nonKeyBg = BrightChartBackdropView(frame: NSRect(x: 0, y: 0, width: 280, height: 180), isDark: dark)
            nonKeyWin.contentView = nonKeyBg
            let nonKeyPop = KeelPopoverView(contentView: KeelFlippedView(), arrowDirection: .top, arrowCenterOffset: 80, theme: theme)
            nonKeyPop.frame = CGRect(x: 30, y: 24, width: 220, height: 132)
            nonKeyBg.addSubview(nonKeyPop)
            nonKeyBg.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.15)
            let nonKeyPic = try LayerGlassCamera.photo(nonKeyBg)
            let nonKeyInk = nonKeyPic.minContrast(inPointRect: CGRect(x: 46, y: 48, width: 188, height: 92), against: theme.glassInk, appearance: appearance)
            logLines.append("non-key popover \(word): ink=\(String(format: "%.2f", nonKeyInk.min)) worst=\(nonKeyInk.worstRGB)")
            #expect(nonKeyInk.min >= 4.5, "non-key popover \(word) ink contrast \(nonKeyInk.min) < 4.5")
            try nonKeyPic.writePNG(to: Self.cameraDir.appendingPathComponent("nonkey-popover-\(word).png"))

            // E. Transparent child window (like SettingsPopoverWindow)
            let clearWin = LayerGlassHiddenWindow(size: NSSize(width: 280, height: 170), dark: dark, isOpaque: false)
            let clearRoot = KeelFlippedView(frame: NSRect(x: 0, y: 0, width: 280, height: 170))
            clearRoot.wantsLayer = true
            clearWin.contentView = clearRoot
            let clearPop = KeelPopoverView(contentView: KeelFlippedView(), arrowDirection: .top, arrowCenterOffset: 44, theme: theme)
            clearPop.frame = CGRect(x: 0, y: 0, width: 280, height: 170)
            clearRoot.addSubview(clearPop)
            clearRoot.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.15)
            let clearPic = try LayerGlassCamera.photo(clearRoot)
            let clearInk = clearPic.minContrast(inPointRect: CGRect(x: 16, y: 24, width: 248, height: 126), against: theme.glassInk, appearance: appearance)
            logLines.append("transparent-window popover \(word): ink=\(String(format: "%.2f", clearInk.min)) worst=\(clearInk.worstRGB)")
            #expect(clearInk.min >= 4.5, "transparent-window popover \(word) ink contrast \(clearInk.min) < 4.5")
            try clearPic.writePNG(to: Self.cameraDir.appendingPathComponent("transparent-popover-\(word).png"))
        }

        // F. Real non-activating floating NSPanel (exact PeekFloatingPanel configuration) hosting KeelMenuView
        for dark in [true, false] {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 170),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.alphaValue = 0
            panel.isReleasedWhenClosed = false
            if let m = class_getInstanceMethod(NSWindow.self, NSSelectorFromString("_setVisible:")) {
                typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(method_getImplementation(m), to: Fn.self)(panel, NSSelectorFromString("_setVisible:"), true)
            }
            let bg = BrightChartBackdropView(frame: NSRect(x: 0, y: 0, width: 260, height: 170), isDark: dark)
            panel.contentView = bg
            let menu = KeelMenuView(
                rows: [
                    .item(.init(id: "buy", title: "Buy\u{2026}")),
                    .item(.init(id: "sell", title: "Sell\u{2026}")),
                    .separator,
                    .item(.init(id: "alert", title: "New Alert\u{2026}"))
                ],
                theme: theme
            )
            menu.frame = CGRect(x: 30, y: 20, width: 200, height: 120)
            bg.addSubview(menu)
            bg.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.15)
            // Measure backdrop contrast in a blank area of the menu
            let menuBlank = KeelMenuView(rows: [], theme: theme)
            menuBlank.frame = CGRect(x: 30, y: 20, width: 200, height: 120)
            bg.addSubview(menuBlank)
            bg.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.1)
            let picBlank = try LayerGlassCamera.photo(bg)
            let res = picBlank.minContrast(
                inPointRect: CGRect(x: 42, y: 32, width: 176, height: 96),
                against: theme.menuText,
                appearance: dark ? .darkAqua : .aqua
            )
            logLines.append("floating-panel menu \(dark ? "dark" : "light"): menuText=\(String(format: "%.2f", res.min)) worst=\(res.worstRGB)")
            #expect(res.min >= 4.5, "floating-panel menu \(dark ? "dark" : "light") contrast \(res.min) < 4.5")
            menuBlank.removeFromSuperview()
            try LayerGlassCamera.photo(bg).writePNG(
                to: Self.cameraDir.appendingPathComponent("floating-panel-menu-\(dark ? "dark" : "light").png")
            )
        }

        try FileManager.default.createDirectory(at: Self.cameraDir, withIntermediateDirectories: true)
        try logLines.joined(separator: "\n").write(to: Self.cameraDir.appendingPathComponent("contrast-report.txt"), atomically: true, encoding: .utf8)
    }

    @Test("KeelButton with .tinted uses tinted glass when enabled in front, plain fill when disabled or behind, and delivers clicks through glass")
    func tintedMainButtonStatesAndClicks() throws {
        LayerGlassStage.prepare()
        LayerGlassStage.pretendActiveOverride = true
        defer { LayerGlassStage.pretendActiveOverride = nil }

        for dark in [true, false] {
            let win = LayerGlassHiddenWindow(size: NSSize(width: 460, height: 84), dark: dark)
            let bg = KeelFlippedView(frame: NSRect(x: 0, y: 0, width: 460, height: 84))
            bg.wantsLayer = true
            bg.layer?.backgroundColor = (dark ? KeelTheme.srgb(0x1E, 0x1E, 0x24) : KeelTheme.srgb(0xF8, 0xF9, 0xF8)).cgColor
            win.contentView = bg

            let active = KeelButton(title: "Review Order", role: .primary, size: .medium, theme: .default)
            active.glass = .tinted
            active.frame = CGRect(x: 20, y: 28, width: 120, height: 24)

            let disabled = KeelButton(title: "Review Order", role: .primary, size: .medium, isEnabled: false, theme: .default)
            disabled.glass = .tinted
            disabled.frame = CGRect(x: 160, y: 28, width: 120, height: 24)

            let inactiveTheme = KeelTheme(isWindowInactive: true)
            let behind = KeelButton(title: "Review Order", role: .primary, size: .medium, theme: inactiveTheme)
            behind.glass = .tinted
            behind.frame = CGRect(x: 300, y: 28, width: 120, height: 24)

            [active, disabled, behind].forEach(bg.addSubview)
            bg.layoutSubtreeIfNeeded()
            LayerGlassStage.pass(0.15)

            let activeBody = try #require(descendants(of: KeelGlassBody.self, in: active).first)
            let disabledBody = try #require(descendants(of: KeelGlassBody.self, in: disabled).first)
            let behindBody = try #require(descendants(of: KeelGlassBody.self, in: behind).first)

            #expect(!activeBody.isPlain)
            #expect(descendants(of: NSGlassEffectView.self, in: active).count == 1)
            #expect(disabledBody.isPlain)
            #expect(descendants(of: NSGlassEffectView.self, in: disabled).isEmpty)
            #expect(behindBody.isPlain)
            #expect(descendants(of: NSGlassEffectView.self, in: behind).isEmpty)

            // Switching theme to Reduce Transparency / Increase Contrast turns active button plain
            active.theme = KeelTheme(reduceTransparency: true)
            #expect(activeBody.isPlain)
            active.theme = KeelTheme(increaseContrast: true)
            #expect(activeBody.isPlain)
            active.theme = .default
            #expect(!activeBody.isPlain)

            // Click in the middle of active button lands inside glass content and delivers action to KeelButton
            var clicks = 0
            active.onAction = { clicks += 1 }
            let midInWin = active.convert(CGPoint(x: active.bounds.midX, y: active.bounds.midY), to: nil)
            let hit = try #require(bg.hitTest(CGPoint(x: active.frame.midX, y: active.frame.midY)))
            #expect(hit.isDescendant(of: active))
            let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: midInWin, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: midInWin, modifierFlags: [], timestamp: 0.05, windowNumber: win.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
            hit.mouseDown(with: down)
            hit.mouseUp(with: up)
            #expect(clicks == 1)

            // Disabled button ignores clicks
            var disabledClicks = 0
            disabled.onAction = { disabledClicks += 1 }
            let dMid = disabled.convert(CGPoint(x: disabled.bounds.midX, y: disabled.bounds.midY), to: nil)
            let dHit = try #require(bg.hitTest(CGPoint(x: disabled.frame.midX, y: disabled.frame.midY)))
            let dDown = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: dMid, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1))
            let dUp = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: dMid, modifierFlags: [], timestamp: 0.05, windowNumber: win.windowNumber, context: nil, eventNumber: 4, clickCount: 1, pressure: 0))
            dHit.mouseDown(with: dDown)
            dHit.mouseUp(with: dUp)
            #expect(disabledClicks == 0)

            try LayerGlassCamera.photo(bg).writePNG(
                to: Self.cameraDir.appendingPathComponent("main-buttons-\(dark ? "dark" : "light").png")
            )
        }
    }

    @Test("Tinted glass button keeps full glass shadow without blanking ancestor subrect cacheDisplay")
    func tintedGlassButtonPreservesAncestorSubrectCacheDisplay() throws {
        final class Host: KeelFlippedView {
            override func draw(_ dirtyRect: NSRect) {
                KeelTypography.drawSingleLine(
                    "Saved in Cards",
                    in: CGRect(x: 518, y: 697, width: 160, height: 17),
                    font: KeelTypography.font(.body),
                    color: .white,
                    alignment: .left
                )
            }
        }
        let win = LayerGlassHiddenWindow(size: NSSize(width: 900, height: 740), dark: true)
        let host = Host(frame: NSRect(x: 0, y: 0, width: 900, height: 740))
        let btn = KeelButton(title: "Save\u{2026}", role: .primary, size: .medium, theme: .default)
        btn.glass = .tinted
        btn.frame = CGRect(x: 800, y: 694, width: 80, height: 24)
        host.addSubview(btn)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        LayerGlassStage.pass(0.05)

        let part = CGRect(x: 518, y: 682, width: 160, height: 48)
        let pic = try #require(host.bitmapImageRepForCachingDisplay(in: part))
        host.cacheDisplay(in: part, to: pic)
        var strongest: CGFloat = 0
        for x in 0..<pic.pixelsWide {
            for y in 0..<pic.pixelsHigh {
                if let c = pic.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    strongest = max(strongest, c.greenComponent * c.alphaComponent)
                }
            }
        }
        #expect(strongest > 0.8, "tinted glass button must not blank sibling subrect cacheDisplay (got \(strongest))")
    }
}
