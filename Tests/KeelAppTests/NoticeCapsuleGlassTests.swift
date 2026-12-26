import AppKit
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A135: "The Capsule of the Bell on Glass".
/// Verifies one shared `KeelGlassBody` between the bell and notice capsule, single-clock motion (5 moments out and 5 back),
/// replacement on the way, readability contrast over dark, light, and a bright chart via `GlassCamera`, narrow/ordinary/wide widths,
/// Reduce Motion, lock and account changes mid-motion, rim pointer/click handling, VoiceOver, and plain non-glass fallback.
/// One after the other: a test here waits on the wall clock, and the pictures of the others would hold the main thread meanwhile.
@Suite("A135: The capsule of the bell on glass", .serialized)
@MainActor
struct NoticeCapsuleGlassTests {
    // MARK: - Helpers

    private func glassViews(in view: NSView) -> [NSGlassEffectView] {
        var found: [NSGlassEffectView] = []
        if let glass = view as? NSGlassEffectView { found.append(glass) }
        for sub in view.subviews { found.append(contentsOf: glassViews(in: sub)) }
        return found
    }

    private func visibleGlassViewsCovering(_ rectInBar: CGRect, in bar: ToolbarBarView) -> [NSGlassEffectView] {
        glassViews(in: bar).filter { glass in
            guard !glass.isHiddenOrHasHiddenAncestor, glass.alphaValue > 0.001 else { return false }
            let frameInBar = glass.convert(glass.bounds, to: bar)
            return frameInBar.intersects(rectInBar)
        }
    }

    private func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ channel: Double) -> Double {
            let c = min(max(channel / 255.0, 0), 1)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    /// Samples sorted pixel luminances inside `rect` (in points) of a `GlassPixels` capture.
    private func sortedLuminances(in shot: GlassPixels, rect: CGRect) -> [Double] {
        let x0 = max(0, Int((rect.minX * shot.scale).rounded(.down)))
        let x1 = min(shot.width, Int((rect.maxX * shot.scale).rounded(.up)))
        let y0 = max(0, Int((rect.minY * shot.scale).rounded(.down)))
        let y1 = min(shot.height, Int((rect.maxY * shot.scale).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return [] }
        var values: [Double] = []
        values.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 {
            for x in x0..<x1 {
                let c = shot.pixelColor(x: x, y: y)
                values.append(relativeLuminance(r: c.r, g: c.g, b: c.b))
            }
        }
        values.sort()
        return values
    }

    private func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return sorted[idx]
    }

    /// Saves a cropped picture of the right side of the toolbar (capsule + bell + lock) when `KEEL_GLASS_PICTURES` is set
    /// or `.build/pictures-of-mine/camera` exists.
    private func saveCropIfRequested(_ shot: GlassPixels, crop: CGRect, name: String) throws {
        let envDir = ProcessInfo.processInfo.environment["KEEL_GLASS_PICTURES"]
        let defaultDir = ".build/pictures-of-mine/camera"
        let dir: String
        if let envDir, !envDir.isEmpty {
            dir = envDir
        } else if FileManager.default.fileExists(atPath: defaultDir) {
            dir = defaultDir
        } else {
            return
        }
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
        let x0 = max(0, Int((crop.minX * shot.scale).rounded(.down)))
        let y0 = max(0, Int((crop.minY * shot.scale).rounded(.down)))
        let x1 = min(shot.width, Int((crop.maxX * shot.scale).rounded(.up)))
        let y1 = min(shot.height, Int((crop.maxY * shot.scale).rounded(.up)))
        let w = max(1, x1 - x0)
        let h = max(1, y1 - y0)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for row in 0..<h {
            let srcStart = ((y0 + row) * shot.width + x0) * 4
            let dstStart = row * w * 4
            bytes.replaceSubrange(dstStart..<(dstStart + w * 4), with: shot.bytes[srcStart..<(srcStart + w * 4)])
        }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &bytes,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let image = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return
        }
        try png.write(to: url)
    }

    // MARK: - 1 & 2. Five Moments Out and Five Moments Back on a Test Clock (Dark & Light)

    @Test("Five moments out and five moments back on a test clock in dark and light: one glass body, unmoved bell, no word outside body",
          arguments: [true, false])
    func fiveMomentsOutAndBackDarkAndLight(dark: Bool) async throws {
        let storeClock = TestClock()
        let animClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let mode = dark ? "dark" : "light"
        try GlassStage.withActiveStage {
            let size = NSSize(width: 1440, height: 76)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            #expect(!window.isOnScreen)

            let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
            window.contentView = backdrop

            let controller = ToolbarController(store: store, theme: .default)
            let bar = controller.toolbarView
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)

            let initialBellFrame = bar.bellGroup.frame
            let initialBellAnchor = bar.bellButtonAnchor(in: backdrop)
            let cropRect = CGRect(x: max(0, initialBellFrame.maxX - 380), y: 2, width: 440, height: 64)

            // At rest: bell has its own 1 glass body, capsule has none.
            #expect(bar.bellGroup.showsGlassBody)
            #expect(!capsule.showsCapsuleSurface)
            #expect(visibleGlassViewsCovering(initialBellFrame, in: bar).count == 1)

            // Trigger a warning message with an action button (matches prototype "Not connected" with Reconnect).
            let notice = Notice(
                id: "test-warn",
                tone: .warning,
                symbolName: "wifi.slash",
                title: "Not connected",
                text: "since 1:52 PM \u{00B7} attempt 1",
                act: .reconnect,
                actTitle: "Reconnect",
                goal: .connection,
                stays: true
            )
            let room = initialBellFrame.maxX - bar.searchField.frame.maxX - 12
            capsule.show(notice, inRoom: room, isAnimated: true)
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.12)

            let expectedFullStageWidth = capsule.contentStageView.frame.width
            #expect(expectedFullStageWidth > 120)

            // 5 moments of the way out.
            let outFractions: [Double] = [0.0, 0.20, 0.45, 0.72, 1.0]
            var previousOutWidth: CGFloat = 0
            var elapsedOut: Double = 0
            for (index, frac) in outFractions.enumerated() {
                let targetElapsed = NoticeCapsuleView.openDuration * frac
                if targetElapsed > elapsedOut {
                    animClock.advance(seconds: targetElapsed - elapsedOut)
                    elapsedOut = targetElapsed
                }
                capsule.syncMotion()
                backdrop.layoutSubtreeIfNeeded()
                GlassStage.pass(0.08)

                // Exactly ONE visible glass body behind the bell (never 0, never 2, never glass on glass).
                let covering = visibleGlassViewsCovering(initialBellFrame, in: bar)
                #expect(covering.count == 1, "out moment \(index) (\(mode)): expected 1 glass body behind bell, got \(covering.count)")
                #expect(!bar.bellGroup.showsGlassBody)
                #expect(capsule.showsCapsuleSurface)
                #expect(glassViews(in: bar.bellGroup).isEmpty)
                #expect(glassViews(in: capsule.button).isEmpty)
                #expect(capsule.button.theme.isOnGlass)

                // Bell rectangle has not moved.
                #expect(bar.bellGroup.frame == initialBellFrame)
                #expect(bar.bellButtonAnchor(in: backdrop) == initialBellAnchor)
                #expect(abs(capsule.frame.maxX - initialBellFrame.maxX) <= 0.5)

                // Frame widens monotonically; corner matches half height; words keep full width and never escape body/bell edge.
                #expect(capsule.currentWidth >= previousOutWidth - 0.01)
                previousOutWidth = capsule.currentWidth
                #expect(abs(capsule.currentCornerRadius - min(capsule.currentWidth, capsule.frame.height) * 0.5) <= 0.01)
                #expect(abs(capsule.contentStageView.frame.width - expectedFullStageWidth) <= 0.01, "words must stay at full width")
                #expect(capsule.contentClipView.frame.maxX <= capsule.bounds.width - capsule.bellWidth + 0.01, "no word may enter the bell or leave the body")
                #expect(capsule.contentClipView.frame.maxX <= capsule.glassBody.frame.maxX + 0.01)

                let shot = try #require(GlassCamera.photo(backdrop, scale: 2))
                try saveCropIfRequested(shot, crop: cropRect, name: "notice-out-\(index)-\(mode).png")
            }
            #expect(!capsule.isAnimating)
            #expect(abs(capsule.currentWidth - capsule.targetWidth) <= 0.5)

            // Start the way back into the bell.
            capsule.show(nil, inRoom: nil, isAnimated: true)
            backdrop.layoutSubtreeIfNeeded()

            // 5 moments of the way back.
            let backFractions: [Double] = [0.0, 0.25, 0.50, 0.78, 1.0]
            var previousBackWidth = capsule.currentWidth + 1
            var elapsedBack: Double = 0
            for (index, frac) in backFractions.enumerated() {
                let targetElapsed = NoticeCapsuleView.closeDuration * frac
                if targetElapsed > elapsedBack {
                    animClock.advance(seconds: targetElapsed - elapsedBack)
                    elapsedBack = targetElapsed
                }
                capsule.syncMotion()
                backdrop.layoutSubtreeIfNeeded()
                GlassStage.pass(0.08)

                // Always exactly 1 visible glass body behind the bell (capsule on 0..3, handed back to bell on 4).
                let covering = visibleGlassViewsCovering(initialBellFrame, in: bar)
                #expect(covering.count == 1, "back moment \(index) (\(mode)): expected 1 glass body behind bell, got \(covering.count)")
                #expect(bar.bellGroup.frame == initialBellFrame)
                #expect(bar.bellButtonAnchor(in: backdrop) == initialBellAnchor)

                if frac < 1.0 {
                    #expect(!bar.bellGroup.showsGlassBody)
                    #expect(capsule.showsCapsuleSurface)
                    #expect(capsule.currentWidth <= previousBackWidth + 0.01)
                    previousBackWidth = capsule.currentWidth
                    #expect(abs(capsule.contentStageView.frame.width - expectedFullStageWidth) <= 0.01)
                    #expect(capsule.contentClipView.frame.maxX <= capsule.bounds.width - capsule.bellWidth + 0.01)
                } else {
                    #expect(bar.bellGroup.showsGlassBody)
                    #expect(!capsule.showsCapsuleSurface)
                    #expect(capsule.isHidden)
                    #expect(glassViews(in: capsule).isEmpty)
                }

                let shot = try #require(GlassCamera.photo(backdrop, scale: 2))
                try saveCropIfRequested(shot, crop: cropRect, name: "notice-back-\(index)-\(mode).png")
            }
            #expect(!window.isOnScreen)
        }
        await store.shutdown()
    }

    // MARK: - 2b. Message Replaced on the Way (Wider -> Narrower & Narrower -> Wider)

    @Test("A message replaced halfway out continues smoothly from the width that stands there without resetting to the bell")
    func messageReplacedOnTheWay() async throws {
        let storeClock = TestClock()
        let animClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        GlassStage.withActiveStage {
            let size = NSSize(width: 1440, height: 76)
            let window = GlassHiddenWindow(size: size, dark: true)
            defer { window.finish() }
            let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
            window.contentView = backdrop

            let controller = ToolbarController(store: store, theme: .default)
            let bar = controller.toolbarView
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()

            let bellFrame = bar.bellGroup.frame
            let room = bellFrame.maxX - bar.searchField.frame.maxX - 12

            // Open wide message A and pause partway out.
            let wideNotice = Notice(
                id: "n-wide",
                tone: .warning,
                symbolName: "wifi.slash",
                title: "Not connected",
                text: "since 1:52 PM \u{00B7} attempt 1",
                act: .reconnect,
                actTitle: "Reconnect",
                goal: .connection
            )
            capsule.show(wideNotice, inRoom: room, isAnimated: true)
            animClock.advance(seconds: NoticeCapsuleView.openDuration * 0.25)
            capsule.syncMotion()
            backdrop.layoutSubtreeIfNeeded()

            let standingWidth = capsule.currentWidth
            #expect(standingWidth > 80 && standingWidth < capsule.targetWidth - 10)
            #expect(visibleGlassViewsCovering(bellFrame, in: bar).count == 1)

            // Replace mid-way with narrower message B ("Connected again").
            let narrowerNotice = Notice(
                id: "n-narrow",
                tone: .good,
                symbolName: "checkmark",
                title: "Connected again",
                text: "Nothing was missed",
                goal: .nothing
            )
            capsule.show(narrowerNotice, inRoom: room, isAnimated: true)
            backdrop.layoutSubtreeIfNeeded()

            // At t=0 of replacement, width MUST equal standingWidth (never resets to 36).
            #expect(abs(capsule.currentWidth - standingWidth) <= 0.5, "replacement jumped from \(standingWidth) to \(capsule.currentWidth)")
            #expect(visibleGlassViewsCovering(bellFrame, in: bar).count == 1)
            #expect(bar.bellGroup.frame == bellFrame)

            // Finish replacement to narrowerNotice.
            animClock.advance(seconds: NoticeCapsuleView.replaceDuration)
            capsule.syncMotion()
            backdrop.layoutSubtreeIfNeeded()
            let narrowFinal = capsule.currentWidth
            #expect(abs(narrowFinal - capsule.targetWidth) <= 0.5)

            // Replace with an even shorter notice (shrinking transition: fromWidth > toWidth).
            let tinyNotice = Notice(id: "n-tiny", tone: .info, symbolName: "checkmark", title: "Saved", text: "", goal: .nothing)
            capsule.show(tinyNotice, inRoom: room, isAnimated: true)
            #expect(abs(capsule.currentWidth - narrowFinal) <= 0.5)
            animClock.advance(seconds: NoticeCapsuleView.replaceDuration * 0.5)
            capsule.syncMotion()
            #expect(capsule.currentWidth < narrowFinal && capsule.currentWidth > capsule.targetWidth)
            #expect(capsule.contentClipView.frame.maxX <= capsule.bounds.width - capsule.bellWidth + 0.01)
            #expect(visibleGlassViewsCovering(bellFrame, in: bar).count == 1)

            animClock.advance(seconds: NoticeCapsuleView.replaceDuration * 0.5)
            capsule.syncMotion()
            #expect(abs(capsule.currentWidth - capsule.targetWidth) <= 0.5)
            #expect(visibleGlassViewsCovering(bellFrame, in: bar).count == 1)
        }
        await store.shutdown()
    }

    // MARK: - 3. Readability Contrast via GlassCamera (Dark, Light, and Bright Chart Scrolled Below)

    @Test("Head >= 4.5:1, second line >= 4.5:1, icon >= 3:1 over dark ground, light ground, and a bright chart scrolled below",
          arguments: [true, false])
    func readabilityOverDarkLightAndBrightChart(dark: Bool) async throws {
        let storeClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let mode = dark ? "dark" : "light"
        let cases: [(name: String, notice: Notice)] = [
            ("info", Notice(id: "c-info", tone: .info, symbolName: "checkmark", title: "Sent: Buy 100 NVDA", text: "Limit 184.36", goal: .orders)),
            ("good", Notice(id: "c-good", tone: .good, symbolName: "checkmark", title: "Connected again", text: "Nothing was missed", goal: .nothing)),
            ("warning", Notice(id: "c-warn", tone: .warning, symbolName: "wifi.slash", title: "Not connected", text: "since 1:52 PM \u{00B7} attempt 1", act: .reconnect, actTitle: "Reconnect", goal: .connection, stays: true)),
            ("error", Notice(id: "c-err", tone: .error, symbolName: "xmark.octagon", title: "Order rejected", text: "No buying power", goal: .orders))
        ]

        let backdrops: [(label: String, style: NoticeStageBackdropView.Style)] = [
            ("ground", .plain(theme: .default)),
            ("chart", .brightChart(dark: dark))
        ]

        try GlassStage.withActiveStage {
            let size = NSSize(width: 1440, height: 76)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }

            for (bgLabel, bgStyle) in backdrops {
                let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: bgStyle)
                window.contentView = backdrop

                let controller = ToolbarController(store: store, theme: .default)
                let bar = controller.toolbarView
                let capsule = bar.noticeCapsule
                bar.sidebarWidth = 264
                bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
                backdrop.addSubview(bar)
                bar.reloadFromStore()
                backdrop.layoutSubtreeIfNeeded()

                let room = max(NoticeCapsuleView.widest, bar.bellGroup.frame.maxX - bar.searchField.frame.maxX - 12)

                for (toneName, notice) in cases {
                    // 1. Measure the rendered glass interior without text (by temporarily hiding stage content) for exact glass luminance.
                    capsule.show(notice, inRoom: room, isAnimated: false)
                    backdrop.layoutSubtreeIfNeeded()
                    GlassStage.pass(0.18)

                    #expect(!capsule.glassBody.isPlain)
                    #expect(!bar.bellGroup.showsGlassBody)
                    #expect(capsule.button.theme.isOnGlass)
                    #expect(capsule.button.glass == .none)
                    #expect(glassViews(in: capsule.button).isEmpty)

                    let fullShot = try #require(GlassCamera.photo(backdrop, scale: 2))
                    let capRect = capsule.convert(capsule.bounds, to: backdrop)
                    let cropRect = CGRect(x: max(0, bar.bellGroup.frame.maxX - 380), y: 2, width: 440, height: 64)
                    if bgLabel == "ground" {
                        try saveCropIfRequested(fullShot, crop: cropRect, name: "notice-\(toneName)-\(mode).png")
                    } else if toneName == "warning" || toneName == "good" {
                        try saveCropIfRequested(fullShot, crop: cropRect, name: "notice-chart-\(toneName)-\(mode).png")
                    }

                    // Capture the bare glass surface (stage hidden) on the exact same backdrop to measure true rendered glass luminance behind the words.
                    capsule.contentStageView.isHidden = true
                    GlassStage.pass(0.08)
                    let bareGlassShot = try #require(GlassCamera.photo(backdrop, scale: 2))
                    capsule.contentStageView.isHidden = false
                    GlassStage.pass(0.05)

                    // Sample worst-case glass surface luminance across the text zone (brightest glass in dark mode, darkest glass in light mode).
                    let textRight = notice.act != nil ? capsule.button.frame.minX - 4 : capsule.bounds.width - capsule.bellWidth - 4
                    let headRect = CGRect(x: capRect.minX + 38, y: capRect.minY + 3, width: max(20, textRight - 38), height: 15)
                    let subRect = CGRect(x: capRect.minX + 38, y: capRect.minY + 18, width: max(20, textRight - 38), height: 14)
                    let iconRect = CGRect(x: capRect.minX + 8, y: capRect.minY + 8, width: 20, height: 20)

                    let headBgLums = sortedLuminances(in: bareGlassShot, rect: headRect)
                    let subBgLums = sortedLuminances(in: bareGlassShot, rect: subRect)
                    // Use 95th percentile in dark (brightest glass) and 5th percentile in light (darkest glass) for a strict worst-case test!
                    let worstHeadBg = dark ? percentile(headBgLums, 0.95) : percentile(headBgLums, 0.05)
                    let worstSubBg = dark ? percentile(subBgLums, 0.95) : percentile(subBgLums, 0.05)

                    // Measure actual rendered foreground stroke luminance inside head, second line, and icon boxes.
                    let headFgLums = sortedLuminances(in: fullShot, rect: headRect)
                    let subFgLums = sortedLuminances(in: fullShot, rect: subRect)
                    let iconLums = sortedLuminances(in: fullShot, rect: iconRect)

                    let headInkLum = dark ? percentile(headFgLums, 0.995) : percentile(headFgLums, 0.005)
                    let subInkLum = dark ? percentile(subFgLums, 0.995) : percentile(subFgLums, 0.005)
                    // Inside the icon disc: median is the badge disc background, extreme 2% is the symbol stroke.
                    let iconBadgeLum = percentile(iconLums, 0.50)
                    let iconStrokeLum = dark ? percentile(iconLums, 0.985) : percentile(iconLums, 0.015)

                    let headCR = contrastRatio(headInkLum, worstHeadBg)
                    let subCR = contrastRatio(subInkLum, worstSubBg)
                    let iconCR = contrastRatio(iconStrokeLum, iconBadgeLum)

                    #expect(headCR >= 4.5, "\(mode) \(bgLabel) \(toneName) head contrast \(headCR) < 4.5 (ink=\(headInkLum), bg=\(worstHeadBg))")
                    #expect(subCR >= 4.5, "\(mode) \(bgLabel) \(toneName) second-line contrast \(subCR) < 4.5 (ink=\(subInkLum), bg=\(worstSubBg))")
                    #expect(iconCR >= 3.0, "\(mode) \(bgLabel) \(toneName) icon contrast \(iconCR) < 3.0 (ink=\(iconStrokeLum), badge=\(iconBadgeLum))")

                    if notice.act != nil {
                        let btnInBackdrop = capsule.button.convert(capsule.button.bounds, to: backdrop)
                        let btnBgLums = sortedLuminances(in: bareGlassShot, rect: btnInBackdrop)
                        let btnFgLums = sortedLuminances(in: fullShot, rect: btnInBackdrop)
                        let btnBg = dark ? percentile(btnBgLums, 0.95) : percentile(btnBgLums, 0.05)
                        let btnInk = dark ? percentile(btnFgLums, 0.995) : percentile(btnFgLums, 0.005)
                        let btnCR = contrastRatio(btnInk, btnBg)
                        #expect(btnCR >= 4.5, "\(mode) \(bgLabel) \(toneName) button contrast \(btnCR) < 4.5")
                    }
                }
            }
            #expect(!window.isOnScreen)
        }
        await store.shutdown()
    }

    // MARK: - 4. Narrow, Ordinary, and Wide Windows + Reduce Motion + Bell Swing Only Icon

    @Test("Narrow, ordinary, and wide windows keep one glass body behind the bell and never crowd the search field",
          arguments: [960.0, 1440.0, 1900.0], [true, false])
    func threeWindowWidthsOnGlass(width: Double, dark: Bool) async throws {
        let storeClock = TestClock()
        let animClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        try GlassStage.withActiveStage {
            let size = NSSize(width: width, height: 76)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
            window.contentView = backdrop

            let controller = ToolbarController(store: store, theme: .default)
            let bar = controller.toolbarView
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()

            let bellBefore = bar.bellGroup.frame
            store.tell(.warning, "exclamationmark.triangle", "Order waits for its cancel", "Sell 600 NVDA, limit 230.00", goal: .orders)
            bar.reloadFromStore()
            animClock.advance(seconds: NoticeCapsuleView.openDuration)
            capsule.syncMotion()
            backdrop.layoutSubtreeIfNeeded()

            #expect(bar.bellGroup.frame == bellBefore)
            #expect(!bar.bellGroup.showsGlassBody)
            #expect(capsule.showsCapsuleSurface)
            #expect(visibleGlassViewsCovering(bellBefore, in: bar).count == 1)
            #expect(!capsule.frame.intersects(bar.searchField.frame))
            #expect(bar.searchField.frame.width >= ToolbarBarView.narrowestSearch - 0.5)
            let limit: CGFloat = width > 1500 ? NoticeCapsuleView.widestInWideWindow : NoticeCapsuleView.widest
            #expect(capsule.frame.width <= limit + 0.5)
            #expect(capsule.contentClipView.frame.maxX <= capsule.bounds.width - capsule.bellWidth + 0.01)

            // Only the bell icon swings, never the bell group or glass body.
            let iconLayer = try #require(bar.bellGroup.iconLayer(for: "bell"))
            #expect(iconLayer.animation(forKey: "keel.icon.swing") != nil)
            let bellGroupAnims = bar.bellGroup.layer?.animationKeys() ?? []
            let bellBodyAnims = bar.bellGroup.glassBody.layer?.animationKeys() ?? []
            let capsuleBodyAnims = capsule.glassBody.layer?.animationKeys() ?? []
            #expect(bellGroupAnims.isEmpty)
            #expect(bellBodyAnims.isEmpty)
            #expect(capsuleBodyAnims.isEmpty)
        }
        await store.shutdown()
    }

    @Test("Reduce Motion keeps full width from the first moment, fades on the test clock, never swings the bell, and keeps one glass body",
          arguments: [true, false])
    func reduceMotionFadesOnTestClock(dark: Bool) async throws {
        let storeClock = TestClock()
        let animClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        try GlassStage.withActiveStage {
            let size = NSSize(width: 1440, height: 76)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
            window.contentView = backdrop

            let theme = KeelTheme(reduceMotion: true)
            let controller = ToolbarController(store: store, theme: theme)
            let bar = controller.toolbarView
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()

            let bellFrame = bar.bellGroup.frame
            let iconLayer = try #require(bar.bellGroup.iconLayer(for: "bell"))
            let notice = Notice(id: "rm-1", tone: .warning, symbolName: "exclamationmark.triangle", title: "Change refused", text: "Buy 100 NVDA", goal: .orders)
            let room = bellFrame.maxX - bar.searchField.frame.maxX - 12

            capsule.show(notice, inRoom: room, isAnimated: true)
            backdrop.layoutSubtreeIfNeeded()
            #expect(iconLayer.animation(forKey: "keel.icon.swing") == nil)

            let fullWidth = capsule.targetWidth
            var lastAlpha: CGFloat = -1
            for step in 0...4 {
                if step > 0 { animClock.advance(seconds: NoticeCapsuleView.reduceMotionDuration * 0.25) }
                capsule.syncMotion()
                backdrop.layoutSubtreeIfNeeded()
                #expect(abs(capsule.currentWidth - fullWidth) <= 0.5, "Reduce Motion must never change width")
                #expect(capsule.alphaValue >= lastAlpha - 0.01)
                lastAlpha = capsule.alphaValue
                #expect(visibleGlassViewsCovering(bellFrame, in: bar).count == 1)
                #expect(bar.bellGroup.frame == bellFrame)
            }
            #expect(abs(capsule.alphaValue - 1.0) <= 0.01)

            // Fade back out on the same clock.
            capsule.show(nil, inRoom: nil, isAnimated: true)
            for step in 0...4 {
                if step > 0 { animClock.advance(seconds: NoticeCapsuleView.reduceMotionDuration * 0.25) }
                capsule.syncMotion()
                backdrop.layoutSubtreeIfNeeded()
                #expect(visibleGlassViewsCovering(bellFrame, in: bar).count == 1)
                #expect(bar.bellGroup.frame == bellFrame)
                if step < 4 {
                    #expect(abs(capsule.currentWidth - fullWidth) <= 0.5)
                    #expect(capsule.alphaValue <= lastAlpha + 0.01)
                    lastAlpha = capsule.alphaValue
                } else {
                    #expect(capsule.isHidden && bar.bellGroup.showsGlassBody)
                }
            }
        }
        await store.shutdown()
    }

    // MARK: - 5. Where There Is No Glass (Reduce Transparency, Increase Contrast, Snapshot)

    @Test("Reduce Transparency, Increase Contrast, and OffscreenRenderer snapshots use the plain ground of A124 with no NSGlassEffectView",
          arguments: [true, false])
    func plainFallbackModes(dark: Bool) async throws {
        let storeClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let mode = dark ? "dark" : "light"
        let notice = Notice(id: "plain-1", tone: .warning, symbolName: "wifi.slash", title: "Not connected", text: "since 1:52 PM", act: .reconnect, actTitle: "Reconnect", goal: .connection, stays: true)

        try GlassStage.withActiveStage {
            let size = NSSize(width: 1200, height: 76)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
            window.contentView = backdrop

            let controller = ToolbarController(store: store, theme: .default)
            let bar = controller.toolbarView
            let capsule = bar.noticeCapsule
            bar.sidebarWidth = 240
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()

            let room = bar.bellGroup.frame.maxX - bar.searchField.frame.maxX - 12
            capsule.show(notice, inRoom: room, isAnimated: false)
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            #expect(!capsule.glassBody.isPlain)
            #expect(glassViews(in: capsule).count == 1)

            // 1. Reduce Transparency -> plain ground, 0 NSGlassEffectView.
            controller.theme = KeelTheme(reduceTransparency: true)
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.15)
            #expect(capsule.glassBody.isPlain)
            #expect(glassViews(in: capsule).isEmpty)
            #expect(glassViews(in: bar.bellGroup).isEmpty)
            #expect(!bar.bellGroup.showsGlassBody)
            let rtShot = try #require(GlassCamera.photo(backdrop, scale: 2))
            let cropRect = CGRect(x: max(0, bar.bellGroup.frame.maxX - 380), y: 2, width: 440, height: 64)
            try saveCropIfRequested(rtShot, crop: cropRect, name: "notice-plain-rt-\(mode).png")

            // Verify rendered fill pixel matches A124's warning plain ground resolved in the window's appearance (never dark in light mode!).
            let rtTheme = KeelTheme(reduceTransparency: true)
            var expectedRGB = (r: 0.0, g: 0.0, b: 0.0)
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                let expectedColor = rtTheme.background.blended(withFraction: 0.22, of: rtTheme.warning) ?? rtTheme.controlFill
                let srgb = expectedColor.usingColorSpace(.sRGB) ?? expectedColor
                expectedRGB = (Double(srgb.redComponent) * 255, Double(srgb.greenComponent) * 255, Double(srgb.blueComponent) * 255)
            }
            let capRect = capsule.convert(capsule.bounds, to: backdrop)
            // Sample clean interior spot between text and bell (left of bell icon).
            let samplePt = CGPoint(x: capRect.maxX - 42, y: capRect.minY + 6)
            let sampled = rtShot.color(atPointX: samplePt.x, y: samplePt.y)
            if dark {
                #expect(sampled.r < 110 && sampled.g < 100 && sampled.b < 90, "dark plain fill should be dark, got \(sampled)")
            } else {
                #expect(sampled.r > 190 && sampled.g > 180 && sampled.b > 160, "light plain fill must stay light, got \(sampled)")
            }
            #expect(abs(sampled.r - expectedRGB.r) <= 10 && abs(sampled.g - expectedRGB.g) <= 10 && abs(sampled.b - expectedRGB.b) <= 10,
                    "\(mode) plain RT fill mismatch: got \(sampled), expected \(expectedRGB)")

            // 2. Increase Contrast -> plain ground with high-contrast edge, 0 NSGlassEffectView.
            controller.theme = KeelTheme(increaseContrast: true)
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.15)
            #expect(capsule.glassBody.isPlain)
            #expect(glassViews(in: capsule).isEmpty)
            let icShot = try #require(GlassCamera.photo(backdrop, scale: 2))
            try saveCropIfRequested(icShot, crop: cropRect, name: "notice-plain-ic-\(mode).png")

            // 3. OffscreenRenderer snapshot (even when theme is normal glass) renders plain with no glass artifacts.
            controller.theme = .default
            backdrop.layoutSubtreeIfNeeded()
            let bitmap = try OffscreenRenderer.renderBitmap(view: backdrop, size: size, appearance: dark ? .darkAqua : .aqua, scale: 2)
            #expect(OffscreenRenderer.inspect(bitmap: bitmap).distinctQuantizedColors >= 4)
        }
        await store.shutdown()
    }

    // MARK: - 6. Lock and Account Change in the Middle of Motion

    @Test("Locking Keel in the middle of a notice clears the capsule cleanly and restores the bell's glass body")
    func lockMidMotion() async throws {
        let animClock = TestClock()
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()
            let bar = user.bar
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            capsule.isMotionWanted = { _ in true }
            let bellBefore = bar.bellGroup.frame
            let lockBefore = bar.lockGroup.frame

            user.store.tell(.warning, "exclamationmark.triangle", "Order waits for its cancel", "Sell 600 NVDA", goal: .orders)
            #expect(await user.waits { capsule.isVisibleOrAnimating })
            animClock.advance(seconds: NoticeCapsuleView.openDuration * 0.4)
            capsule.syncMotion()
            bar.layoutSubtreeIfNeeded()

            #expect(!bar.bellGroup.showsGlassBody)
            #expect(capsule.showsCapsuleSurface)
            #expect(capsule.hasActiveDisplayLink)
            #expect(visibleGlassViewsCovering(bellBefore, in: bar).count == 1)

            // Lock Keel mid-way out.
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()

            #expect(capsule.isHidden)
            #expect(!capsule.showsCapsuleSurface)
            #expect(!capsule.isAnimating)
            #expect(!capsule.hasActiveDisplayLink)
            #expect(glassViews(in: capsule).isEmpty)
            #expect(bar.bellGroup.showsGlassBody)
            #expect(bar.bellGroup.frame == bellBefore)
            #expect(bar.lockGroup.frame == lockBefore)
            #expect(visibleGlassViewsCovering(bellBefore, in: bar).count == 1)
        }
    }

    @Test("An account change in the middle of a notice keeps one glass body behind the bell and never moves the bell")
    func accountChangeMidMotion() async throws {
        let animClock = TestClock()
        let secondAccount = AccountNumber("U0000042")
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.broker.signIn(to: [CanonicalMarket.liveAccountId, secondAccount])
            await user.store.flushBrokerEvents()
            await user.settle()

            let bar = user.bar
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            capsule.isMotionWanted = { _ in true }
            let bellBefore = bar.bellGroup.frame

            // Start a notice and pause mid-way out.
            user.store.tell(.warning, "exclamationmark.triangle", "Change refused", "Buy 100 NVDA", goal: .orders)
            #expect(await user.waits { capsule.isVisibleOrAnimating })
            animClock.advance(seconds: NoticeCapsuleView.openDuration * 0.4)
            capsule.syncMotion()
            bar.layoutSubtreeIfNeeded()
            #expect(visibleGlassViewsCovering(bellBefore, in: bar).count == 1)

            // Switch account in the middle of motion.
            await user.store.changeAccount(to: secondAccount)
            await user.settle()
            animClock.advance(seconds: NoticeCapsuleView.openDuration)
            capsule.syncMotion()
            bar.layoutSubtreeIfNeeded()

            #expect(bar.bellGroup.frame == bellBefore)
            #expect(visibleGlassViewsCovering(bellBefore, in: bar).count == 1)
            #expect(!capsule.frame.intersects(bar.searchField.frame))

            // Also verify replay -> account change (Back to Today hides mid-notice, re-attaching cleanly to the bell).
            _ = user.store.enterReplay(dayOffset: -1, relativeMinuteET: 700)
            await user.settle()
            #expect(!bar.backToTodayGroup.isHidden)
            #expect(bar.bellGroup.showsGlassBody, "bell keeps its own glass while Back to Today separates it from the capsule")

            user.store.tell(.info, "checkmark", "Alert added", "NVDA rises above 190.00")
            #expect(await user.waits { capsule.isVisibleOrAnimating })
            animClock.advance(seconds: NoticeCapsuleView.openDuration * 0.5)
            capsule.syncMotion()
            bar.layoutSubtreeIfNeeded()
            #expect(bar.bellGroup.showsGlassBody)

            await user.store.changeAccount(to: CanonicalMarket.liveAccountId)
            await user.settle()
            animClock.advance(seconds: NoticeCapsuleView.openDuration)
            capsule.syncMotion()
            bar.layoutSubtreeIfNeeded()
            #expect(bar.backToTodayGroup.isHidden)
            #expect(bar.bellGroup.frame == bellBefore)
            #expect(visibleGlassViewsCovering(bellBefore, in: bar).count == 1)
        }
    }

    // MARK: - 7. The Hand (Rim Hover, Rim Clicks, Message vs Button, Bell Stays a Button, VoiceOver)

    @Test("Pointer over the capsule rim holds it; message click opens goal, button click acts only, bell rim opens bell, VoiceOver hears once and finds button")
    func handRimHoverClickAndVoiceOver() async throws {
        try await AppUser.opensKeel { user in
            // 1. Pointer over the LEFT RIM of the capsule holds it.
            user.store.tell(.info, "checkmark", "Alert added", "NVDA rises above 190.00", goal: .alerts)
            #expect(await user.waits { user.capsule?.share == 1 })
            let capsule = try #require(user.capsule)
            let capPlace = user.place(of: capsule)

            // VoiceOver told once.
            #expect(capsule.announcedMessages.count == 1)
            #expect(capsule.announcedMessages[0].contains("Alert added"))

            // Hover at the very left rim (2 pt inside left edge).
            try await user.hover(over: .at(capPlace.minX + 2, capPlace.midY))
            await user.waits(.seconds(15))
            #expect(user.capsule != nil, "pointer over the left rim must hold the capsule")

            // Move to top rim (2 pt inside top edge): still held.
            try await user.hover(over: .at(capPlace.midX, capPlace.minY + 2))
            await user.waits(.seconds(10))
            #expect(user.capsule != nil, "pointer over the top rim must hold the capsule")

            // Leave the capsule: goes away.
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            await user.waits(.seconds(3))
            #expect(await user.waits { user.capsule == nil })

            // 2. Outage capsule with Reconnect button: VoiceOver finds button; clicking Reconnect acts ONLY (does NOT open Settings).
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { user.capsule?.notice?.act == .reconnect && user.capsule?.share == 1 })
            let lostCapsule = try #require(user.capsule)
            let announcedBefore = lostCapsule.announcedMessages.count
            #expect(lostCapsule.button.theme.isOnGlass)
            let a11yKids = (lostCapsule.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
            #expect(a11yKids.contains { $0 === lostCapsule.button }, "VoiceOver must find the capsule button")

            // Bell stays a working button at its RIM while a message is out.
            let bellPlace = user.place(of: user.bar.bellGroup)
            try await user.click(.at(bellPlace.maxX - 2, bellPlace.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)), "clicking the bell rim while a message is out must open the bell")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(lostCapsule.announcedMessages.count == announcedBefore, "opening and closing the bell must not re-announce the same notice")
            #expect(lostCapsule.announcedMessages.filter { $0.contains("Not connected") }.count == 1)

            // Clicking Reconnect runs only the button action (does not open Settings window).
            try await user.click(.named("Reconnect", in: NoticeCapsuleView.self))
            await user.settle()
            #expect(user.store.overlays.auxiliaryWindow == nil, "clicking the capsule button must not also open the message goal")

            // Restore connection cleanly.
            await user.broker.setConnectionUp(true)
            #expect(await user.waits { user.store.connectionState.isConnected })

            // 3. Clicking the message rim opens its A124 goal (orders).
            user.store.tell(.error, "xmark.octagon", "Order rejected", "No buying power", goal: .orders)
            #expect(await user.waits { user.capsule?.notice?.tone == .error && user.capsule?.share == 1 })
            let errPlace = user.place(of: try #require(user.capsule))
            try await user.click(.at(errPlace.minX + 3, errPlace.midY))
            #expect(await user.waits { user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == .orders })
        }
    }

    @Test("All single-item toolbar capsules (sidebar, Back to Today, bell, lock) act on rim release and ignore release outside")
    func toolbarCapsulesRimRealEvents() async throws {
        try await AppUser.opensKeel { user in
            // 1. Sidebar button at left rim toggles sidebar; drag-out release does nothing.
            let sideBefore = user.store.isSidebarVisible
            let sidePlace = user.place(of: user.bar.sidebarToggleGroup)
            try await user.drag(.at(sidePlace.minX + 2, sidePlace.midY), to: .at(sidePlace.minX - 20, sidePlace.midY))
            #expect(user.store.isSidebarVisible == sideBefore, "releasing outside sidebar capsule must not act")
            try await user.click(.at(sidePlace.minX + 2, sidePlace.midY))
            #expect(await user.waits { user.store.isSidebarVisible != sideBefore })
            try await user.click(.at(user.place(of: user.bar.sidebarToggleGroup).maxX - 2, sidePlace.midY))
            #expect(await user.waits { user.store.isSidebarVisible == sideBefore })

            // 2. Back to Today at top rim exits replay; drag-out release does nothing.
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Previous Day")
            #expect(await user.waits { !user.bar.backToTodayGroup.isHidden })
            await user.settle()
            let todayPlace = user.place(of: user.bar.backToTodayGroup)
            try await user.drag(.at(todayPlace.midX, todayPlace.minY + 2), to: .at(todayPlace.midX, todayPlace.maxY + 20))
            #expect(user.store.replayEngine.isReplaying, "releasing outside Back to Today capsule must not act")
            try await user.click(.at(todayPlace.midX, todayPlace.minY + 2))
            #expect(await user.waits { !user.store.replayEngine.isReplaying })

            // 3. Bell at bottom rim opens bell popover; drag-out release does nothing.
            let bellPlace = user.place(of: user.bar.bellGroup)
            try await user.drag(.at(bellPlace.midX, bellPlace.maxY - 2), to: .at(bellPlace.midX, bellPlace.maxY + 20))
            #expect(!user.sees(.kind(BellPopoverBodyView.self)))
            try await user.click(.at(bellPlace.midX, bellPlace.maxY - 2))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            await user.press(.escape)

            // 4. Lock at right rim locks Keel; drag-out release does nothing.
            let lockPlace = user.place(of: user.bar.lockGroup)
            try await user.drag(.at(lockPlace.maxX - 2, lockPlace.midY), to: .at(lockPlace.minX - 20, lockPlace.midY))
            #expect(!user.store.isLocked)
            try await user.click(.at(lockPlace.maxX - 2, lockPlace.midY))
            #expect(await user.waits { user.store.isLocked })
        }
    }

    // MARK: - 8. Display Link Lifecycle and Single Room Function

    @Test("Motion ends by itself and leaves no display link behind after completion, lock, or window departure")
    func displayLinkEndsAndLeavesNoneBehind() async throws {
        let storeClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        // 1. Self-finishing on real wall clock (screen display link + fallback completion tick).
        let size = NSSize(width: 1440, height: 76)
        let window = GlassHiddenWindow(size: size, dark: true)
        defer { window.finish() }
        let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
        window.contentView = backdrop

        let controller = ToolbarController(store: store, theme: .default)
        let bar = controller.toolbarView
        let capsule = bar.noticeCapsule
        bar.sidebarWidth = 264
        bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
        backdrop.addSubview(bar)
        bar.reloadFromStore()
        backdrop.layoutSubtreeIfNeeded()

        store.tell(.info, "checkmark", "Sent: Buy 100 NVDA", "Limit 184.36", goal: .orders)
        bar.reloadFromStore()
        #expect(capsule.isAnimating)
        #expect(capsule.hasActiveDisplayLink)

        // Wait for motion to end by itself without calling `syncMotion()`.
        let deadline = ContinuousClock.now + .seconds(2)
        while capsule.isAnimating && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(!capsule.isAnimating)
        #expect(!capsule.hasActiveDisplayLink, "display link must be invalidated once open motion ends")
        #expect(abs(capsule.currentWidth - capsule.targetWidth) <= 0.5)

        // Closing also ends by itself and leaves no display link behind.
        capsule.show(nil, inRoom: nil, isAnimated: true)
        #expect(capsule.isAnimating && capsule.hasActiveDisplayLink)
        let closeDeadline = ContinuousClock.now + .seconds(2)
        while capsule.isAnimating && ContinuousClock.now < closeDeadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(!capsule.isAnimating)
        #expect(!capsule.hasActiveDisplayLink, "display link must be invalidated once close motion ends")
        #expect(capsule.isHidden && bar.bellGroup.showsGlassBody)

        // 2. Removing the view from its window mid-motion immediately invalidates the display link.
        let animClock = TestClock()
        capsule.animationClock = animClock
        capsule.show(
            Notice(id: "leave-win", tone: .warning, symbolName: "exclamationmark.triangle", title: "Order waits", text: "Sell 600 NVDA"),
            inRoom: 268,
            isAnimated: true
        )
        #expect(capsule.isAnimating && capsule.hasActiveDisplayLink)
        bar.removeFromSuperview()
        #expect(!capsule.hasActiveDisplayLink, "display link must be invalidated when leaving the window")
        #expect(!capsule.isAnimating)

        // 3. In an occluded window that nobody sees, motion settles at once and leaves no display link behind.
        let hiddenWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let hiddenBackdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
        hiddenWindow.contentView = hiddenBackdrop
        let hiddenController = ToolbarController(store: store, theme: .default)
        let hiddenBar = hiddenController.toolbarView
        hiddenBar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
        hiddenBackdrop.addSubview(hiddenBar)
        hiddenBar.reloadFromStore()
        hiddenBackdrop.layoutSubtreeIfNeeded()
        hiddenBar.noticeCapsule.show(
            Notice(id: "hidden-win", tone: .info, symbolName: "checkmark", title: "Saved", text: ""),
            inRoom: 268,
            isAnimated: true
        )
        #expect(!hiddenBar.noticeCapsule.isAnimating)
        #expect(!hiddenBar.noticeCapsule.hasActiveDisplayLink)
        #expect(hiddenBar.noticeCapsule.share == 1)

        await store.shutdown()
    }

    @Test("The width given to the capsule at start equals the width layout gives it at the end across widths, with and without Back to Today",
          arguments: [960.0, 1440.0, 1900.0], [false, true])
    func startWidthMatchesSettledLayoutWidth(width: Double, withBackToToday: Bool) async throws {
        let storeClock = TestClock()
        let animClock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: storeClock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        if withBackToToday {
            _ = store.enterReplay(dayOffset: -1, relativeMinuteET: 700)
        }

        GlassStage.withActiveStage {
            let size = NSSize(width: width, height: 76)
            let window = GlassHiddenWindow(size: size, dark: true)
            defer { window.finish() }
            let backdrop = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
            window.contentView = backdrop

            let controller = ToolbarController(store: store, theme: .default)
            let bar = controller.toolbarView
            let capsule = bar.noticeCapsule
            capsule.animationClock = animClock
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()
            #expect(bar.backToTodayGroup.isHidden == !withBackToToday)

            // Trigger a long notice that exercises both room clamping and Back to Today separation.
            store.tell(
                .warning,
                "exclamationmark.triangle",
                "Order waits for its cancel",
                "Sell 600 NVDA, limit 230.00 \u{00B7} Extended hours",
                act: .reconnect,
                actTitle: "Reconnect",
                goal: .orders
            )
            bar.reloadFromStore()
            let startTargetWidth = capsule.targetWidth
            #expect(capsule.isAnimating)
            #expect(capsule.isAttachedToBell == !withBackToToday)
            #expect(bar.bellGroup.showsGlassBody == withBackToToday)

            // Finish motion and force a fresh AppKit layout pass: width must match startTargetWidth without jumping.
            animClock.advance(seconds: NoticeCapsuleView.openDuration)
            capsule.syncMotion()
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()

            #expect(!capsule.isAnimating)
            #expect(!capsule.hasActiveDisplayLink)
            #expect(abs(capsule.frame.width - startTargetWidth) < 0.01,
                    "width=\(width) replay=\(withBackToToday): start target \(startTargetWidth) drifted to \(capsule.frame.width)")
            #expect(abs(capsule.targetWidth - startTargetWidth) < 0.01)
            #expect(!capsule.frame.intersects(bar.searchField.frame))
            if withBackToToday {
                #expect(!capsule.frame.intersects(bar.backToTodayGroup.frame))
            }
        }
        await store.shutdown()
    }
}

/// Backdrop for `GlassCamera` tests: either the theme's own ground or a vivid, bright candle chart scrolled directly below the toolbar.
@MainActor
private final class NoticeStageBackdropView: KeelFlippedView {
    enum Style {
        case plain(theme: KeelTheme)
        case brightChart(dark: Bool)
    }

    let style: Style

    init(frame: CGRect, style: Style) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        switch style {
        case .plain(let theme):
            theme.background.setFill()
            bounds.fill()
        case .brightChart(let dark):
            // High-contrast bright candlestick chart scrolled right behind the toolbar glass.
            (dark ? NSColor(srgbRed: 0.14, green: 0.16, blue: 0.22, alpha: 1) : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1)).setFill()
            bounds.fill()

            // Bright grid lines.
            (dark ? NSColor(srgbRed: 0.72, green: 0.80, blue: 0.95, alpha: 0.45) : NSColor(srgbRed: 0.18, green: 0.28, blue: 0.42, alpha: 0.35)).setStroke()
            for y in stride(from: CGFloat(8), to: bounds.height, by: 14) {
                let p = NSBezierPath()
                p.move(to: CGPoint(x: 0, y: y))
                p.line(to: CGPoint(x: bounds.width, y: y))
                p.lineWidth = 1
                p.stroke()
            }

            // Bright green & red candles + luminous white/yellow peaks across the entire toolbar width.
            let candleColors: [NSColor] = [
                NSColor(srgbRed: 0.22, green: 0.92, blue: 0.48, alpha: 1),
                NSColor(srgbRed: 1.00, green: 0.98, blue: 0.72, alpha: 1),
                NSColor(srgbRed: 1.00, green: 0.36, blue: 0.34, alpha: 1),
                NSColor(srgbRed: 0.98, green: 0.99, blue: 1.00, alpha: 1),
                NSColor(srgbRed: 0.20, green: 0.82, blue: 0.98, alpha: 1)
            ]
            var idx = 0
            for x in stride(from: CGFloat(8), to: bounds.width - 8, by: 16) {
                let color = candleColors[idx % candleColors.count]
                color.setFill()
                color.setStroke()
                let wick = NSBezierPath()
                wick.move(to: CGPoint(x: x + 5, y: 2))
                wick.line(to: CGPoint(x: x + 5, y: bounds.height - 2))
                wick.lineWidth = 2
                wick.stroke()
                let bodyY = CGFloat(6 + (idx * 7) % 24)
                let bodyH = CGFloat(24 + (idx * 5) % 24)
                NSRect(x: x, y: bodyY, width: 10, height: min(bodyH, bounds.height - bodyY - 4)).fill()
                idx += 1
            }

            // Bright moving average ribbon passing straight behind the capsule text.
            let ma = NSBezierPath()
            ma.lineWidth = 3
            NSColor(srgbRed: 1.00, green: 0.88, blue: 0.18, alpha: 1).setStroke()
            for x in stride(from: CGFloat(0), through: bounds.width, by: 12) {
                let y = 26 + sin(x * 0.04) * 14
                if x == 0 { ma.move(to: CGPoint(x: x, y: y)) } else { ma.line(to: CGPoint(x: x, y: y)) }
            }
            ma.stroke()
        }
    }
}
