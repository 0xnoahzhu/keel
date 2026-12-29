import AppKit
import Metal
import ObjectiveC
import QuartzCore
@testable import KeelUI

/// Captures real macOS 27 Liquid Glass in an off-screen window that never comes to any screen, using `CARenderer` into a Metal
/// texture of this process (`Stage.swift` from the glass sample, `A132`). Never reads a screen and asks macOS for no permission.
@MainActor
enum GlassStage {
    static var isActive = false
    private static var isPrepared = false

    static func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        OffscreenRenderer.prepareHeadlessApplication()

        // Report active only while a `GlassStage` capture is running, so other tests in the process see no change.
        let activeSel = #selector(getter: NSApplication.isActive)
        if let original = implementation(NSApplication.self, activeSel, as: (@convention(c) (NSApplication, Selector) -> Bool).self) {
            let activeBlock: @convention(block) @MainActor (NSApplication) -> Bool = { app in
                GlassStage.isActive ? true : original(app, activeSel)
            }
            swap(NSApplication.self, activeSel, activeBlock)
        }

        for sel in [#selector(getter: NSApplication.keyWindow), #selector(getter: NSApplication.mainWindow)] {
            guard let original = implementation(NSApplication.self, sel, as: (@convention(c) (NSApplication, Selector) -> NSWindow?).self) else { continue }
            let winBlock: @convention(block) @MainActor (NSApplication) -> NSWindow? = { app in
                if GlassStage.isActive, let front = GlassHiddenWindow.front { return front }
                return original(app, sel)
            }
            swap(NSApplication.self, sel, winBlock)
        }

        // An off-screen window has no display link of its own; fall back to the screen's display link when nil.
        for cls in [NSView.self as AnyClass, NSWindow.self as AnyClass] {
            let sel = NSSelectorFromString("displayLinkWithTarget:selector:")
            guard let original = implementation(cls, sel, as: (@convention(c) (AnyObject, Selector, AnyObject, Selector) -> AnyObject?).self) else { continue }
            let linkBlock: @convention(block) @MainActor (AnyObject, AnyObject, Selector) -> AnyObject? = { obj, target, action in
                if GlassStage.isActive {
                    return NSScreen.screens.first?.displayLink(target: target, selector: action) ?? original(obj, sel, target, action)
                }
                return original(obj, sel, target, action)
            }
            swap(cls, sel, linkBlock)
        }
    }

    static func withActiveStage<T>(_ body: () throws -> T) rethrows -> T {
        prepare()
        let previous = isActive
        isActive = true
        defer { isActive = previous }
        return try body()
    }

    /// A test turns the run loop itself and has to come back from it: `EventDelivery` starts its endless loop only afterwards.
    private(set) static var isPumping = false

    /// Pumps the run loop so AppKit layout, layer commits, and `NSGlassEffectView` setup complete.
    static func pass(_ seconds: Double) {
        isPumping = true
        defer { isPumping = false }
        let end = CACurrentMediaTime() + seconds
        repeat {
            let slice = min(0.004, max(0.001, end - CACurrentMediaTime()))
            if let event = NSApp.nextEvent(
                matching: .any,
                until: Date(timeIntervalSinceNow: slice),
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
            }
            CATransaction.flush()
        } while CACurrentMediaTime() < end
    }

    private static func implementation<Fn>(_ cls: AnyClass, _ sel: Selector, as type: Fn.Type) -> Fn? {
        class_getInstanceMethod(cls, sel).map { unsafeBitCast(method_getImplementation($0), to: type) }
    }

    private static func swap(_ cls: AnyClass, _ sel: Selector, _ block: Any) {
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        let imp = imp_implementationWithBlock(block)
        if !class_addMethod(cls, sel, imp, method_getTypeEncoding(method)) {
            method_setImplementation(method, imp)
        }
    }
}

/// A window that never appears on any screen yet reports itself visible and active so real `NSGlassEffectView` layers render.
@MainActor
final class GlassHiddenWindow: NSWindow {
    nonisolated(unsafe) static weak var front: GlassHiddenWindow?
    var pretendsActive = true
    var fakedScale: CGFloat = 2
    private var pretendsVisible = true

    init(size: NSSize, dark: Bool) {
        GlassStage.prepare()
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        alphaValue = 0
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        colorSpace = .sRGB
        animationBehavior = .none
        GlassHiddenWindow.front = self
        setVisibleMark(true)
    }

    func finish() {
        pretendsVisible = false
        setVisibleMark(false)
        if GlassHiddenWindow.front === self { GlassHiddenWindow.front = nil }
        contentView = nil
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { pretendsActive && GlassStage.isActive }
    override var isMainWindow: Bool { pretendsActive && GlassStage.isActive }
    override var isVisible: Bool { pretendsVisible }
    override var occlusionState: NSWindow.OcclusionState { pretendsVisible ? .visible : [] }
    override var backingScaleFactor: CGFloat { fakedScale }

    @objc func _hasActiveAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func _hasKeyAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func _hasMainAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func hasKeyAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func hasMainAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func _reallyIsVisible() -> Bool { pretendsVisible }
    @objc func _isEffectivelyVisible() -> Bool { pretendsVisible }

    /// What the window server reports: must stay `false` so nothing ever appears on the owner's screen.
    var isOnScreen: Bool {
        (NSWindow.windowNumbers(options: []) ?? []).contains { $0.intValue == windowNumber }
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
    /// macOS hangs the list of its AutoFill on the window of an edited field (`SPRoundedWindow`), and a child that is ordered in takes
    /// its parent onto the screen with it (`A234`). This window takes no child: neither appears on the owner's screen.
    override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
        childWin.orderOut(nil)
    }

    private func setVisibleMark(_ visible: Bool) {
        let sel = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(self, sel, visible)
    }
}

/// Renders a layer tree with real macOS 27 `NSGlassEffectView` layers into an off-screen Metal texture via `CARenderer`.
@MainActor
enum GlassCamera {
    private static let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private static let queue: MTLCommandQueue? = device?.makeCommandQueue()

    static func photo(_ view: NSView, scale: CGFloat = 2, at time: CFTimeInterval? = nil) -> GlassPixels? {
        guard let device, let queue else { return nil }
        view.window?.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        guard let layer = view.layer, view.bounds.width >= 1, view.bounds.height >= 1 else { return nil }

        let size = view.bounds.size
        let pixelW = max(1, Int((size.width * scale).rounded()))
        let pixelH = max(1, Int((size.height * scale).rounded()))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pixelW,
            height: pixelH,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let renderer = CARenderer(
            mtlTexture: texture,
            options: [
                kCARendererMetalCommandQueue: queue,
                kCARendererColorSpace: srgb
            ]
        )

        let above = layer.superlayer
        let index = above?.sublayers?.firstIndex(of: layer)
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

        renderer.beginFrame(atTime: time ?? CACurrentMediaTime(), timeStamp: nil)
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
        if let above, let index {
            above.insertSublayer(layer, at: UInt32(min(index, above.sublayers?.count ?? 0)))
        }
        CATransaction.commit()

        return GlassPixels(texture: texture, scale: scale, flipped: true)
    }
}

/// Captured sRGB BGRA pixels (origin at top-left, matching flipped `KeelFlippedView` coordinates).
struct GlassPixels {
    let width: Int
    let height: Int
    let scale: CGFloat
    let bytes: [UInt8]

    init(texture: MTLTexture, scale: CGFloat, flipped: Bool) {
        let w = texture.width
        let h = texture.height
        var read = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&read, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        if flipped {
            var inverted = [UInt8](repeating: 0, count: w * h * 4)
            for y in 0..<h {
                let src = (h - 1 - y) * w * 4
                let dst = y * w * 4
                inverted.replaceSubrange(dst..<(dst + w * 4), with: read[src..<(src + w * 4)])
            }
            read = inverted
        }
        self.width = w
        self.height = h
        self.scale = scale
        self.bytes = read
    }

    func pixelColor(x: Int, y: Int) -> (r: Double, g: Double, b: Double) {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        let i = (cy * width + cx) * 4
        return (Double(bytes[i + 2]), Double(bytes[i + 1]), Double(bytes[i]))
    }

    /// Samples the pixel at point coordinates `(x, y)` (top-left origin).
    func color(atPointX x: CGFloat, y: CGFloat) -> (r: Double, g: Double, b: Double) {
        pixelColor(x: Int((x * scale).rounded()), y: Int((y * scale).rounded()))
    }

    /// Mean absolute RGB channel difference between two captures inside `rect` (in points).
    func meanDifference(from other: GlassPixels, in rect: CGRect) -> Double {
        let x0 = max(0, Int((rect.minX * scale).rounded(.down)))
        let x1 = min(min(width, other.width), Int((rect.maxX * scale).rounded(.up)))
        let y0 = max(0, Int((rect.minY * scale).rounded(.down)))
        let y1 = min(min(height, other.height), Int((rect.maxY * scale).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return 0 }
        var sum = 0.0
        var count = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let a = pixelColor(x: x, y: y)
                let b = other.pixelColor(x: x, y: y)
                sum += (abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b)) / 3.0
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    /// Peak absolute RGB channel difference between two captures inside `rect` (in points).
    func maxDifference(from other: GlassPixels, in rect: CGRect) -> Double {
        let x0 = max(0, Int((rect.minX * scale).rounded(.down)))
        let x1 = min(min(width, other.width), Int((rect.maxX * scale).rounded(.up)))
        let y0 = max(0, Int((rect.minY * scale).rounded(.down)))
        let y1 = min(min(height, other.height), Int((rect.maxY * scale).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return 0 }
        var peak = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let a = pixelColor(x: x, y: y)
                let b = other.pixelColor(x: x, y: y)
                peak = max(peak, abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
            }
        }
        return peak
    }

    func write(to url: URL) throws {
        var copy = bytes
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &copy,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let image = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return
        }
        try png.write(to: url)
    }
}
