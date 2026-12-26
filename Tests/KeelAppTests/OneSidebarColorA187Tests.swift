import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// Step A187 ("One Side Bar Colour"): verifies that the main window sidebar and Settings sidebar share
/// `KeelTheme.sidebarBackground` identically across dark, light, Increase Contrast, Reduce Transparency,
/// active/inactive, glass levels, bright backdrops, folding/unfolding, dragging, fullscreen, first frame,
/// and overscroll; that edge lines and hover/chosen rows match on both sides; and that sidebar Liquid Glass
/// controls remain visible bodies over the opaque ground.
@Suite("Using A187: One Side Bar Colour", .serialized)
@MainActor
struct OneSidebarColorA187Tests {
    // MARK: - Helpers

    private typealias RGB = (r: Double, g: Double, b: Double)

    private func srgb(_ color: NSColor, appearance: NSAppearance.Name) throws -> RGB {
        let app = try #require(NSAppearance(named: appearance))
        var out: RGB?
        app.performAsCurrentDrawingAppearance {
            if let c = color.usingColorSpace(.sRGB) {
                out = (Double(c.redComponent) * 255.0, Double(c.greenComponent) * 255.0, Double(c.blueComponent) * 255.0)
            }
        }
        return try #require(out)
    }

    private func hexString(_ rgb: RGB) -> String {
        String(format: "#%02X%02X%02X", Int(rgb.r.rounded()), Int(rgb.g.rounded()), Int(rgb.b.rounded()))
    }

    private func maxChannelDiff(_ a: RGB, _ b: RGB) -> Double {
        max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
    }

    private func composite(_ fg: NSColor, over bg: NSColor, appearance: NSAppearance.Name) throws -> RGB {
        let app = try #require(NSAppearance(named: appearance))
        var out: RGB?
        app.performAsCurrentDrawingAppearance {
            if let f = fg.usingColorSpace(.sRGB), let b = bg.usingColorSpace(.sRGB) {
                let a = Double(f.alphaComponent)
                out = (
                    (Double(f.redComponent) * a + Double(b.redComponent) * (1.0 - a)) * 255.0,
                    (Double(f.greenComponent) * a + Double(b.greenComponent) * (1.0 - a)) * 255.0,
                    (Double(f.blueComponent) * a + Double(b.blueComponent) * (1.0 - a)) * 255.0
                )
            }
        }
        return try #require(out)
    }

    private func luminance(_ rgb: RGB) -> Double {
        func linear(_ v: Double) -> Double {
            let s = min(max(v / 255.0, 0.0), 1.0)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.r) + 0.7152 * linear(rgb.g) + 0.0722 * linear(rgb.b)
    }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        let l1 = luminance(a)
        let l2 = luminance(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private func descendants<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var found: [T] = []
        if let match = root as? T { found.append(match) }
        for child in root.subviews { found.append(contentsOf: descendants(of: type, in: child)) }
        return found
    }

    private func snap(_ view: NSView, scale: CGFloat = 2) throws -> GlassPixels {
        view.wantsLayer = true
        view.window?.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        return try #require(GlassCamera.photo(view, scale: scale))
    }

    /// Counts contiguous physical pixel columns matching `lineRGB` (distinct from both `sideRGB` and `bgRGB`) around `edgePointX`.
    private func measureEdgeLine(
        in shot: GlassPixels,
        edgePointX: CGFloat,
        pointY: CGFloat,
        sideRGB: RGB,
        bgRGB: RGB
    ) -> (pixelWidth: Int, samples: [RGB]) {
        let py = Int((pointY * shot.scale).rounded())
        let centerPx = Int((edgePointX * shot.scale).rounded())
        var cols: [RGB] = []
        for px in max(0, centerPx - 6)...min(shot.width - 1, centerPx + 6) {
            let c = shot.pixelColor(x: px, y: py)
            if maxChannelDiff(c, sideRGB) > 3.0 && maxChannelDiff(c, bgRGB) > 3.0 {
                cols.append(c)
            }
        }
        return (cols.count, cols)
    }

    /// Joins two `GlassPixels` side by side on a neutral backdrop with a 24 pt gap for visual inspection.
    private func joinSideBySide(_ left: GlassPixels, _ right: GlassPixels, dark: Bool, gapPoints: Int = 24) throws -> Data {
        let scale = Int(left.scale.rounded())
        let gapPx = gapPoints * scale
        let padPx = 20 * scale
        let totalW = padPx * 2 + left.width + gapPx + right.width
        let totalH = padPx * 2 + max(left.height, right.height)
        var out = [UInt8](repeating: 0, count: totalW * totalH * 4)
        let bg: UInt8 = dark ? 0x08 : 0xD8
        for i in stride(from: 0, to: out.count, by: 4) {
            out[i] = bg
            out[i + 1] = bg
            out[i + 2] = bg
            out[i + 3] = 255
        }
        func blit(_ src: GlassPixels, dstX: Int, dstY: Int) {
            for y in 0..<src.height {
                let srcRow = y * src.width * 4
                let dstRow = ((dstY + y) * totalW + dstX) * 4
                out.replaceSubrange(dstRow..<(dstRow + src.width * 4), with: src.bytes[srcRow..<(srcRow + src.width * 4)])
            }
        }
        blit(left, dstX: padPx, dstY: padPx)
        blit(right, dstX: padPx + left.width + gapPx, dstY: padPx + (max(left.height, right.height) - right.height) / 2)
        let srgbSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &out,
            width: totalW,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: totalW * 4,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        let img = try #require(ctx.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
        return png
    }

    private func savePictureIfRequested(_ shot: GlassPixels, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["KEEL_A187_PICTURES"], !dir.isEmpty else { return }
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try shot.write(to: folder.appendingPathComponent(name))
    }

    private func saveSideBySideIfRequested(_ left: GlassPixels, _ right: GlassPixels, dark: Bool, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["KEEL_A187_PICTURES"], !dir.isEmpty else { return }
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try joinSideBySide(left, right, dark: dark)
        try data.write(to: folder.appendingPathComponent(name))
    }

    private final class FoldClock { var time: TimeInterval = 100 }

    private final class BrightBackdropView: KeelFlippedView {
        var color = KeelTheme.srgb(0xFF, 0x10, 0xB0) { didSet { needsDisplay = true } }
        override func draw(_ dirtyRect: NSRect) {
            color.setFill()
            bounds.fill()
        }
    }

    // MARK: - 1. Single Source of Colour & No VisualEffectView

    @Test("Sidebar removes .sidebarPane and NSVisualEffectView while leaving .inspectorPane untouched")
    func sidebarHasNoVisualEffectViewAndNoSidebarPaneKind() async throws {
        #expect(!KeelGlassKind.allCases.map(\.rawValue).contains("sidebarPane"), ".sidebarPane must be removed from KeelGlassKind")
        #expect(KeelTheme.default.visualEffectMaterial(for: .inspectorPane) == .headerView)
        let inspectorDark = try srgb(KeelTheme.default.glassFill(for: .inspectorPane, isOffscreen: true), appearance: .darkAqua)
        #expect(hexString(inspectorDark) == "#1D1D24", ".inspectorPane must stay unchanged")

        try await AppUser.opensKeel { user in
            let sideView = user.controller.sidebarViewController.view
            #expect(descendants(of: NSVisualEffectView.self, in: sideView).isEmpty, "No NSVisualEffectView may stay under the sidebar")
            #expect(descendants(of: KeelGlassSurfaceView.self, in: sideView).isEmpty, "No KeelGlassSurfaceView may stay under the sidebar")
            #expect(sideView is KeelGroundView, "Sidebar ground should use KeelGroundView so no large backing store is painted")
        }
    }

    // MARK: - 2. Real Windows Side by Side: Equal Pixels, Front/Behind, Bright Picture, Glass Levels, Dark/Light, Fullscreen, First Frame, Overscroll

    @Test("Main window and Settings sidebars match pixels in real windows across front/behind, bright backdrop, glass levels, RT, fullscreen, first frame, and overscroll",
          arguments: [true, false])
    func mainAndSettingsSidebarsMatchPixelsInRealWindows(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let appearanceName: NSAppearance.Name = dark ? .darkAqua : .aqua
        let expectedHex = dark ? "#101015" : "#EAEDEA"
        let oldDarkRGB: RGB = (0x1D, 0x1D, 0x24)
        let oldMeasuredDarkRGB: RGB = (0x1F, 0x1E, 0x24)

        var settings = KeelSettings()
        settings.theme = dark ? .dark : .light

        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            user.marketMoves = false
            let mainWin = user.window
            let mainRoot = try #require(mainWin.contentView)
            mainWin.appearance = NSAppearance(named: appearanceName)

            // 1. First frame after start (immediately after opensKeel)
            let expectedRGB = try srgb(KeelTheme.default.sidebarBackground, appearance: appearanceName)
            #expect(hexString(expectedRGB) == expectedHex)

            try GlassStage.withActiveStage {
                let firstFrame = try snap(mainRoot)
                for pt in [CGPoint(x: 150, y: 24), CGPoint(x: 12, y: 8), CGPoint(x: 140, y: 760)] {
                    let px = firstFrame.color(atPointX: pt.x, y: pt.y)
                    #expect(maxChannelDiff(px, expectedRGB) <= 1.5,
                            "\(mode) first-frame sidebar at \(pt) was \(hexString(px)), expected \(expectedHex)")
                }
            }

            // 2. Open Settings window beside Main window
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            settingsWin.appearance = NSAppearance(named: appearanceName)
            let settingsRoot = try #require(settingsWin.contentView)
            await user.settle()

            // Insert a bright magenta picture directly behind the sidebar to prove opacity & zero bleed-through.
            let bright = BrightBackdropView(frame: CGRect(x: 0, y: 0, width: 320, height: 900))
            let sidebarParent = try #require(user.controller.sidebarViewController.view.superview)
            sidebarParent.addSubview(bright, positioned: .below, relativeTo: user.controller.sidebarViewController.view)
            defer { bright.removeFromSuperview() }

            // 3. Check both front/behind orders (Settings in front vs Main in front), every glass level, and Reduce Transparency.
            for (level, cmd) in [(LiquidGlassLevel.clear, CommandId.gClear), (.default, .gDefault), (.tinted, .gTinted)] {
                _ = await user.store.dispatchCommand(cmd)
                await user.settle()
                for mainInFront in [false, true] {
                    if mainInFront {
                        user.store.auxiliaryWindowLeftFront()
                    } else {
                        user.store.auxiliaryWindowCameToFront("settings")
                    }
                    await user.settle()

                    try GlassStage.withActiveStage {
                        let mainShot = try snap(mainRoot)
                        let setShot = try snap(settingsRoot)
                        let mainTitleBarPx = mainShot.color(atPointX: 150, y: 24)
                        let mainEmptyPx = mainShot.color(atPointX: 140, y: 760)
                        let setTitleBarPx = setShot.color(atPointX: 120, y: 24)
                        let setEmptyPx = setShot.color(atPointX: 100, y: 380)

                        #expect(maxChannelDiff(mainEmptyPx, setEmptyPx) <= 1.5,
                                "\(mode) \(level) mainInFront=\(mainInFront): main \(hexString(mainEmptyPx)) != settings \(hexString(setEmptyPx))")
                        #expect(maxChannelDiff(mainTitleBarPx, setTitleBarPx) <= 1.5,
                                "\(mode) \(level) mainInFront=\(mainInFront) titlebar: main \(hexString(mainTitleBarPx)) != settings \(hexString(setTitleBarPx))")
                        #expect(maxChannelDiff(mainEmptyPx, expectedRGB) <= 1.5,
                                "\(mode) \(level) mainInFront=\(mainInFront): got \(hexString(mainEmptyPx)), expected \(expectedHex)")
                        if dark {
                            #expect(maxChannelDiff(mainEmptyPx, oldDarkRGB) > 8.0 && maxChannelDiff(mainEmptyPx, oldMeasuredDarkRGB) > 8.0,
                                    "Dark sidebar still shows old tone \(hexString(mainEmptyPx))")
                        }
                    }
                }
            }

            // Reset to default glass level, check Reduce Transparency keeps identical colour.
            _ = await user.store.dispatchCommand(.gDefault)
            user.store.setDisplayOptions(reduceTransparency: true, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()
            try GlassStage.withActiveStage {
                let mainRT = try snap(mainRoot)
                let setRT = try snap(settingsRoot)
                let mPx = mainRT.color(atPointX: 140, y: 760)
                let sPx = setRT.color(atPointX: 100, y: 380)
                #expect(maxChannelDiff(mPx, sPx) <= 1.5 && maxChannelDiff(mPx, expectedRGB) <= 1.5,
                        "\(mode) Reduce Transparency mismatch: main=\(hexString(mPx)) settings=\(hexString(sPx)) expected=\(expectedHex)")
            }
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()

            // 4. Switching dark <-> light on the live windows
            let flippedTheme: AppearanceThemeChoice = dark ? .light : .dark
            let flippedAppearance: NSAppearance.Name = dark ? .aqua : .darkAqua
            let flippedExpected = try srgb(KeelTheme.default.sidebarBackground, appearance: flippedAppearance)
            try await user.store.setTheme(flippedTheme)
            mainWin.appearance = NSAppearance(named: flippedAppearance)
            settingsWin.appearance = NSAppearance(named: flippedAppearance)
            await user.settle()
            try GlassStage.withActiveStage {
                let mainFlipped = try snap(mainRoot)
                let setFlipped = try snap(settingsRoot)
                let mPx = mainFlipped.color(atPointX: 140, y: 760)
                let sPx = setFlipped.color(atPointX: 100, y: 380)
                #expect(maxChannelDiff(mPx, sPx) <= 1.5 && maxChannelDiff(mPx, flippedExpected) <= 1.5,
                        "Switched theme mismatch: main=\(hexString(mPx)) settings=\(hexString(sPx)) expected=\(hexString(flippedExpected))")
            }
            // Restore original theme
            try await user.store.setTheme(dark ? .dark : .light)
            mainWin.appearance = NSAppearance(named: appearanceName)
            settingsWin.appearance = NSAppearance(named: appearanceName)
            await user.settle()

            // 5. Entering and leaving full screen
            NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: mainWin)
            NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: mainWin)
            await user.settle()
            try GlassStage.withActiveStage {
                let fsShot = try snap(mainRoot)
                let pxTop = fsShot.color(atPointX: 150, y: 24)
                let pxLow = fsShot.color(atPointX: 140, y: 760)
                #expect(maxChannelDiff(pxTop, expectedRGB) <= 1.5 && maxChannelDiff(pxLow, expectedRGB) <= 1.5,
                        "\(mode) full screen sidebar mismatch: top=\(hexString(pxTop)) low=\(hexString(pxLow))")
            }
            NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: mainWin)
            NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: mainWin)
            await user.settle()
            try GlassStage.withActiveStage {
                let exitShot = try snap(mainRoot)
                let pxTop = exitShot.color(atPointX: 150, y: 24)
                #expect(maxChannelDiff(pxTop, expectedRGB) <= 1.5,
                        "\(mode) after leaving full screen sidebar mismatch: \(hexString(pxTop))")
            }

            // 6. List pulled beyond its top and bottom ends (overscroll)
            if let scroll = descendants(of: KeelScrollView.self, in: user.controller.sidebarViewController.listPaneView).first {
                let savedOrigin = scroll.contentView.bounds.origin
                scroll.contentView.setBoundsOrigin(CGPoint(x: 0, y: -36))
                scroll.reflectScrolledClipView(scroll.contentView)
                try GlassStage.withActiveStage {
                    let overTop = try snap(mainRoot)
                    let px = overTop.color(atPointX: 140, y: 274)
                    #expect(maxChannelDiff(px, expectedRGB) <= 1.5,
                            "\(mode) overscroll above list showed \(hexString(px)), expected \(expectedHex)")
                }
                let docH = scroll.documentView?.bounds.height ?? 0
                scroll.contentView.setBoundsOrigin(CGPoint(x: 0, y: max(0, docH - scroll.contentView.bounds.height + 60)))
                scroll.reflectScrolledClipView(scroll.contentView)
                try GlassStage.withActiveStage {
                    let overBottom = try snap(mainRoot)
                    let px = overBottom.color(atPointX: 140, y: 860)
                    #expect(maxChannelDiff(px, expectedRGB) <= 1.5,
                            "\(mode) overscroll below list showed \(hexString(px)), expected \(expectedHex)")
                }
                scroll.contentView.setBoundsOrigin(savedOrigin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    // MARK: - 3. Increase Contrast & Edge Line Parity

    @Test("High contrast sidebars match #0E0E10 / #F4F6F4 and edge line & chosen row stand apart from ground on both windows",
          arguments: [true, false])
    func highContrastSidebarsMatchAndStandApart(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let hcAppearance: NSAppearance.Name = dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua
        let expectedHex = dark ? "#0E0E10" : "#F4F6F4"

        var settings = KeelSettings()
        settings.theme = dark ? .dark : .light

        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            user.marketMoves = false
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: true, showBorders: false, reduceMotion: false)
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            let mainWin = user.window
            mainWin.appearance = NSAppearance(named: hcAppearance)
            settingsWin.appearance = NSAppearance(named: hcAppearance)
            await user.settle()

            let hcTheme = KeelTheme(increaseContrast: true)
            let expectedSide = try srgb(hcTheme.sidebarBackground, appearance: hcAppearance)
            let expectedBg = try srgb(hcTheme.background, appearance: hcAppearance)
            let expectedLine = try srgb(hcTheme.line, appearance: hcAppearance)
            let expectedSel = try composite(hcTheme.selectedRowOverlay, over: hcTheme.sidebarBackground, appearance: hcAppearance)
            #expect(hexString(expectedSide) == expectedHex)

            try GlassStage.withActiveStage {
                let mainShot = try snap(try #require(mainWin.contentView))
                let setShot = try snap(try #require(settingsWin.contentView))

                let mainSidePx = mainShot.color(atPointX: 140, y: 760)
                let setSidePx = setShot.color(atPointX: 100, y: 380)
                #expect(maxChannelDiff(mainSidePx, setSidePx) <= 1.5,
                        "HC \(mode): main \(hexString(mainSidePx)) != settings \(hexString(setSidePx))")
                #expect(maxChannelDiff(mainSidePx, expectedSide) <= 1.5,
                        "HC \(mode): sidebar \(hexString(mainSidePx)) != \(expectedHex)")

                // Edge line parity & separation from ground
                let mainEdge = measureEdgeLine(in: mainShot, edgePointX: user.controller.sidebarWidth, pointY: 14, sideRGB: expectedSide, bgRGB: expectedBg)
                let setEdge = measureEdgeLine(in: setShot, edgePointX: 200, pointY: 380, sideRGB: expectedSide, bgRGB: expectedBg)
                #expect(mainEdge.pixelWidth == 1 && setEdge.pixelWidth == 1,
                        "HC \(mode) edge thickness must both be 1px (0.5pt): main=\(mainEdge.pixelWidth)px settings=\(setEdge.pixelWidth)px")
                if let mLine = mainEdge.samples.first, let sLine = setEdge.samples.first {
                    #expect(maxChannelDiff(mLine, sLine) <= 2.0,
                            "HC \(mode) edge line colour mismatch: main=\(hexString(mLine)) settings=\(hexString(sLine))")
                    #expect(maxChannelDiff(mLine, expectedLine) <= 2.0,
                            "HC \(mode) edge line must be theme.line (\(hexString(expectedLine))), got \(hexString(mLine))")
                    #expect(contrast(mLine, expectedSide) >= 3.0, "HC \(mode) edge line contrast vs sidebar < 3:1")
                }

                // Chosen row stands clearly apart from sidebar ground on both windows
                let mainChosenPx = mainShot.color(atPointX: 200, y: 70) // Portfolio row (chosen)
                let setChosenPx = setShot.color(atPointX: 175, y: 68)   // General row (chosen)
                #expect(maxChannelDiff(mainChosenPx, expectedSel) <= 2.5,
                        "HC \(mode) main chosen row \(hexString(mainChosenPx)) != \(hexString(expectedSel))")
                #expect(maxChannelDiff(setChosenPx, expectedSel) <= 2.5,
                        "HC \(mode) settings chosen row \(hexString(setChosenPx)) != \(hexString(expectedSel))")
                #expect(maxChannelDiff(mainChosenPx, mainSidePx) >= 25.0, "HC \(mode) chosen row not clearly separated from sidebar ground")
            }
        }
    }

    @Test("Edge line thickness (0.5 pt = 1 px at 2x) and colour (theme.line) match on main window and Settings",
          arguments: [true, false])
    func edgeLineThicknessAndColorMatchBetweenMainAndSettings(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let appearanceName: NSAppearance.Name = dark ? .darkAqua : .aqua
        var settings = KeelSettings()
        settings.theme = dark ? .dark : .light

        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            user.marketMoves = false
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            let mainWin = user.window
            mainWin.appearance = NSAppearance(named: appearanceName)
            settingsWin.appearance = NSAppearance(named: appearanceName)
            await user.settle()

            let sideRGB = try srgb(KeelTheme.default.sidebarBackground, appearance: appearanceName)
            let bgRGB = try srgb(KeelTheme.default.background, appearance: appearanceName)
            let lineRGB = try srgb(KeelTheme.default.line, appearance: appearanceName)

            try GlassStage.withActiveStage {
                let mainShot = try snap(try #require(mainWin.contentView))
                let setShot = try snap(try #require(settingsWin.contentView))

                let mainEdge = measureEdgeLine(in: mainShot, edgePointX: user.controller.sidebarWidth, pointY: 14, sideRGB: sideRGB, bgRGB: bgRGB)
                let setEdge = measureEdgeLine(in: setShot, edgePointX: 200, pointY: 380, sideRGB: sideRGB, bgRGB: bgRGB)

                #expect(mainEdge.pixelWidth == 1, "\(mode) main sidebar edge must be 1 px (0.5 pt), got \(mainEdge.pixelWidth) px")
                #expect(setEdge.pixelWidth == 1, "\(mode) Settings sidebar edge must be 1 px (0.5 pt) matching main window, got \(setEdge.pixelWidth) px")
                let mLine = try #require(mainEdge.samples.first)
                let sLine = try #require(setEdge.samples.first)
                #expect(maxChannelDiff(mLine, sLine) <= 2.0,
                        "\(mode) edge line colour mismatch: main=\(hexString(mLine)) settings=\(hexString(sLine))")
                #expect(maxChannelDiff(mLine, lineRGB) <= 2.0,
                        "\(mode) edge line should use theme.line \(hexString(lineRGB)), got \(hexString(mLine))")
            }
        }
    }

    // MARK: - 4. Folding, Unfolding (5 Moments Each) & Dragging (3 Widths)

    @Test("Five moments of folding/unfolding and three drag widths never show the old tone or any gap",
          arguments: [true, false])
    func foldingUnfoldingAndDraggingNeverShowOldColorOrGap(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let appearanceName: NSAppearance.Name = dark ? .darkAqua : .aqua
        let expectedRGB = try srgb(KeelTheme.default.sidebarBackground, appearance: appearanceName)
        let oldDarkRGB: RGB = (0x1D, 0x1D, 0x24)

        var settings = KeelSettings()
        settings.theme = dark ? .dark : .light

        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            user.marketMoves = false
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            let mainWin = user.window
            let mainRoot = try #require(mainWin.contentView)
            mainWin.appearance = NSAppearance(named: appearanceName)

            let bright = BrightBackdropView(frame: CGRect(x: 0, y: 0, width: 420, height: mainRoot.bounds.height))
            let parent = try #require(user.controller.sidebarViewController.view.superview)
            let contentColumn = try #require(parent.subviews.first)
            parent.addSubview(bright, positioned: .below, relativeTo: contentColumn)
            defer { bright.removeFromSuperview() }
            let magentaRGB: RGB = (0xFF, 0x10, 0xB0)

            // A. Three widths while dragging the sidebar divider (244, 296, 380)
            let sideDiv = user.controller.sidebarResizeHandleView
            let dragTargets: [CGFloat] = [244, 296, 380]
            for targetW in dragTargets {
                let startW = user.controller.sidebarWidth
                let divInRoot = mainRoot.convert(sideDiv.bounds, from: sideDiv)
                try await user.holdMouse(on: .at(divInRoot.midX, 400))
                await user.dragPointer(by: CGVector(dx: targetW - startW, dy: 0), steps: 3)
                await user.settle()
                let curW = user.controller.sidebarWidth
                #expect(abs(curW - targetW) <= 2.0, "\(mode) drag to \(targetW) gave \(curW)")

                try GlassStage.withActiveStage {
                    let shot = try snap(mainRoot)
                    let px = shot.color(atPointX: min(140, curW * 0.5), y: 760)
                    let seamLeft = shot.color(atPointX: curW - 2.0, y: 120)
                    let seamRight = shot.color(atPointX: curW + 2.0, y: 120)
                    #expect(maxChannelDiff(px, expectedRGB) <= 1.5, "\(mode) drag w=\(curW): got \(hexString(px))")
                    #expect(maxChannelDiff(seamLeft, expectedRGB) <= 1.5, "\(mode) drag seam left w=\(curW): got \(hexString(seamLeft))")
                    #expect(maxChannelDiff(seamRight, magentaRGB) > 40.0, "\(mode) drag seam right leaked bright backdrop w=\(curW): got \(hexString(seamRight))")
                    if dark { #expect(maxChannelDiff(px, oldDarkRGB) > 8.0) }
                }
                await user.letGo()
                await user.settle()
            }

            // B. Five moments of folding (380 -> 296 via sidebarFold) and five moments of unfolding (244 -> 296 via sidebarFold)
            let clock = FoldClock()
            user.controller.sidebarFold.now = { clock.time }
            user.controller.sidebarFold.isWanted = { _, theme in !theme.reduceMotion }
            user.controller.sidebarFold.drivesItself = false

            for (label, startW) in [("folding", CGFloat(380)), ("unfolding", CGFloat(244))] {
                user.controller.setSidebarWidth(startW)
                await user.settle()
                let divInRoot = mainRoot.convert(sideDiv.bounds, from: sideDiv)
                try await user.doubleClick(.at(divInRoot.midX, 400))
                #expect(user.controller.sidebarFold.isMoving, "\(label) should animate via sidebarFold")
                var seenWidths: [CGFloat] = []
                for step in 1...5 {
                    clock.time += 0.032
                    user.controller.sidebarFold.onFrame?()
                    let w = user.controller.sidebarWidth
                    seenWidths.append(w)
                    try GlassStage.withActiveStage {
                        let shot = try snap(mainRoot)
                        let px = shot.color(atPointX: min(140, w * 0.5), y: 760)
                        let seamLeft = shot.color(atPointX: w - 2.0, y: 120)
                        let seamRight = shot.color(atPointX: w + 2.0, y: 120)
                        #expect(maxChannelDiff(px, expectedRGB) <= 1.5, "\(mode) \(label) moment \(step) w=\(w): \(hexString(px))")
                        #expect(maxChannelDiff(seamLeft, expectedRGB) <= 1.5, "\(mode) \(label) seam left \(step): \(hexString(seamLeft))")
                        #expect(maxChannelDiff(seamRight, magentaRGB) > 40.0, "\(mode) \(label) seam right leaked backdrop \(step): \(hexString(seamRight))")
                        if dark { #expect(maxChannelDiff(px, oldDarkRGB) > 8.0) }
                    }
                }
                #expect(Set(seenWidths).count >= 4, "\(mode) \(label) should sample distinct intermediate widths, got \(seenWidths)")
                clock.time += 0.2
                user.controller.sidebarFold.onFrame?()
                #expect(!user.controller.sidebarFold.isMoving)
            }

            // C. Five progressive narrow/half-folded widths (296 -> 222 -> 148 -> 74 -> 24 and back) + toggle hide/show
            let sideView = user.controller.sidebarViewController.view
            for w in [CGFloat(222), 148, 74, 24, 74, 148, 222, 296] {
                sideView.frame = CGRect(x: 0, y: 0, width: w, height: mainRoot.bounds.height)
                sideView.layoutSubtreeIfNeeded()
                try GlassStage.withActiveStage {
                    let shot = try snap(mainRoot)
                    let px = shot.color(atPointX: max(4, w * 0.5), y: 760)
                    #expect(maxChannelDiff(px, expectedRGB) <= 1.5, "\(mode) narrow width \(w): got \(hexString(px))")
                    if dark { #expect(maxChannelDiff(px, oldDarkRGB) > 8.0) }
                }
            }
            // Hide & show with Ctrl+Cmd+S
            await user.press("s", [.command, .control])
            #expect(await user.waits { !user.store.isSidebarVisible })
            await user.press("s", [.command, .control])
            #expect(await user.waits { user.store.isSidebarVisible })
            await user.settle()
            try GlassStage.withActiveStage {
                let shot = try snap(mainRoot)
                let px = shot.color(atPointX: 140, y: 760)
                #expect(maxChannelDiff(px, expectedRGB) <= 1.5, "\(mode) after reopen sidebar: got \(hexString(px))")
            }
        }
    }

    // MARK: - 5. Settings Sidebar Row Hover: Comes, Moves, Goes, Chosen Row Shows None, Clears on Close & Lock

    @Test("Settings sidebar hover row comes, moves, goes, skips chosen row, and clears when window closes or Keel locks",
          arguments: [true, false])
    func settingsSidebarHoverComesMovesGoesAndHidesOnSelectedCloseAndLock(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let appearanceName: NSAppearance.Name = dark ? .darkAqua : .aqua
        let theme = KeelTheme.default
        let sideRGB = try srgb(theme.sidebarBackground, appearance: appearanceName)
        let selRGB = try composite(theme.selectedRowOverlay, over: theme.sidebarBackground, appearance: appearanceName)
        let hovRGB = try composite(theme.hoverOverlay, over: theme.sidebarBackground, appearance: appearanceName)

        var settings = KeelSettings()
        settings.theme = dark ? .dark : .light

        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            user.marketMoves = false
            let mainWin = user.window
            mainWin.appearance = NSAppearance(named: appearanceName)

            // Sample main window's hovered unchosen nav row ("Trade", row 1, y=106) for exact token parity.
            try await user.hover(over: .at(120, 106))
            let mainHovPx: RGB = try GlassStage.withActiveStage {
                let mainShot = try snap(try #require(mainWin.contentView))
                return mainShot.color(atPointX: 230, y: 106)
            }
            #expect(maxChannelDiff(mainHovPx, hovRGB) <= 2.5,
                    "\(mode) main nav hover \(hexString(mainHovPx)) != expected \(hexString(hovRGB))")

            // Open Settings window and switch user focus to it.
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            settingsWin.appearance = NSAppearance(named: appearanceName)
            let settingsRoot = try #require(settingsWin.contentView)
            await user.turns(to: settingsWin)
            await user.settle()

            // Row centers in Settings cardView: General (y=68), Trading (y=101), Notifications (y=134); x=175 is free of text.
            @MainActor func rowColor(atY y: CGFloat) throws -> RGB {
                try GlassStage.withActiveStage {
                    try snap(settingsRoot).color(atPointX: 175, y: y)
                }
            }

            // 1. At rest: row 0 chosen, row 1 & 2 plain ground.
            #expect(maxChannelDiff(try rowColor(atY: 68), selRGB) <= 2.5, "\(mode) Settings chosen row at rest")
            #expect(maxChannelDiff(try rowColor(atY: 101), sideRGB) <= 2.0, "\(mode) Settings row 1 at rest")
            #expect(maxChannelDiff(try rowColor(atY: 134), sideRGB) <= 2.0, "\(mode) Settings row 2 at rest")

            // 2. Hover over chosen row ("General", y=68): stays selectedRowOverlay (no hover overlay on chosen row).
            try await user.hover(over: .at(100, 68))
            #expect(maxChannelDiff(try rowColor(atY: 68), selRGB) <= 2.5, "\(mode) chosen row must not show hover overlay")

            // 3. Hover COMES on row 1 ("Trading", y=101) — exact same hoverOverlay tone as main window!
            try await user.hover(over: .at(100, 101))
            let setHov1 = try rowColor(atY: 101)
            #expect(maxChannelDiff(setHov1, hovRGB) <= 2.5,
                    "\(mode) Settings row 1 hover did not appear: got \(hexString(setHov1)), expected \(hexString(hovRGB))")
            #expect(maxChannelDiff(setHov1, mainHovPx) <= 2.5,
                    "\(mode) Settings hover \(hexString(setHov1)) != main sidebar hover \(hexString(mainHovPx))")
            #expect(maxChannelDiff(try rowColor(atY: 134), sideRGB) <= 2.0, "\(mode) row 2 should stay ground")

            // 4. Hover MOVES to row 2 ("Notifications", y=134): row 1 clears, row 2 lights up.
            try await user.hover(over: .at(100, 134))
            #expect(maxChannelDiff(try rowColor(atY: 101), sideRGB) <= 2.0, "\(mode) row 1 hover did not clear on move")
            #expect(maxChannelDiff(try rowColor(atY: 134), hovRGB) <= 2.5, "\(mode) row 2 hover did not appear on move")

            // 5. Hover GOES when pointer leaves sidebar into right content pane (x=400, y=134).
            try await user.hover(over: .at(400, 134))
            #expect(maxChannelDiff(try rowColor(atY: 134), sideRGB) <= 2.0, "\(mode) row 2 hover did not clear when pointer left")

            // 6. Hover clears when Settings window closes (Esc / close) and stays gone on reopen.
            try await user.hover(over: .at(100, 101))
            #expect(maxChannelDiff(try rowColor(atY: 101), hovRGB) <= 2.5)
            await user.press(.escape)
            #expect(await user.waits { user.store.auxiliaryWindow("settings") == nil })
            user.store.openSettings(pane: .general)
            let reopened = try #require(await user.opensWindow("settings"))
            reopened.appearance = NSAppearance(named: appearanceName)
            await user.turns(to: reopened)
            await user.settle()
            #expect(maxChannelDiff(try rowColor(atY: 101), sideRGB) <= 2.0, "\(mode) hover stayed stuck after closing Settings")

            // 7. Hover clears when Keel is locked and stays gone after unlocking.
            try await user.hover(over: .at(100, 134))
            #expect(maxChannelDiff(try rowColor(atY: 134), hovRGB) <= 2.5)
            await user.turns(to: mainWin)
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            #expect(maxChannelDiff(try rowColor(atY: 134), sideRGB) <= 2.0, "\(mode) hover stayed stuck after locking Keel")
        }
    }

    // MARK: - 6. Liquid Glass Controls on Opaque Ground & Real GlassCamera Photographs (`a187-*`)

    @Test("Liquid Glass controls on the sidebar remain visible bodies at rest and under pointer, and captures a187-* GlassCamera photographs",
          arguments: [true, false])
    func sidebarGlassControlsAndPhotographs(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        try await store.setTheme(dark ? .dark : .light)

        let mainCtrl = MainWindowController(store: store, createLiveWindow: false)
        let settingsCtrl = SettingsWindowController(store: store, theme: mainCtrl.theme)
        let mainSize = NSSize(width: 960, height: 680)
        let setSize = SettingsWindowController.preferredWindowSize

        try GlassStage.withActiveStage {
            let mainWin = GlassHiddenWindow(size: mainSize, dark: dark)
            defer { mainWin.finish() }
            let mainRoot = mainCtrl.workspaceRootView
            mainRoot.frame = CGRect(origin: .zero, size: mainSize)
            mainWin.contentView = mainRoot
            mainRoot.layoutSubtreeIfNeeded()

            let setWin = GlassHiddenWindow(size: setSize, dark: dark)
            setWin.isOpaque = false
            setWin.backgroundColor = .clear
            defer { setWin.finish() }
            let setCard = settingsCtrl.embeddedCardView
            setCard.frame = CGRect(origin: .zero, size: setSize)
            setWin.contentView = setCard
            setCard.layoutSubtreeIfNeeded()

            // Wait for NSGlassEffectView Metal setup.
            GlassStage.pass(0.45)

            // Verify all three sidebar controls still hold live NSGlassEffectView (!isPlain).
            let listPane = mainCtrl.sidebarViewController.listPaneView
            let toggleBody = mainCtrl.toolbarController.toolbarView.sidebarToggleGroup.glassBody
            let titleBody = listPane.titleGlassBody
            let plusButtons = descendants(of: KeelIconButton.self, in: listPane).filter { !$0.isHidden }
            let plusButton = try #require(plusButtons.first(where: { $0.symbolName == "plus" }))
            let plusBody = try #require(descendants(of: KeelGlassBody.self, in: plusButton).first)
            #expect(!toggleBody.isPlain && !descendants(of: NSGlassEffectView.self, in: toggleBody).isEmpty, "\(mode) sidebar toggle must be live glass")
            #expect(!titleBody.isPlain && !descendants(of: NSGlassEffectView.self, in: titleBody).isEmpty, "\(mode) list title must be live glass")
            #expect(!plusBody.isPlain && !descendants(of: NSGlassEffectView.self, in: plusBody).isEmpty, "\(mode) '+' button must be live glass")

            // Photograph main + Settings side by side (rest)
            let mainGlassShot = try #require(GlassCamera.photo(mainRoot, scale: 2))
            let setGlassShot = try #require(GlassCamera.photo(setCard, scale: 2))
            try saveSideBySideIfRequested(mainGlassShot, setGlassShot, dark: dark, name: "a187-side-by-side-\(mode).png")

            // Compare sidebar pixels between the two photographs!
            let mPx = mainGlassShot.color(atPointX: 140, y: 630)
            let sPx = setGlassShot.color(atPointX: 100, y: 380)
            let expectedSide = try srgb(KeelTheme.default.sidebarBackground, appearance: dark ? .darkAqua : .aqua)
            #expect(maxChannelDiff(mPx, sPx) <= 1.5, "\(mode) GlassCamera side-by-side mismatch: main=\(hexString(mPx)) settings=\(hexString(sPx))")
            #expect(maxChannelDiff(mPx, expectedSide) <= 1.5, "\(mode) GlassCamera main=\(hexString(mPx)) != \(hexString(expectedSide))")

            // Verify glass controls stand visibly apart from the plain sidebar ground (at rest).
            let controlRects: [(String, CGRect)] = [
                ("panelButton", mainRoot.convert(mainCtrl.toolbarController.toolbarView.sidebarToggleGroup.bounds, from: mainCtrl.toolbarController.toolbarView.sidebarToggleGroup)),
                ("listName", mainRoot.convert(titleBody.bounds, from: titleBody)),
                ("plus", mainRoot.convert(plusButton.bounds, from: plusButton))
            ]

            // Compare real glass against Reduce Transparency plain ground to verify Liquid Glass renders as a visible body.
            store.setDisplayOptions(reduceTransparency: true, increaseContrast: false, showBorders: false, reduceMotion: false)
            mainCtrl.syncFromStore()
            mainRoot.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)
            let mainPlainShot = try #require(GlassCamera.photo(mainRoot, scale: 2))
            for (name, rect) in controlRects {
                let peak = mainGlassShot.maxDifference(from: mainPlainShot, in: rect.insetBy(dx: -3, dy: -3))
                #expect(peak >= 6.0, "\(mode) \(name) glass vs plain diff too small at rest: peak=\(peak)")
            }

            // Restore live glass, hover each sidebar glass control + Settings row 1, and capture hover photo.
            store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            mainCtrl.syncFromStore()
            mainRoot.layoutSubtreeIfNeeded()
            GlassStage.pass(0.35)

            // Trigger hover on the list name, '+', and sidebar panel button for visual & pixel verification.
            let titlePt = mainRoot.convert(CGPoint(x: titleBody.bounds.midX, y: titleBody.bounds.midY), from: titleBody)
            if let moved = NSEvent.mouseEvent(
                with: .mouseMoved,
                location: NSPoint(x: titlePt.x, y: mainSize.height - titlePt.y),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: mainWin.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 0,
                pressure: 0
            ) {
                listPane.mouseMoved(with: moved)
            }
            let plusPt = mainRoot.convert(CGPoint(x: plusButton.bounds.midX, y: plusButton.bounds.midY), from: plusButton)
            if let enterPlus = NSEvent.enterExitEvent(
                with: .mouseEntered,
                location: NSPoint(x: plusPt.x, y: mainSize.height - plusPt.y),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: mainWin.windowNumber,
                context: nil,
                eventNumber: 2,
                trackingNumber: 0,
                userData: nil
            ) {
                plusButton.mouseEntered(with: enterPlus)
            }
            let togglePt = mainRoot.convert(
                CGPoint(x: mainCtrl.toolbarController.toolbarView.sidebarToggleGroup.bounds.midX, y: mainCtrl.toolbarController.toolbarView.sidebarToggleGroup.bounds.midY),
                from: mainCtrl.toolbarController.toolbarView.sidebarToggleGroup
            )
            if let enterToggle = NSEvent.enterExitEvent(
                with: .mouseEntered,
                location: NSPoint(x: togglePt.x, y: mainSize.height - togglePt.y),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: mainWin.windowNumber,
                context: nil,
                eventNumber: 3,
                trackingNumber: 0,
                userData: nil
            ) {
                mainCtrl.toolbarController.toolbarView.sidebarToggleGroup.mouseEntered(with: enterToggle)
            }
            if let setHover = NSEvent.mouseEvent(
                with: .mouseMoved,
                location: NSPoint(x: 100, y: setSize.height - 101),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: setWin.windowNumber,
                context: nil,
                eventNumber: 4,
                clickCount: 0,
                pressure: 0
            ) {
                setCard.subviews.first?.mouseMoved(with: setHover)
            }
            if let navHover = NSEvent.enterExitEvent(
                with: .mouseEntered,
                location: NSPoint(x: 120, y: mainSize.height - 106),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: mainWin.windowNumber,
                context: nil,
                eventNumber: 5,
                trackingNumber: 0,
                userData: nil
            ) {
                // Row 1 ("Trade") of main sidebar nav buttons
                let navButtons = mainCtrl.sidebarViewController.view.subviews.filter { $0.frame.height == KeelMetrics.sidebarRowHeight }
                if navButtons.count > 1 { navButtons[1].mouseEntered(with: navHover) }
            }
            GlassStage.pass(0.2)
            let mainHoverShot = try #require(GlassCamera.photo(mainRoot, scale: 2))
            let setHoverShot = try #require(GlassCamera.photo(setCard, scale: 2))
            try saveSideBySideIfRequested(mainHoverShot, setHoverShot, dark: dark, name: "a187-hover-\(mode).png")
            for (name, rect) in controlRects {
                let hoverVsRest = mainHoverShot.maxDifference(from: mainGlassShot, in: rect)
                #expect(hoverVsRest >= 3.0, "\(mode) \(name) hover look should differ visibly from rest: peak=\(hoverVsRest)")
            }

            // High-contrast side-by-side photograph
            let hcApp = NSAppearance(named: dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            mainWin.appearance = hcApp
            setWin.appearance = hcApp
            store.setDisplayOptions(reduceTransparency: false, increaseContrast: true, showBorders: false, reduceMotion: false)
            mainCtrl.syncFromStore()
            settingsCtrl.theme = mainCtrl.theme
            mainRoot.layoutSubtreeIfNeeded()
            setCard.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)
            let mainHC = try #require(GlassCamera.photo(mainRoot, scale: 2))
            let setHC = try #require(GlassCamera.photo(setCard, scale: 2))
            try saveSideBySideIfRequested(mainHC, setHC, dark: dark, name: "a187-high-contrast-\(mode).png")
            let hcExpected = try srgb(KeelTheme(increaseContrast: true).sidebarBackground, appearance: dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            #expect(maxChannelDiff(mainHC.color(atPointX: 140, y: 630), hcExpected) <= 1.5)
            #expect(maxChannelDiff(setHC.color(atPointX: 100, y: 380), hcExpected) <= 1.5)

            // Half-folded sidebar photograph (sidebar at half width = 148 pt)
            let stdApp = NSAppearance(named: dark ? .darkAqua : .aqua)
            mainWin.appearance = stdApp
            store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            mainCtrl.syncFromStore()
            mainRoot.layoutSubtreeIfNeeded()
            let halfW: CGFloat = 148
            mainCtrl.sidebarViewController.view.frame = CGRect(x: 0, y: 0, width: halfW, height: mainSize.height)
            mainCtrl.sidebarViewController.view.layoutSubtreeIfNeeded()
            mainCtrl.toolbarController.sidebarWidth = halfW
            mainCtrl.toolbarController.toolbarView.layoutSubtreeIfNeeded()
            if let unlocked = mainCtrl.sidebarViewController.view.superview,
               let contentCol = unlocked.subviews.first {
                contentCol.frame = CGRect(x: halfW, y: KeelMetrics.toolbarHeight, width: mainSize.width - halfW, height: mainSize.height - KeelMetrics.toolbarHeight)
                contentCol.layoutSubtreeIfNeeded()
            }
            GlassStage.pass(0.25)
            let halfFoldedShot = try #require(GlassCamera.photo(mainRoot, scale: 2))
            try savePictureIfRequested(halfFoldedShot, name: "a187-half-folded-\(mode).png")
            let halfPx = halfFoldedShot.color(atPointX: 74, y: 630)
            #expect(maxChannelDiff(halfPx, expectedSide) <= 1.5, "\(mode) half-folded sidebar pixel \(hexString(halfPx)) != \(hexString(expectedSide))")
        }

        await mainCtrl.shutdown()
        await store.shutdown()
    }

    // MARK: - 7. Contrast Check on Sidebar Ground (Dark & Light)

    @Test("Sidebar nav titles stay >= 4.5:1 even when main window is inactive and hovered in light mode")
    func sidebarNavTextStaysReadableWhenInactiveAndHovered() async throws {
        var settings = KeelSettings()
        settings.theme = .light
        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            user.marketMoves = false
            user.window.appearance = NSAppearance(named: .aqua)
            // Put Settings in front so main window becomes inactive.
            user.store.openSettings(pane: .general)
            _ = try #require(await user.opensWindow("settings"))
            await user.settle()
            #expect(user.controller.theme.isWindowInactive)

            // Hover over "Trade" (row 1) in main window while inactive.
            try await user.hover(over: .at(120, 106))
            let mainRoot = try #require(user.window.contentView)
            try GlassStage.withActiveStage {
                let shot = try snap(mainRoot)
                // Scan the text area of "Trade" (x=46..95, y=96..116) for its darkest ink pixel against the hovered ground.
                let hovBg = shot.color(atPointX: 230, y: 106)
                var darkest = hovBg
                var bestCR = 1.0
                for py in Int(98 * shot.scale)...Int(114 * shot.scale) {
                    for px in Int(46 * shot.scale)...Int(92 * shot.scale) {
                        let c = shot.pixelColor(x: px, y: py)
                        let ratio = contrast(c, hovBg)
                        if ratio > bestCR {
                            bestCR = ratio
                            darkest = c
                        }
                    }
                }
                #expect(bestCR >= 4.5,
                        "Inactive light hovered sidebar nav text contrast \(String(format: "%.2f", bestCR)):1 (ink=\(hexString(darkest)) on \(hexString(hovBg))) < 4.5:1")
            }
        }
    }
}
