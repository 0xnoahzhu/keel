import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A173: verifies that locking Keel while the main window is minimized immediately redacts its Dock tile
/// (`miniwindowImage` = application icon, `miniwindowTitle` = `"Keel"`) and flushes the complete lock screen
/// into its backing store without waiting for `didDeminiaturize`, covers every lock entry point and timing edge case,
/// hides Keel sheets, draws nothing on quotes while locked and minimized, and refreshes unlocked content cleanly
/// when unlocked while still minimized.
@Suite("A173: The Main Window in the Dock Shows Nothing While Locked", .serialized)
@MainActor
struct MainWindowMinimizedLockA173Tests {
    private static let picturesDir = ".build/pictures-of-mine"

    /// Recorded Dock tile mutation captured through `WindowOrderSystem` (`A173` round 3).
    struct TileWrite: Equatable {
        enum Kind: Equatable {
            case title(String?)
            case image(hasImage: Bool, identity: ObjectIdentifier?)
        }

        let windowNumber: Int
        let windowTitle: String
        let kind: Kind
        let source: String
    }

    /// Captures every Dock tile write performed through `WindowOrderSystem`, both per test and across the whole A173 suite.
    @MainActor
    final class TileWriteRecorder {
        static var suiteWrites: [TileWrite] = []

        private(set) var writes: [TileWrite] = []
        private let source: String

        init(source: String) {
            self.source = source
        }

        func clear() {
            writes.removeAll()
        }

        func install(into system: WindowOrderSystem, server: LockWindowOrderA167Tests.VirtualWindowServer) {
            let baseSetTitle = system.setMiniwindowTitle
            system.setMiniwindowTitle = { [weak self, weak server] win, title in
                let num = server?.number(for: win) ?? win.windowNumber
                baseSetTitle(win, title)
                let observedTitle: String? = title.isEmpty ? title : win.miniwindowTitle
                let record = TileWrite(
                    windowNumber: num,
                    windowTitle: win.title,
                    kind: .title(observedTitle),
                    source: self?.source ?? ""
                )
                self?.writes.append(record)
                Self.suiteWrites.append(record)
            }
            let baseSetImage = system.setMiniwindowImage
            system.setMiniwindowImage = { [weak self, weak server] win, image in
                let num = server?.number(for: win) ?? win.windowNumber
                let record = TileWrite(
                    windowNumber: num,
                    windowTitle: win.title,
                    kind: .image(hasImage: image != nil, identity: image.map(ObjectIdentifier.init)),
                    source: self?.source ?? ""
                )
                self?.writes.append(record)
                Self.suiteWrites.append(record)
                baseSetImage(win, image)
            }
        }

        func titleWrites(for windowNumber: Int? = nil) -> [(windowNumber: Int, title: String?, source: String)] {
            writes.compactMap { write in
                if let windowNumber, write.windowNumber != windowNumber { return nil }
                if case .title(let title) = write.kind {
                    return (write.windowNumber, title, write.source)
                }
                return nil
            }
        }

        func imageWrites(for windowNumber: Int? = nil) -> [(windowNumber: Int, hasImage: Bool, identity: ObjectIdentifier?, source: String)] {
            writes.compactMap { write in
                if let windowNumber, write.windowNumber != windowNumber { return nil }
                if case .image(let hasImage, let identity) = write.kind {
                    return (write.windowNumber, hasImage, identity, write.source)
                }
                return nil
            }
        }
    }

    private static func renderBackingSnapshot(
        of view: NSView,
        appearance appearanceName: NSAppearance.Name,
        scale: CGFloat = 1.0
    ) throws -> NSBitmapImageRep {
        let bitmap = try OffscreenRenderer.renderBitmap(
            view: view,
            size: view.bounds.size,
            appearance: appearanceName,
            scale: scale
        )
        return bitmap
    }

    private func bitmapPixelsEqual(_ lhs: NSBitmapImageRep, _ rhs: NSBitmapImageRep) -> Bool {
        guard lhs.pixelsWide == rhs.pixelsWide,
              lhs.pixelsHigh == rhs.pixelsHigh,
              lhs.bitsPerPixel == rhs.bitsPerPixel,
              lhs.bytesPerRow == rhs.bytesPerRow,
              let lp = lhs.bitmapData,
              let rp = rhs.bitmapData else {
            return false
        }
        let byteCount = lhs.bytesPerRow * lhs.pixelsHigh
        return memcmp(lp, rp, byteCount) == 0
    }

    private func countDifferentPixels(_ lhs: NSBitmapImageRep, _ rhs: NSBitmapImageRep) -> Int {
        guard lhs.pixelsWide == rhs.pixelsWide, lhs.pixelsHigh == rhs.pixelsHigh else { return Int.max }
        var diff = 0
        for y in stride(from: 0, to: lhs.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: lhs.pixelsWide, by: 2) {
                guard let c1 = lhs.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      let c2 = rhs.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(c1.redComponent - c2.redComponent) > 0.01
                    || abs(c1.greenComponent - c2.greenComponent) > 0.01
                    || abs(c1.blueComponent - c2.blueComponent) > 0.01 {
                    diff += 1
                }
            }
        }
        return diff
    }

    private func savePicture(_ bitmap: NSBitmapImageRep, named filename: String) throws {
        let dir = URL(fileURLWithPath: Self.picturesDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: dir.appendingPathComponent(filename, isDirectory: false), options: .atomic)
    }

    private func installServerCapturingMainFlush(
        for user: AppUser,
        appearance appearanceName: NSAppearance.Name = .darkAqua,
        source: String = #function
    ) -> (
        server: LockWindowOrderA167Tests.VirtualWindowServer,
        tiles: TileWriteRecorder,
        mainFlushes: () -> [NSBitmapImageRep],
        clearFlushes: () -> Void
    ) {
        let server = LockWindowOrderA167Tests.VirtualWindowServer()
        server.install(into: user.controller.windowOrder)
        let tiles = TileWriteRecorder(source: source)
        tiles.install(into: user.controller.windowOrder, server: server)
        let main = user.window
        let baseFlush = user.controller.windowOrder.flushWindowContent
        var captured: [NSBitmapImageRep] = []
        user.controller.windowOrder.flushWindowContent = { [weak main] win in
            baseFlush(win)
            if let main, win === main, let content = win.contentView {
                if let bmp = try? Self.renderBackingSnapshot(of: content, appearance: appearanceName) {
                    captured.append(bmp)
                }
            }
        }
        return (server, tiles, { captured }, { captured.removeAll() })
    }

    private func miniaturizeMain(_ user: AppUser, server: LockWindowOrderA167Tests.VirtualWindowServer) async {
        let main = user.window
        NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: main)
        server.miniaturize(main)
        NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: main)
        await user.settle()
    }

    private func deminiaturizeMain(_ user: AppUser, server: LockWindowOrderA167Tests.VirtualWindowServer) async {
        let main = user.window
        main.deminiaturize(nil)
        server.showAtFront(main, makeKey: true)
        NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: main)
        await user.settle()
    }

    // MARK: - Round 4 Shared Invariant & Card Drawing / VoiceOver Helpers

    /// Shared invariant helper (`A173` round 4): whenever Keel is not locked, no content of any window of the app
    /// (main, auxiliary windows and cards, popped-out chart windows and panes, floating Peek) may be hidden or
    /// hidden from VoiceOver.
    static func assertNoWindowContentHiddenWhenUnlocked(
        _ controller: MainWindowController,
        context: String = "",
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard !controller.store.isLocked else { return }
        let prefix = context.isEmpty ? "" : "\(context): "

        if let main = controller.window {
            #expect(main.contentView?.isHidden == false,
                    "\(prefix)main window contentView must not be hidden while unlocked",
                    sourceLocation: sourceLocation)
            #expect(main.contentView?.isAccessibilityHidden() == false,
                    "\(prefix)main window contentView must be reachable for VoiceOver while unlocked",
                    sourceLocation: sourceLocation)
        }
        #expect(controller.lockScreenCoverView.isHidden == true,
                "\(prefix)lock cover must be hidden while unlocked",
                sourceLocation: sourceLocation)

        if let auxHost = controller.auxiliaryWindows {
            for (id, win) in auxHost.windows {
                #expect(win.contentView?.isHidden == false,
                        "\(prefix)auxiliary window '\(id)' contentView must not be hidden while unlocked",
                        sourceLocation: sourceLocation)
                #expect(win.contentView?.isAccessibilityHidden() == false,
                        "\(prefix)auxiliary window '\(id)' contentView must be reachable for VoiceOver while unlocked",
                        sourceLocation: sourceLocation)
            }
            for card in auxHost.cards {
                #expect(!card.isHidden,
                        "\(prefix)auxiliary card \(type(of: card)) must not be hidden while unlocked",
                        sourceLocation: sourceLocation)
                #expect(!card.isAccessibilityHidden(),
                        "\(prefix)auxiliary card \(type(of: card)) must be reachable for VoiceOver while unlocked",
                        sourceLocation: sourceLocation)
            }
        }

        for (setId, ctrl) in controller.chartsPageViewController.popOutWindows {
            if let win = ctrl.window {
                #expect(win.contentView?.isHidden == false,
                        "\(prefix)chart window '\(setId)' contentView must not be hidden while unlocked",
                        sourceLocation: sourceLocation)
                #expect(win.contentView?.isAccessibilityHidden() == false,
                        "\(prefix)chart window '\(setId)' contentView must be reachable for VoiceOver while unlocked",
                        sourceLocation: sourceLocation)
            }
        }
        for (setId, pane) in controller.chartsPageViewController.popOutPanes {
            #expect(!pane.isHidden,
                    "\(prefix)chart pane '\(setId)' must not be hidden while unlocked",
                    sourceLocation: sourceLocation)
            #expect(!pane.isAccessibilityHidden(),
                    "\(prefix)chart pane '\(setId)' must be reachable for VoiceOver while unlocked",
                    sourceLocation: sourceLocation)
        }

        if let panel = controller.peekContainerController.floatingPanel {
            #expect(panel.contentView?.isHidden == false,
                    "\(prefix)floating Peek panel contentView must not be hidden while unlocked",
                    sourceLocation: sourceLocation)
            #expect(panel.contentView?.isAccessibilityHidden() == false,
                    "\(prefix)floating Peek panel contentView must be reachable for VoiceOver while unlocked",
                    sourceLocation: sourceLocation)
        }
    }

    /// Collects VoiceOver-reachable labels from `window.contentView`, stopping at any hidden or
    /// accessibility-hidden view (mirroring how VoiceOver traverses an `NSWindow`).
    private func reachableVoiceOverLabels(in window: NSWindow) -> [String] {
        guard let content = window.contentView,
              !content.isHidden,
              !content.isAccessibilityHidden() else {
            return []
        }
        var labels: [String] = []
        var seen = Set<ObjectIdentifier>()

        @MainActor func walk(_ element: AnyObject, depth: Int) {
            guard depth < 40 else { return }
            let oid = ObjectIdentifier(element)
            guard seen.insert(oid).inserted else { return }
            if let view = element as? NSView {
                guard !view.isHidden, !view.isAccessibilityHidden() else { return }
            } else if let obj = element as? NSObject,
                      obj.responds(to: NSSelectorFromString("isAccessibilityHidden")),
                      (obj.value(forKey: "isAccessibilityHidden") as? Bool) == true {
                return
            }
            if let obj = element as? NSObject {
                for key in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                    if obj.responds(to: NSSelectorFromString(key)),
                       let text = obj.value(forKey: key) as? String,
                       !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        labels.append(text)
                    }
                }
                if obj.responds(to: NSSelectorFromString("accessibilityChildren")),
                   let children = obj.value(forKey: "accessibilityChildren") as? [AnyObject] {
                    for child in children { walk(child, depth: depth + 1) }
                }
            }
            if let view = element as? NSView {
                for sub in view.subviews { walk(sub, depth: depth + 1) }
            }
        }

        walk(content, depth: 0)
        return labels
    }

    /// Renders `window`'s content region as the window displays it (through its frame superview so a hidden
    /// `contentView` draws only the window's ground color, exactly as in AppKit) and verifies that the card body
    /// below the titlebar contains real drawn content (not all ground pixels).
    private func assertWindowShownReachableAndDrawn(
        _ window: NSWindow,
        appearance appearanceName: NSAppearance.Name = .darkAqua,
        expectedVoiceOverSubstring: String,
        context: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let content = try #require(window.contentView, "\(context): window must have contentView", sourceLocation: sourceLocation)
        #expect(!content.isHidden, "\(context): contentView must not be hidden", sourceLocation: sourceLocation)
        #expect(!content.isAccessibilityHidden(), "\(context): contentView must not be accessibility-hidden", sourceLocation: sourceLocation)

        let labels = reachableVoiceOverLabels(in: window)
        #expect(!labels.isEmpty, "\(context): VoiceOver must reach elements inside the window", sourceLocation: sourceLocation)
        #expect(
            labels.contains { $0.localizedCaseInsensitiveContains(expectedVoiceOverSubstring) },
            "\(context): VoiceOver labels must include '\(expectedVoiceOverSubstring)', got \(labels.prefix(12))",
            sourceLocation: sourceLocation
        )

        // Render via the window's frame superview (NSThemeFrame) so AppKit itself honors `content.isHidden`:
        // if `content.isHidden == true`, the body below the titlebar draws ONLY the ground color.
        let appearance = try #require(NSAppearance(named: appearanceName))
        let previousAppearance = window.appearance
        window.appearance = appearance
        defer { window.appearance = previousAppearance }

        var savedGlass: [(NSView, KeelTheme)] = []
        @MainActor func switchGlassToPlain(_ node: NSView) {
            if let body = node as? KeelGlassBody {
                savedGlass.append((body, body.theme))
                var plain = body.theme
                plain.reduceTransparency = true
                body.theme = plain
            } else if let lens = node as? KeelGlassLens {
                savedGlass.append((lens, lens.theme))
                var plain = lens.theme
                plain.reduceTransparency = true
                lens.theme = plain
            }
            for sub in node.subviews { switchGlassToPlain(sub) }
        }
        switchGlassToPlain(content)
        defer {
            for (node, theme) in savedGlass {
                if let body = node as? KeelGlassBody { body.theme = theme }
                else if let lens = node as? KeelGlassLens { lens.theme = theme }
            }
        }

        let drawHost = content.superview ?? content
        let drawRect = content.superview != nil ? content.frame : content.bounds
        let size = drawRect.size
        #expect(size.width >= 100 && size.height >= 100, "\(context): window content size too small: \(size)", sourceLocation: sourceLocation)

        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width.rounded()),
            pixelsHigh: Int(size.height.rounded()),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )?.retagging(with: .sRGB))
        bitmap.size = size

        var groundRGB: (r: CGFloat, g: CGFloat, b: CGFloat) = (0, 0, 0)
        appearance.performAsCurrentDrawingAppearance {
            content.needsLayout = true
            content.layoutSubtreeIfNeeded()
            content.needsDisplay = true
            drawHost.cacheDisplay(in: drawRect, to: bitmap)
            let resolvedGround = (window.backgroundColor ?? KeelTheme.default.background).usingColorSpace(.sRGB)
            groundRGB = (
                resolvedGround?.redComponent ?? 0,
                resolvedGround?.greenComponent ?? 0,
                resolvedGround?.blueComponent ?? 0
            )
        }

        // Inspect the card body below the 56 pt titlebar (away from the macOS close button).
        let startY = min(bitmap.pixelsHigh - 1, 56)
        let cornerPixel = bitmap.colorAt(x: min(4, bitmap.pixelsWide - 1), y: startY)?.usingColorSpace(.sRGB)
        let cornerRGB = (
            r: cornerPixel?.redComponent ?? groundRGB.r,
            g: cornerPixel?.greenComponent ?? groundRGB.g,
            b: cornerPixel?.blueComponent ?? groundRGB.b
        )
        var nonGroundPixels = 0
        var nonCornerPixels = 0
        var colors = Set<UInt32>()
        for y in stride(from: startY, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(c.redComponent - groundRGB.r) > 0.02
                    || abs(c.greenComponent - groundRGB.g) > 0.02
                    || abs(c.blueComponent - groundRGB.b) > 0.02 {
                    nonGroundPixels += 1
                }
                if abs(c.redComponent - cornerRGB.r) > 0.02
                    || abs(c.greenComponent - cornerRGB.g) > 0.02
                    || abs(c.blueComponent - cornerRGB.b) > 0.02 {
                    nonCornerPixels += 1
                }
                let r = Int((c.redComponent * 255.0).rounded())
                let g = Int((c.greenComponent * 255.0).rounded())
                let b = Int((c.blueComponent * 255.0).rounded())
                colors.insert(UInt32((r >> 2) << 12 | (g >> 2) << 6 | (b >> 2)))
            }
        }
        #expect(
            nonGroundPixels > 200 && nonCornerPixels > 200 && colors.count >= 6,
            "\(context): card body pixels must not be all ground (nonGround=\(nonGroundPixels), nonCorner=\(nonCornerPixels), distinctColors=\(colors.count))",
            sourceLocation: sourceLocation
        )
    }

    // MARK: - Point 1: Minimized Main Window at Lock Draws Full Lock Screen & Redacts Dock Tile

    @Test("Point 1: minimized main window redacts Dock tile and flushes full lock screen identical to open lock screen in dark/light and English/Chinese")
    func minimizedMainWindowDrawsFullLockScreenMatchingOpenWindow() async throws {
        let cases: [(tag: String, theme: AppearanceThemeChoice, appearance: NSAppearance.Name, language: AppLanguageChoice)] = [
            ("en-dark", .dark, .darkAqua, .english),
            ("en-light", .light, .aqua, .english),
            ("zh-dark", .dark, .darkAqua, .simplifiedChinese),
            ("zh-light", .light, .aqua, .simplifiedChinese)
        ]

        for spec in cases {
            var settings = KeelSettings()
            settings.theme = spec.theme
            settings.language = spec.language

            // Reference: open window locked directly on the same canonical clock and market.
            var referenceBitmap: NSBitmapImageRep?
            var referenceCandleCount = 0
            var referenceLastPrice: String?
            var referenceClockText: String?
            try await AppUser.opensKeel(settings: settings) { openUser in
                openUser.marketMoves = false
                await openUser.store.setHoldPrices(true)
                #expect(await openUser.store.lockWorkspace())
                #expect(await openUser.waits {
                    openUser.controller.lockScreenCoverView.viewModel.chart(width: 1200, height: 600).candles.count > 10
                })
                await openUser.store.market.settled()
                await openUser.settle()
                let content = try #require(openUser.window.contentView)
                referenceBitmap = try Self.renderBackingSnapshot(of: content, appearance: spec.appearance)
                let chart = try #require(openUser.controller.lockScreenCoverView.chartView.lastRenderedChart)
                referenceCandleCount = chart.candles.count
                referenceLastPrice = chart.lastPrice?.text
                referenceClockText = chart.now.text
                #expect(AppUserStage.screenIsEmpty)
            }
            let openBitmap = try #require(referenceBitmap)
            #expect(referenceCandleCount > 10, "reference lock screen must have 15m candles (\(spec.tag))")
            #expect(referenceLastPrice != nil, "reference lock screen must have last price tag (\(spec.tag))")

            // Target: main window minimized BEFORE locking; NEVER deminiaturized before inspecting backing!
            try await AppUser.opensKeel(settings: settings) { user in
                user.marketMoves = false
                await user.store.setHoldPrices(true)
                let harness = self.installServerCapturingMainFlush(for: user, appearance: spec.appearance)
                let server = harness.server
                let main = user.window
                server.showAtFront(main, makeKey: true)

                await self.miniaturizeMain(user, server: server)
                #expect(server.isMiniaturized(main))
                #expect(!user.store.isMainWindowSeen)

                server.clearCalls()
                harness.clearFlushes()
                #expect(await user.store.lockWorkspace())
                await user.settle()
                await user.store.market.settled()
                await user.settle()

                // Still minimized — didDeminiaturize has NOT arrived!
                #expect(server.isMiniaturized(main))
                #expect(!user.store.isMainWindowSeen)
                #expect(main.contentView?.isHidden == false, "main contentView must remain visible so LockScreenCoverView draws (\(spec.tag))")
                #expect(user.controller.lockScreenCoverView.isHidden == false, "lock cover must be visible (\(spec.tag))")
                #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage, "Dock image must be app icon (\(spec.tag))")
                #expect(main.miniwindowTitle == "Keel", "Dock title must be Keel (\(spec.tag))")

                let mainNum = server.number(for: main)
                let flushCount = server.calls.filter { $0 == .flushContent(mainNum) }.count
                #expect(flushCount >= 1, "minimized main window backing must be flushed at lock time (\(spec.tag))")

                let flushedBitmap = try #require(harness.mainFlushes().last, "expected captured backing bitmap on lock flush (\(spec.tag))")
                let retinaPicture = try Self.renderBackingSnapshot(of: try #require(main.contentView), appearance: spec.appearance, scale: 2.0)
                try self.savePicture(retinaPicture, named: "a173-first-frame-\(spec.tag).png")

                let renderedChart = try #require(user.controller.lockScreenCoverView.chartView.lastRenderedChart)
                #expect(renderedChart.candles.count == referenceCandleCount,
                        "minimized lock screen candle count (\(renderedChart.candles.count)) must match open lock screen (\(referenceCandleCount)) (\(spec.tag))")
                #expect(renderedChart.lastPrice?.text == referenceLastPrice,
                        "minimized lock screen last price (\(renderedChart.lastPrice?.text ?? "nil")) must match open (\(referenceLastPrice ?? "nil")) (\(spec.tag))")
                #expect(renderedChart.now.text == referenceClockText,
                        "minimized lock screen clock tag must match open (\(spec.tag))")
                if spec.language == .simplifiedChinese {
                    // "Enter 6-character PIN" in Simplified Chinese
                    #expect(user.controller.lockScreenCoverView.messageView.text == "\u{8F93}\u{5165} 6 \u{4F4D} PIN \u{7801}")
                } else {
                    #expect(user.controller.lockScreenCoverView.messageView.text == "Enter 6-character PIN")
                }
                #expect(self.bitmapPixelsEqual(flushedBitmap, openBitmap),
                        "minimized lock screen backing must match open lock screen pixel-for-pixel (\(spec.tag), diff=\(self.countDifferentPixels(flushedBitmap, openBitmap)))")

                // After opening from Dock, the lock screen goes on living as today (can enter PIN and unlock).
                await self.deminiaturizeMain(user, server: server)
                #expect(user.store.isMainWindowSeen)
                #expect(user.store.isLocked)
                await user.type("123456")
                #expect(await user.waits { !user.store.isLocked })
                Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "Point1(\(spec.tag))")
                self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "Point1(\(spec.tag))")
                #expect(AppUserStage.screenIsEmpty)
            }
        }
    }

    // MARK: - Point 2: Every Way to the Lock While Minimized

    @Test("Point 2: Command-L, toolbar Lock button, menu Keel > Lock Keel, idle clock, and Mac sleep all redact and flush minimized main window")
    func everyLockEntryPointRedactsAndFlushesMinimizedMainWindow() async throws {
        // 1. Command-L
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            harness.server.showAtFront(user.window, makeKey: true)
            await self.miniaturizeMain(user, server: harness.server)
            harness.server.clearCalls()
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(user.window.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(user.window.miniwindowTitle == "Keel")
            #expect(harness.server.calls.contains(.flushContent(harness.server.number(for: user.window))))
            #expect(AppUserStage.screenIsEmpty)
        }

        // 2. Toolbar Lock button
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            harness.server.showAtFront(user.window, makeKey: true)
            await self.miniaturizeMain(user, server: harness.server)
            harness.server.clearCalls()
            user.controller.toolbarController.toolbarView.lockGroup.onSelect?("lock")
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(user.window.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(user.window.miniwindowTitle == "Keel")
            #expect(harness.server.calls.contains(.flushContent(harness.server.number(for: user.window))))
            #expect(AppUserStage.screenIsEmpty)
        }

        // 3. Menu Keel > Lock Keel
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            harness.server.showAtFront(user.window, makeKey: true)
            await self.miniaturizeMain(user, server: harness.server)
            harness.server.clearCalls()
            try await user.chooses("Keel", "Lock Keel")
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(user.window.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(user.window.miniwindowTitle == "Keel")
            #expect(harness.server.calls.contains(.flushContent(harness.server.number(for: user.window))))
            #expect(AppUserStage.screenIsEmpty)
        }

        // 4. By the clock (idle auto-lock timeout while minimized)
        var idleSettings = KeelSettings()
        idleSettings.autoLockTimeout = .minutes5
        try await AppUser.opensKeel(settings: idleSettings) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            harness.server.showAtFront(user.window, makeKey: true)
            await self.miniaturizeMain(user, server: harness.server)
            harness.server.clearCalls()

            user.clock.advance(by: .seconds(5 * 60 + 2))
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(user.store.lockState?.lockReason == .idleTimeout)
            #expect(user.window.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(user.window.miniwindowTitle == "Keel")
            #expect(harness.server.calls.contains(.flushContent(harness.server.number(for: user.window))))
            #expect(AppUserStage.screenIsEmpty)
        }

        // 5. Mac going to sleep (NSWorkspace.willSleepNotification through AppDelegate)
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            harness.server.showAtFront(user.window, makeKey: true)
            let delegate = AppDelegate(isHeadless: true)
            let testWorkspace = NotificationCenter()
            delegate.installSystemLockObservers(
                workspaceCenter: testWorkspace,
                targetStore: user.store
            )
            defer { delegate.removeSystemLockObservers() }

            await self.miniaturizeMain(user, server: harness.server)
            harness.server.clearCalls()

            testWorkspace.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(user.store.lockState?.lockReason == .systemSleep)
            #expect(user.window.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(user.window.miniwindowTitle == "Keel")
            #expect(harness.server.calls.contains(.flushContent(harness.server.number(for: user.window))))
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - Point 3 & 4: Every Moment and After Unlocking

    @Test("Point 3 & 4: minimizing just now, open and re-minimize while locked, double lock, unlock and minimize at once, and restore after unlock")
    func everyMomentAndUnlockRestore() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            let server = harness.server
            let main = user.window
            let mainNum = server.number(for: main)
            server.showAtFront(main, makeKey: true)

            // (a) Minimizing just now: willMiniaturize arrived, didMiniaturize has NOT arrived yet.
            server.clearCalls()
            NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: main)
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")
            #expect(server.calls.contains(.flushContent(mainNum)),
                    "lock during in-flight miniaturize must flush lock screen before didMiniaturize")

            // Now didMiniaturize arrives: picture MUST be taken again!
            server.clearCalls()
            server.miniaturize(main)
            NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: main)
            await user.settle()
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")
            #expect(server.calls.contains(.flushContent(mainNum)),
                    "when didMiniaturize arrives while locked, the picture must be taken again")

            // (b) Opened from Dock while locked, then minimized AGAIN while still locked.
            await self.deminiaturizeMain(user, server: server)
            #expect(user.store.isLocked && user.store.isMainWindowSeen)
            // Switch lock stock while open to confirm re-minimize captures fresh lock state.
            await user.controller.lockScreenCoverView.viewModel.chooseStock("AAPL")
            await user.settle()

            server.clearCalls()
            await self.miniaturizeMain(user, server: server)
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")
            #expect(server.calls.contains(.flushContent(mainNum)),
                    "re-minimizing while locked must take the picture again")

            // (c) Locked twice in a row (idempotent while already locked).
            #expect(await user.store.lockWorkspace() == false)
            await user.settle()
            #expect(user.store.isLocked)
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")

            // (d) Unlock after minimize -> open -> re-minimize: Dock tile and cover restored, nothing stays covered.
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "Point3&4(d)")
            #expect(!user.store.isLocked)
            #expect(main.miniwindowImage == nil)
            #expect(main.miniwindowTitle == "Keel")
            #expect(user.controller.lockScreenCoverView.isHidden == true)
            #expect(main.contentView?.isHidden == false)

            // (e) Second lock cycle in a row while still minimized.
            server.clearCalls()
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")
            #expect(server.calls.contains(.flushContent(mainNum)))

            // (f) Open from Dock, unlock and minimize at once.
            await self.deminiaturizeMain(user, server: server)
            _ = await user.store.enterLockPINText("123456")
            NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: main)
            server.miniaturize(main)
            NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: main)
            await user.settle()
            #expect(!user.store.isLocked)
            #expect(main.miniwindowImage == nil)
            #expect(main.miniwindowTitle == "Keel")
            #expect(user.controller.lockScreenCoverView.isHidden == true)
            #expect(main.contentView?.isHidden == false)
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "Point3&4(f)")
            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "Point3&4")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Point 3: Keel started locked and minimized before it was ever unlocked redacts Dock tile and flushes full lock screen")
    func startedLockedAndMinimizedBeforeUnlock() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a173-launch-lock")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secrets = InMemorySecretStore()
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: folder),
            secretStore: secrets,
            biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")

        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            let server = harness.server
            let main = user.window
            let mainNum = server.number(for: main)
            #expect(user.store.isLocked, "app must start locked when PIN exists")

            server.clearCalls()
            harness.clearFlushes()
            await self.miniaturizeMain(user, server: server)
            await user.store.market.settled()
            await user.settle()

            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")
            #expect(server.calls.contains(.flushContent(mainNum)))
            let chart = try #require(user.controller.lockScreenCoverView.chartView.lastRenderedChart)
            #expect(chart.candles.count > 10, "launch-locked minimized main window must have candles")

            // Unlock later restores tile cleanly: empty main.title gives "Keel" (never nil / process name).
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "Point3LaunchLocked")
            #expect(!user.store.isLocked)
            #expect(main.miniwindowImage == nil)
            #expect(main.miniwindowTitle == "Keel")
            #expect(user.controller.lockScreenCoverView.isHidden == true)
            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "Point3LaunchLocked")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - Point 5: Names (Dock, Window Menu, Mission Control / Window Title, VoiceOver)

    @Test("Point 5: while locked, Dock title is Keel, Window menu is disabled and empty, main title leaks nothing, and VoiceOver exposes only lock screen")
    func namesAndVoiceOverLeakNothingWhileLocked() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            harness.server.showAtFront(user.window, makeKey: true)
            await self.miniaturizeMain(user, server: harness.server)

            #expect(await user.store.lockWorkspace())
            await user.settle()

            #expect(user.window.miniwindowTitle == "Keel")
            #expect(!user.window.title.contains("DU0000000") && !user.window.title.contains("NVDA"))

            user.menuController.rebuildMainMenu()
            let windowMenuItem = user.menuController.mainMenu.items.first {
                $0.title == "Window" || $0.submenu?.title == "Window"
            }
            #expect(windowMenuItem?.isEnabled == false)
            #expect(windowMenuItem?.submenu?.items.isEmpty == true)

            let spoken = user.describesWindow()
            #expect(!spoken.contains("DU0000000") && !spoken.contains("5,640") && !spoken.contains("Buy"))
            #expect(user.controller.lockScreenCoverView.accessibilityLabel() == "Keel")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - Point 6: Keel Sheet Open in Main Window at Lock Is Gone from the Picture

    @Test("Point 6: open Keel sheet (Order Window) in main window is gone from Dock tile and flushed backing on lock")
    func openKeelSheetGoneFromFlushedBackingOnLock() async throws {
        var darkSettings = KeelSettings()
        darkSettings.theme = .dark

        // Reference clean lock screen.
        var cleanLockBitmap: NSBitmapImageRep?
        try await AppUser.opensKeel(settings: darkSettings) { ref in
            ref.marketMoves = false
            await ref.store.setHoldPrices(true)
            #expect(await ref.store.lockWorkspace())
            #expect(await ref.waits {
                ref.controller.lockScreenCoverView.viewModel.chart(width: 1200, height: 600).candles.count > 10
            })
            await ref.store.market.settled()
            await ref.settle()
            let content = try #require(ref.window.contentView)
            cleanLockBitmap = try Self.renderBackingSnapshot(of: content, appearance: .darkAqua)
        }
        let expectedLockBitmap = try #require(cleanLockBitmap)

        try await AppUser.opensKeel(settings: darkSettings) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            let main = user.window
            server.showAtFront(main, makeKey: true)

            // 1. Open Order Window sheet for NVDA (contains account, symbol, price, quantity).
            _ = user.store.openOrderTicket(symbol: "NVDA", side: .buy)
            await user.settle()
            #expect(user.controller.orderWindowSheetController.view.isHidden == false)

            await self.miniaturizeMain(user, server: server)
            server.clearCalls()
            harness.clearFlushes()

            #expect(await user.store.lockWorkspace())
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            #expect(user.controller.orderWindowSheetController.view.isHidden == true, "Order Window sheet must be hidden on lock")
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")
            let flushedOrder = try #require(harness.mainFlushes().last, "expected flushed backing when locking over open Order Window sheet")
            #expect(self.bitmapPixelsEqual(flushedOrder, expectedLockBitmap),
                    "flushed lock screen must contain zero pixels of Order Window sheet (diff=\(self.countDifferentPixels(flushedOrder, expectedLockBitmap)))")

            // 2. Unlock, close Order Window, open Alert Window sheet, minimize, and lock -> also gone from flushed backing.
            await self.deminiaturizeMain(user, server: server)
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            try await Task.sleep(for: .milliseconds(350))
            await user.press(.escape)
            await user.settle()
            #expect(user.controller.orderWindowSheetController.view.isHidden == true)
            user.store.openSheet("alertwin", argument: "NVDA")
            await user.settle()
            #expect(user.controller.alertWindowSheetController.view.isHidden == false)

            await self.miniaturizeMain(user, server: server)
            server.clearCalls()
            harness.clearFlushes()

            #expect(await user.store.lockWorkspace())
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            #expect(user.controller.alertWindowSheetController.view.isHidden == true, "Alert Window sheet must be hidden on lock")
            let flushedAlert = try #require(harness.mainFlushes().last, "expected flushed backing when locking over open Alert Window sheet")
            #expect(self.bitmapPixelsEqual(flushedAlert, expectedLockBitmap),
                    "flushed lock screen must contain zero pixels of Alert Window sheet (diff=\(self.countDifferentPixels(flushedAlert, expectedLockBitmap)))")
            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "Point6")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - Point 8: While Locked and Minimized a Quote Draws Nothing; No Timer

    @Test("Point 8: while locked and minimized, incoming quotes trigger zero redraws, zero flushes, and zero lock timer")
    func quotesDrawNothingWhileLockedAndMinimized() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            let server = harness.server
            let main = user.window
            server.showAtFront(main, makeKey: true)

            // The lock reads its candles once and is then drawn once more, on a busy Mac later than everything else has come to rest.
            let cover = user.controller.lockScreenCoverView, drawsOnceMore = cover.onHiddenLockSnapshotReady
            var hasCandles = false
            cover.onHiddenLockSnapshotReady = {
                drawsOnceMore?()
                hasCandles = true
            }
            await self.miniaturizeMain(user, server: server)
            #expect(await user.store.lockWorkspace())
            try #require(await user.waits { hasCandles }, "The locked window must get its candles")
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            // Clear any dirty flags from initial lock flush.
            main.contentView?.layoutSubtreeIfNeeded()
            main.contentView?.displayIfNeeded()
            server.clearCalls()
            harness.clearFlushes()
            let reloadBefore = user.controller.lockScreenCoverView.reloadCount
            let chartDrawBefore = user.controller.lockScreenCoverView.chartView.drawCount

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePrice = user.store.quote(for: nvda)?.last ?? 185.0
            for step in 1...5 {
                let px = basePrice + Double(step) * 0.50
                user.broker.publishForTests([
                    .quoteUpdated(
                        contractId: nvda.id,
                        quote: Quote(
                            symbol: "NVDA",
                            last: px,
                            bid: px - 0.01,
                            ask: px + 0.01,
                            previousClose: 180.0,
                            lastTradeTimestamp: user.clock.now
                        )
                    )
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                await user.settle()
            }

            #expect(server.calls.isEmpty, "quotes while locked and minimized must not flush or reorder windows: \(server.calls)")
            #expect(harness.mainFlushes().isEmpty, "quotes while locked and minimized must not flush main backing")
            #expect(user.controller.lockScreenCoverView.reloadCount == reloadBefore,
                    "quotes while locked and minimized must not reload lock screen")
            #expect(user.controller.lockScreenCoverView.chartView.drawCount == chartDrawBefore,
                    "quotes while locked and minimized must not draw lock chart")
            #expect(user.controller.lockScreenCoverView.needsDisplay == false)
            #expect(user.controller.lockScreenCoverView.chartView.needsDisplay == false)
            #expect(user.controller.lockScreenCoverView.viewModel.hasActiveTimer == false,
                    "no lock timer may run while locked and minimized")
            #expect(user.store.market.needs(for: .lockScreen).isEmpty, "no .lockScreen market needs may remain while minimized")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    private func findPositionRow(
        in rows: [PortfolioPositionsTableRowViewModel],
        symbol: String
    ) -> PortfolioPositionsTableRowViewModel? {
        for row in rows {
            if row.kind == .position && row.underlyingSymbol == symbol {
                return row
            }
        }
        return nil
    }

    private func cellText(
        in row: PortfolioPositionsTableRowViewModel,
        column: PortfolioColumnId
    ) -> String? {
        for cell in row.cells {
            if cell.columnKey == column.rawValue {
                return cell.text
            }
        }
        return nil
    }

    // MARK: - Dedicated Test: Minimized Before the Lock, Minimized After Unlocking

    @Test("Minimized before lock, minimized after unlock: stays minimized, restores Dock tile, and updates backing with new price, position, and order")
    func minimizedBeforeLockMinimizedAfterUnlockHasFreshContent() async throws {
        var darkSettings = KeelSettings()
        darkSettings.theme = .dark
        try await AppUser.opensKeel(settings: darkSettings) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            let main = user.window
            let mainNum = server.number(for: main)
            server.showAtFront(main, makeKey: true)

            // Start on Portfolio showing Positions and working orders count.
            await user.press("1", .command)
            await user.settle()
            let preLockContent = try #require(main.contentView)
            let preLockBacking = try Self.renderBackingSnapshot(of: preLockContent, appearance: .darkAqua)
            let preLockVM = user.controller.portfolioPageViewController.tableView.portfolioViewModel
            let preLockNVDA = try #require(self.findPositionRow(in: preLockVM.positionsTab.rows, symbol: "NVDA"))
            let preLockNVDAQty = self.cellText(in: preLockNVDA, column: .quantity)
            let preLockOrderTabCount = preLockVM.tabs.first { $0.id == .orders }?.count ?? 0

            // Minimize main window BEFORE locking.
            await self.miniaturizeMain(user, server: server)
            #expect(server.isMiniaturized(main) && !server.isVisible(main))

            // Lock while minimized.
            #expect(await user.store.lockWorkspace())
            await user.settle()
            await user.store.market.settled()
            await user.settle()
            #expect(main.miniwindowImage === NSApplication.shared.applicationIconImage)
            #expect(main.miniwindowTitle == "Keel")

            // While locked and minimized: change prices, a position, AND an order!
            let account = user.store.shownAccount ?? "DU0000000"
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let updatedPrice = 249.75
            let updatedPositions: [Position] = try user.store.livePositions.map { pos in
                if pos.contract.id == nvda.id {
                    return try Position(
                        id: pos.id,
                        accountId: account,
                        contract: pos.contract,
                        quantity: pos.quantity + 50,
                        averagePrice: pos.averagePrice,
                        marketPrice: updatedPrice
                    )
                }
                return pos
            }
            let addedOrder = try Order(
                id: "ord-a173-new",
                orderId: 9173,
                accountId: account,
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                totalQuantity: 25,
                limitPrice: 240.00,
                tif: .day,
                status: .submitted
            )
            user.broker.publishForTests([
                .quoteUpdated(
                    contractId: nvda.id,
                    quote: Quote(
                        symbol: "NVDA",
                        last: updatedPrice,
                        bid: updatedPrice - 0.01,
                        ask: updatedPrice + 0.01,
                        previousClose: 180.0,
                        lastTradeTimestamp: user.clock.now
                    )
                ),
                .positionsUpdated(accountId: account, positions: updatedPositions),
                .orderUpdated(addedOrder)
            ])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()

            // Unlock while STILL minimized (never deminiaturize!).
            server.clearCalls()
            harness.clearFlushes()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()

            // Main window is STILL minimized and did NOT open!
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "MinimizedBeforeAndAfterUnlock")
            #expect(!user.store.isLocked)
            #expect(server.isMiniaturized(main), "main window must remain minimized after unlock")
            #expect(!server.isVisible(main), "main window must not open on unlock")
            #expect(!server.calls.contains(.deminiaturize(mainNum)))
            #expect(!server.calls.contains(.orderFront(mainNum)))
            #expect(!server.calls.contains(.makeKeyAndOrderFront(mainNum)))

            // Dock tile picture and name restored to normal; nothing stays covered.
            #expect(main.miniwindowImage == nil)
            #expect(main.miniwindowTitle == "Keel")
            #expect(user.controller.lockScreenCoverView.isHidden == true)
            #expect(main.contentView?.isHidden == false)

            // Content in Portfolio table AND in what was drawn into the backing is the NEW content!
            let postUnlockVM = user.controller.portfolioPageViewController.tableView.portfolioViewModel
            let postUnlockNVDA = try #require(self.findPositionRow(in: postUnlockVM.positionsTab.rows, symbol: "NVDA"))
            let postUnlockNVDAQty = self.cellText(in: postUnlockNVDA, column: .quantity)
            let postUnlockNVDALast = self.cellText(in: postUnlockNVDA, column: .last)
            let postUnlockOrderTabCount = postUnlockVM.tabs.first { $0.id == .orders }?.count ?? 0
            #expect(postUnlockNVDAQty != preLockNVDAQty,
                    "position quantity must reflect the change made while locked (\(postUnlockNVDAQty ?? "nil") vs \(preLockNVDAQty ?? "nil"))")
            #expect(postUnlockNVDALast == KeelFormat.price(updatedPrice),
                    "price must reflect the new price (\(postUnlockNVDALast ?? "nil") vs \(KeelFormat.price(updatedPrice)))")
            #expect(postUnlockOrderTabCount == preLockOrderTabCount + 1,
                    "orders tab count must reflect the order added while locked (\(postUnlockOrderTabCount) vs \(preLockOrderTabCount + 1))")
            #expect(postUnlockNVDA.workingOrderChipText != nil,
                    "NVDA row must show the working order added while locked")

            let unlockFlushes = harness.mainFlushes()
            #expect(unlockFlushes.count == 1, "unlocking while minimized must flush the refreshed backing once, got \(unlockFlushes.count)")
            let postUnlockBacking = try #require(unlockFlushes.first)
            #expect(!self.bitmapPixelsEqual(postUnlockBacking, preLockBacking),
                    "unlocked backing must draw the NEW content, not the pre-lock content")

            // Compare against the live refreshed content view right now -> must match pixel-for-pixel!
            let liveAfterUnlock = try Self.renderBackingSnapshot(of: preLockContent, appearance: .darkAqua)
            #expect(self.bitmapPixelsEqual(postUnlockBacking, liveAfterUnlock),
                    "flushed backing on unlock must match the live updated workspace content (diff=\(self.countDifferentPixels(postUnlockBacking, liveAfterUnlock)))")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    // MARK: - Round 3: No Tile Writes Without Lock, Every Lock/Minimize Order Twice, Edge-Case Windows, and Suite Write Audit

    private func miniaturizeChart(
        _ ctrl: ChartPopoutWindowController,
        server: LockWindowOrderA167Tests.VirtualWindowServer,
        user: AppUser
    ) async {
        guard let win = ctrl.window else { return }
        NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: win)
        server.miniaturize(win)
        ctrl.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: win))
        await user.settle()
    }

    private func deminiaturizeChart(
        _ ctrl: ChartPopoutWindowController,
        server: LockWindowOrderA167Tests.VirtualWindowServer,
        user: AppUser
    ) async {
        guard let win = ctrl.window else { return }
        win.deminiaturize(nil)
        server.showAtFront(win, makeKey: false)
        ctrl.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: win))
        await user.settle()
    }

    private func miniaturizeAuxiliary(
        _ win: AuxiliaryWindow,
        host: AuxiliaryWindowHost,
        server: LockWindowOrderA167Tests.VirtualWindowServer,
        user: AppUser
    ) async {
        NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: win)
        server.miniaturize(win)
        host.windowDidMiniaturize(Notification(name: NSWindow.didMiniaturizeNotification, object: win))
        await user.settle()
    }

    private func deminiaturizeAuxiliary(
        _ win: AuxiliaryWindow,
        host: AuxiliaryWindowHost,
        server: LockWindowOrderA167Tests.VirtualWindowServer,
        user: AppUser
    ) async {
        win.deminiaturize(nil)
        server.showAtFront(win, makeKey: false)
        host.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: win))
        await user.settle()
    }

    private func assertEveryTitleWriteNonEmpty(_ writes: [TileWrite], context: String) {
        for write in writes {
            if case .title(let title) = write.kind {
                let isNonEmpty = title.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
                #expect(isNonEmpty, "\(context): recorded nil or empty miniwindowTitle (\(String(describing: title))) for window #\(write.windowNumber) ('\(write.windowTitle)') in \(write.source)")
            }
        }
    }

    @Test("Round 3 (1): main (empty title), chart, and Settings minimize and open without any lock write nothing to tile and never flush")
    func minimizeAndOpenWithoutLockWritesNothingToTile() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            let server = harness.server
            let tiles = harness.tiles
            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true
            #expect(main.title.isEmpty, "main window must have empty title")

            // Open chart window ("Semis") and Settings while unlocked -> zero tile writes!
            tiles.clear()
            server.clearCalls()
            #expect(await user.store.popOutChartsSet(id: "semis"))
            user.store.openAuxiliaryWindow("settings")
            await user.settle()

            let semisCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let semis = try #require(semisCtrl.window)
            let settings = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            let auxHost = try #require(user.controller.auxiliaryWindows)

            #expect(tiles.writes.isEmpty, "opening chart and Settings while unlocked must not write to any Dock tile: \(tiles.writes)")
            #expect(!server.calls.contains {
                if case .flushContent = $0 { return true }
                return false
            }, "opening chart and Settings while unlocked must not flush backing: \(server.calls)")

            // Minimize and open main, chart, and Settings TWICE without any lock -> ZERO tile writes, ZERO flushes!
            for pass in 1...2 {
                tiles.clear()
                server.clearCalls()
                harness.clearFlushes()

                await self.miniaturizeMain(user, server: server)
                await self.deminiaturizeMain(user, server: server)

                await self.miniaturizeChart(semisCtrl, server: server, user: user)
                await self.deminiaturizeChart(semisCtrl, server: server, user: user)

                await self.miniaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                await self.deminiaturizeAuxiliary(settings, host: auxHost, server: server, user: user)

                #expect(tiles.writes.isEmpty, "pass \(pass): minimize/open without lock must write nothing to any tile: \(tiles.writes)")
                #expect(!server.calls.contains {
                    if case .flushContent = $0 { return true }
                    return false
                }, "pass \(pass): minimize/open without lock must not flush: \(server.calls)")
                #expect(main.miniwindowImage == nil)
                #expect(semis.miniwindowImage == nil)
                #expect(settings.miniwindowImage == nil)
            }
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 3 (2): lock, minimize, open, unlock in every order (twice) across main, chart, and Settings never writes nil/empty title, avoids redundant writes, and restores pictures")
    func lockMinimizeOpenUnlockInEveryOrderTwice() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            let server = harness.server
            let tiles = harness.tiles
            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            #expect(await user.store.popOutChartsSet(id: "semis"))
            user.store.openAuxiliaryWindow("settings")
            await user.settle()
            let semisCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let semis = try #require(semisCtrl.window)
            let settings = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            let auxHost = try #require(user.controller.auxiliaryWindows)

            let mainNum = server.number(for: main)
            let semisNum = server.number(for: semis)
            let settingsNum = server.number(for: settings)
            let semisOriginalTitle = semis.title
            let settingsOriginalTitle = settings.title
            let appIcon = NSApplication.shared.applicationIconImage
            let customPreLockImage = NSImage(size: NSSize(width: 32, height: 32))
            settings.miniwindowImage = customPreLockImage

            @MainActor
            func assertNoConsecutiveDuplicateWrites(_ writes: [TileWrite], context: String) {
                var lastTitleByWin: [Int: String?] = [:]
                var lastImageByWin: [Int: ObjectIdentifier?] = [:]
                for write in writes {
                    switch write.kind {
                    case .title(let title):
                        if let prev = lastTitleByWin[write.windowNumber] {
                            #expect(prev != title, "\(context): duplicate miniwindowTitle write \(String(describing: title)) for window #\(write.windowNumber)")
                        }
                        lastTitleByWin[write.windowNumber] = title
                    case .image(_, let identity):
                        if let prev = lastImageByWin[write.windowNumber] {
                            #expect(prev != identity, "\(context): duplicate miniwindowImage write for window #\(write.windowNumber)")
                        }
                        lastImageByWin[write.windowNumber] = identity
                    }
                }
            }

            @MainActor
            func assertRestored(context: String) {
                Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: context)
                #expect(!user.store.isLocked, "\(context): must be unlocked")
                #expect(main.miniwindowTitle == "Keel", "\(context): empty main title restores to Keel")
                #expect(semis.miniwindowTitle == semisOriginalTitle, "\(context): chart title restored")
                #expect(settings.miniwindowTitle == settingsOriginalTitle, "\(context): Settings title restored")
                #expect(main.miniwindowImage == nil, "\(context): main picture ends as it began (nil)")
                #expect(semis.miniwindowImage == nil, "\(context): chart picture ends as it began (nil)")
                #expect(settings.miniwindowImage === customPreLockImage, "\(context): Settings picture ends as it began")
            }

            // Order 1 (twice): minimize -> lock -> unlock -> open
            for pass in 1...2 {
                let tag = "Order1 pass \(pass)"
                tiles.clear()
                server.clearCalls()
                await self.miniaturizeMain(user, server: server)
                await self.miniaturizeChart(semisCtrl, server: server, user: user)
                await self.miniaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                #expect(tiles.writes.isEmpty, "\(tag): unlocked minimize must write nothing: \(tiles.writes)")

                #expect(await user.store.lockWorkspace())
                await user.settle()
                #expect(main.miniwindowImage === appIcon && main.miniwindowTitle == "Keel")
                #expect(semis.miniwindowImage === appIcon && semis.miniwindowTitle == "Keel")
                #expect(settings.miniwindowImage === appIcon && settings.miniwindowTitle == "Keel")

                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                assertRestored(context: tag)
                self.assertEveryTitleWriteNonEmpty(tiles.writes, context: tag)
                assertNoConsecutiveDuplicateWrites(tiles.writes, context: tag)

                // Opening after unlock writes nothing to any tile.
                tiles.clear()
                await self.deminiaturizeMain(user, server: server)
                await self.deminiaturizeChart(semisCtrl, server: server, user: user)
                await self.deminiaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                #expect(tiles.writes.isEmpty, "\(tag): open after unlock must write nothing: \(tiles.writes)")
            }

            // Order 2 (twice): minimize -> lock -> open -> unlock
            for pass in 1...2 {
                let tag = "Order2 pass \(pass)"
                tiles.clear()
                await self.miniaturizeMain(user, server: server)
                await self.miniaturizeChart(semisCtrl, server: server, user: user)
                await self.miniaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                #expect(tiles.writes.isEmpty, "\(tag): unlocked minimize must write nothing")

                #expect(await user.store.lockWorkspace())
                await user.settle()

                tiles.clear()
                await self.deminiaturizeMain(user, server: server)
                await self.deminiaturizeChart(semisCtrl, server: server, user: user)
                await self.deminiaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                #expect(tiles.writes.isEmpty, "\(tag): opening while already locked must not rewrite tile: \(tiles.writes)")

                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                assertRestored(context: tag)
                self.assertEveryTitleWriteNonEmpty(tiles.writes, context: tag)
                assertNoConsecutiveDuplicateWrites(tiles.writes, context: tag)
            }

            // Order 3 (twice): lock -> minimize -> open -> unlock
            for pass in 1...2 {
                let tag = "Order3 pass \(pass)"
                tiles.clear()
                #expect(await user.store.lockWorkspace())
                await user.settle()

                // Minimizing while already locked must NEVER nil out miniwindowImage and re-assign icon!
                let writesBeforeMin = tiles.writes.count
                await self.miniaturizeMain(user, server: server)
                await self.miniaturizeChart(semisCtrl, server: server, user: user)
                await self.miniaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                let writesDuringMin = Array(tiles.writes.dropFirst(writesBeforeMin))
                #expect(writesDuringMin.isEmpty, "\(tag): minimizing while already locked must not rewrite tile (no nil-then-icon): \(writesDuringMin)")

                await self.deminiaturizeMain(user, server: server)
                await self.deminiaturizeChart(semisCtrl, server: server, user: user)
                await self.deminiaturizeAuxiliary(settings, host: auxHost, server: server, user: user)

                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                assertRestored(context: tag)
                self.assertEveryTitleWriteNonEmpty(tiles.writes, context: tag)
                assertNoConsecutiveDuplicateWrites(tiles.writes, context: tag)
            }

            // Order 4 (twice): lock -> minimize -> unlock -> open
            for pass in 1...2 {
                let tag = "Order4 pass \(pass)"
                tiles.clear()
                #expect(await user.store.lockWorkspace())
                await user.settle()
                await self.miniaturizeMain(user, server: server)
                await self.miniaturizeChart(semisCtrl, server: server, user: user)
                await self.miniaturizeAuxiliary(settings, host: auxHost, server: server, user: user)

                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                assertRestored(context: tag)
                self.assertEveryTitleWriteNonEmpty(tiles.writes, context: tag)
                assertNoConsecutiveDuplicateWrites(tiles.writes, context: tag)

                tiles.clear()
                await self.deminiaturizeMain(user, server: server)
                await self.deminiaturizeChart(semisCtrl, server: server, user: user)
                await self.deminiaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                #expect(tiles.writes.isEmpty, "\(tag): open after unlock must write nothing: \(tiles.writes)")
            }

            // Order 5 (twice): lock -> unlock -> minimize -> open
            for pass in 1...2 {
                let tag = "Order5 pass \(pass)"
                tiles.clear()
                #expect(await user.store.lockWorkspace())
                await user.settle()
                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                assertRestored(context: tag)
                self.assertEveryTitleWriteNonEmpty(tiles.writes, context: tag)
                assertNoConsecutiveDuplicateWrites(tiles.writes, context: tag)
                #expect(tiles.imageWrites(for: mainNum).count == 2)
                #expect(tiles.imageWrites(for: semisNum).count == 2)
                #expect(tiles.imageWrites(for: settingsNum).count == 2)

                tiles.clear()
                server.clearCalls()
                await self.miniaturizeMain(user, server: server)
                await self.deminiaturizeMain(user, server: server)
                await self.miniaturizeChart(semisCtrl, server: server, user: user)
                await self.deminiaturizeChart(semisCtrl, server: server, user: user)
                await self.miniaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                await self.deminiaturizeAuxiliary(settings, host: auxHost, server: server, user: user)
                #expect(tiles.writes.isEmpty, "\(tag): minimize/open after unlock must write nothing: \(tiles.writes)")
                #expect(!server.calls.contains {
                    if case .flushContent = $0 { return true }
                    return false
                }, "\(tag): minimize/open after unlock must not flush: \(server.calls)")
            }

            // Order 6 & 7 (twice): in-flight miniaturize across lock and unlock on main
            for pass in 1...2 {
                let tag = "Order6/7 pass \(pass)"
                tiles.clear()
                NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: main)
                #expect(await user.store.lockWorkspace())
                await user.settle()
                let beforeDidMin = tiles.writes.count
                server.miniaturize(main)
                NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: main)
                await user.settle()
                #expect(Array(tiles.writes.dropFirst(beforeDidMin)).isEmpty, "\(tag): didMiniaturize while locked must not rewrite tile")
                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                await self.deminiaturizeMain(user, server: server)

                // Now lock -> willMiniaturize -> unlock -> didMiniaturize -> open
                #expect(await user.store.lockWorkspace())
                await user.settle()
                NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: main)
                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                tiles.clear()
                server.miniaturize(main)
                NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: main)
                await user.settle()
                await self.deminiaturizeMain(user, server: server)
                #expect(tiles.writes.isEmpty, "\(tag): didMiniaturize/open after unlock must write nothing: \(tiles.writes)")
                assertRestored(context: tag)
            }

            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @MainActor
    private final class DisplayCountingWindow: NSWindow {
        var displayCount = 0

        override func display() {
            displayCount += 1
            super.display()
        }
    }

    @Test("Round 3 (3): tile writes, flushWindowContent, setAccessibilityHidden, and willMiniaturize are safe without title, without contentView, closed, or off-screen")
    func edgeCaseWindowsWithoutTitleContentViewClosedOrOffScreen() async throws {
        let server = LockWindowOrderA167Tests.VirtualWindowServer()
        let system = WindowOrderSystem.live()
        let liveFlush = system.flushWindowContent
        server.install(into: system)
        let tiles = TileWriteRecorder(source: #function)
        tiles.install(into: system, server: server)

        // Direct guard check on writeDockTile: empty and whitespace-only titles resolve to "Keel",
        // and writing a value that is already right produces zero writes.
        let untitled = DisplayCountingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        untitled.isReleasedWhenClosed = false
        untitled.title = ""
        server.miniaturize(untitled)
        LockWindowCoordinator.applyLockedPrivacy(to: untitled, isLocked: true, windowOrder: system)
        let writesAfterLock = tiles.writes.count
        LockWindowCoordinator.writeDockTile(of: untitled, title: "   ", image: NSApplication.shared.applicationIconImage, windowOrder: system)
        #expect(tiles.writes.count == writesAfterLock, "writing an already-matching title and image must skip redundant writes")
        LockWindowCoordinator.applyLockedPrivacy(to: untitled, isLocked: false, windowOrder: system)
        #expect(untitled.miniwindowTitle == "Keel")
        #expect(untitled.miniwindowImage == nil)
        // Second unlock after already un-redacted writes nothing.
        let writesAfterUnlock = tiles.writes.count
        LockWindowCoordinator.applyLockedPrivacy(to: untitled, isLocked: false, windowOrder: system)
        #expect(tiles.writes.count == writesAfterUnlock, "second unlock on un-redacted window must write nothing")

        // 2. Window without contentView (`contentView == nil`): no crash, liveFlush skips display().
        let contentless = DisplayCountingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        contentless.isReleasedWhenClosed = false
        contentless.title = ""
        contentless.contentView = nil
        server.miniaturize(contentless)
        LockWindowCoordinator.applyLockedPrivacy(to: contentless, isLocked: true, windowOrder: system, forceFlush: true)
        liveFlush(contentless)
        #expect(contentless.displayCount == 0, "liveFlush must skip display() when contentView is nil")
        LockWindowCoordinator.applyLockedPrivacy(to: contentless, isLocked: false, windowOrder: system, forceFlush: true)
        #expect(contentless.miniwindowTitle == "Keel")
        #expect(contentless.miniwindowImage == nil)

        // 3. Window closed meanwhile: no crash, liveFlush skips display() because !isVisible && !isMiniaturized.
        let closedWin = DisplayCountingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        closedWin.isReleasedWhenClosed = false
        closedWin.title = "Closed Chart"
        closedWin.close()
        LockWindowCoordinator.applyLockedPrivacy(to: closedWin, isLocked: true, windowOrder: system, forceFlush: true)
        liveFlush(closedWin)
        #expect(closedWin.displayCount == 0, "liveFlush must skip display() on a closed window")
        LockWindowCoordinator.applyLockedPrivacy(to: closedWin, isLocked: false, windowOrder: system, forceFlush: true)
        #expect(closedWin.miniwindowTitle == "Closed Chart")
        #expect(closedWin.miniwindowImage == nil)

        // 4. Window not on any screen (`window.screen == nil`): move off-screen after init and verify safety,
        // including direct layoutSubtreeIfNeeded + display() on untitled and off-screen windows.
        untitled.contentView?.layoutSubtreeIfNeeded()
        untitled.display()
        #expect(untitled.displayCount == 1)

        let offScreen = DisplayCountingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        offScreen.isReleasedWhenClosed = false
        offScreen.setFrameOrigin(NSPoint(x: -50_000, y: -50_000))
        offScreen.title = ""
        #expect(offScreen.screen == nil, "window moved off all displays should have screen == nil")
        server.miniaturize(offScreen)
        LockWindowCoordinator.applyLockedPrivacy(to: offScreen, isLocked: true, windowOrder: system, forceFlush: true)
        liveFlush(offScreen)
        offScreen.contentView?.layoutSubtreeIfNeeded()
        offScreen.display()
        #expect(offScreen.displayCount == 1)
        LockWindowCoordinator.applyLockedPrivacy(to: offScreen, isLocked: false, windowOrder: system, forceFlush: true)
        #expect(offScreen.miniwindowTitle == "Keel")
        #expect(offScreen.miniwindowImage == nil)

        // 4b. Zero-bounds contentView: liveFlush skips display().
        let zeroBounds = DisplayCountingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        zeroBounds.isReleasedWhenClosed = false
        zeroBounds.contentView?.frame = .zero
        liveFlush(zeroBounds)
        #expect(zeroBounds.displayCount == 0, "liveFlush must skip display() when contentView bounds are empty")

        // 5. Main window willMiniaturize while locked with contentView detached or window closed: no crash.
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user)
            let main = user.window
            let originalContent = main.contentView
            #expect(await user.store.lockWorkspace())
            await user.settle()
            main.contentView = nil
            NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: main)
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: main)
            await user.settle()
            main.contentView = originalContent
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(main.miniwindowTitle == "Keel")
            #expect(main.miniwindowImage == nil)
            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "willMiniaturizeContentless")
        }

        self.assertEveryTitleWriteNonEmpty(tiles.writes, context: "edgeCaseWindows")
        #expect(AppUserStage.screenIsEmpty)
    }

    // MARK: - Round 4: Content Visibility Follows `isLocked` Alone (Never a Record)

    @Test("Round 4 (1): start locked with PIN, unlock, open Settings, Shortcuts, About, and popped-out chart one by one (drawn + VoiceOver), close and open each again")
    func round4_startedLockedUnlockThenOpenAllWindowsShownReachableDrawnAndReopened() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a173-r4-start-locked")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secrets = InMemorySecretStore()
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: folder),
            secretStore: secrets,
            biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")

        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true
            #expect(user.store.isLocked, "app must start locked when PIN is configured")

            // Unlock through the real lock screen typing path.
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 after unlock")

            // 1. Settings (Command-,): shown, VoiceOver reachable, drawn; close and open again.
            try await Task.sleep(for: .milliseconds(350))
            await user.press(",", .command)
            let settings1 = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.settle()
            try self.assertWindowShownReachableAndDrawn(settings1, expectedVoiceOverSubstring: "General", context: "R4-1 Settings open #1")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Settings #1")
            settings1.close()
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Settings closed")
            await user.press(",", .command)
            let settings2 = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.settle()
            try self.assertWindowShownReachableAndDrawn(settings2, expectedVoiceOverSubstring: "General", context: "R4-1 Settings open #2")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Settings #2")
            settings2.close()
            await user.settle()

            // 2. Keyboard Shortcuts: shown, VoiceOver reachable, drawn; close and open again.
            try await user.chooses("Help", "Keyboard Shortcuts")
            let shortcuts1 = try #require(await user.opensWindow("settings.shortcuts") as? AuxiliaryWindow)
            await user.settle()
            try self.assertWindowShownReachableAndDrawn(shortcuts1, expectedVoiceOverSubstring: "Keyboard Shortcuts", context: "R4-1 Shortcuts open #1")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Shortcuts #1")
            shortcuts1.close()
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Shortcuts closed")
            try await user.chooses("Help", "Keyboard Shortcuts")
            let shortcuts2 = try #require(await user.opensWindow("settings.shortcuts") as? AuxiliaryWindow)
            await user.settle()
            try self.assertWindowShownReachableAndDrawn(shortcuts2, expectedVoiceOverSubstring: "Keyboard Shortcuts", context: "R4-1 Shortcuts open #2")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Shortcuts #2")
            shortcuts2.close()
            await user.settle()

            // 3. About Keel opens Settings › About: shown, VoiceOver reachable, drawn; close and open again.
            try await user.chooses("Keel", "About Keel")
            let about1 = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.settle()
            #expect(user.controller.settingsWindowController.viewModel.pane == .about)
            try self.assertWindowShownReachableAndDrawn(about1, expectedVoiceOverSubstring: "Keel", context: "R4-1 About open #1")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 About #1")
            about1.close()
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 About closed")
            try await user.chooses("Keel", "About Keel")
            let about2 = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.settle()
            #expect(user.controller.settingsWindowController.viewModel.pane == .about)
            try self.assertWindowShownReachableAndDrawn(about2, expectedVoiceOverSubstring: "Keel", context: "R4-1 About open #2")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 About #2")
            about2.close()
            await user.settle()

            // 4. Popped-out chart: shown, VoiceOver reachable, drawn; close and open again.
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.store.market.settled()
            await user.settle()
            let chart1 = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            try self.assertWindowShownReachableAndDrawn(chart1, expectedVoiceOverSubstring: "Back to Main Window", context: "R4-1 Chart open #1")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Chart #1")
            user.store.closeChartsPopOutWindow(setId: "semis")
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Chart closed")
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.store.market.settled()
            await user.settle()
            let chart2 = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            try self.assertWindowShownReachableAndDrawn(chart2, expectedVoiceOverSubstring: "Back to Main Window", context: "R4-1 Chart open #2")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-1 Chart #2")

            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "R4-1")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 4 (2): start locked with PIN, unlock while main window is minimized, then open Settings, Shortcuts, About, and popped-out chart (drawn + VoiceOver), close and reopen each")
    func round4_startedLockedUnlockWhileMainMinimizedThenOpenAllWindows() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a173-r4-minimized-unlock")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secrets = InMemorySecretStore()
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: folder),
            secretStore: secrets,
            biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")

        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            let main = user.window
            server.showAtFront(main, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true
            #expect(user.store.isLocked)

            // Minimize main window while locked, then unlock while still minimized.
            await self.miniaturizeMain(user, server: server)
            #expect(server.isMiniaturized(main) && !user.store.isMainWindowSeen)

            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(!user.store.isLocked)
            #expect(server.isMiniaturized(main), "main window stays minimized after unlock")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-2 after unlock while minimized")

            // Open Settings, Shortcuts, and Chart one after the other while main is minimized; close & reopen each.
            let auxSpecs: [(id: String, expectedVO: String)] = [
                ("settings", "General"),
                ("settings.shortcuts", "Keyboard Shortcuts")
            ]
            for spec in auxSpecs {
                user.store.openAuxiliaryWindow(spec.id)
                let win1 = try #require(await user.opensWindow(spec.id) as? AuxiliaryWindow)
                await user.settle()
                try self.assertWindowShownReachableAndDrawn(win1, expectedVoiceOverSubstring: spec.expectedVO, context: "R4-2 \(spec.id) #1")
                Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-2 \(spec.id) #1")
                win1.close()
                await user.settle()
                Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-2 \(spec.id) closed")

                user.store.openAuxiliaryWindow(spec.id)
                let win2 = try #require(await user.opensWindow(spec.id) as? AuxiliaryWindow)
                await user.settle()
                try self.assertWindowShownReachableAndDrawn(win2, expectedVoiceOverSubstring: spec.expectedVO, context: "R4-2 \(spec.id) #2")
                Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-2 \(spec.id) #2")
                win2.close()
                await user.settle()
            }

            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.store.market.settled()
            await user.settle()
            let chart1 = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            try self.assertWindowShownReachableAndDrawn(chart1, expectedVoiceOverSubstring: "Back to Main Window", context: "R4-2 chart #1")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-2 chart #1")
            user.store.closeChartsPopOutWindow(setId: "semis")
            await user.settle()
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.store.market.settled()
            await user.settle()
            let chart2 = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            try self.assertWindowShownReachableAndDrawn(chart2, expectedVoiceOverSubstring: "Back to Main Window", context: "R4-2 chart #2")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-2 chart #2")

            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "R4-2")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 4 (3): open Settings, lock, close it while locked, wait past 1s window release, unlock, open again: shown, reachable, drawn, zero tile writes on new window")
    func round4_openSettingsLockCloseWaitPastReleaseUnlockReopenShown() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            let tiles = harness.tiles
            server.showAtFront(user.window, makeKey: true)

            // Open Settings while unlocked.
            await user.press(",", .command)
            let settings1 = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.settle()
            try self.assertWindowShownReachableAndDrawn(settings1, expectedVoiceOverSubstring: "General", context: "R4-3 before lock")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-3 before lock")

            // Lock Keel: Settings card is hidden and accessibility-hidden.
            #expect(await user.store.lockWorkspace())
            await user.settle()
            #expect(settings1.contentView?.isHidden == true)
            #expect(settings1.contentView?.isAccessibilityHidden() == true)

            // Close Settings while locked, and wait past the 1-second deferred release (`AuxiliaryWindowHost.scheduleRelease`).
            settings1.close()
            await user.settle()
            user.clock.advance(by: .seconds(2))
            await user.settle()
            #expect(user.controller.auxiliaryWindows?.windows["settings"] == nil,
                    "Settings NSWindow must have been released while the card outlived it")

            // Unlock Keel, then open Settings again: a brand-new window wraps the reused card and shows it cleanly with zero tile writes.
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-3 after unlock")

            try await Task.sleep(for: .milliseconds(350))
            tiles.clear()
            server.clearCalls()
            await user.press(",", .command)
            let settings2 = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            await user.settle()
            #expect(settings2 !== settings1, "must be a newly allocated AuxiliaryWindow around the reused Settings card")
            try self.assertWindowShownReachableAndDrawn(settings2, expectedVoiceOverSubstring: "General", context: "R4-3 reopened after release")
            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-3 reopened")
            #expect(tiles.writes.isEmpty, "reopening Settings while unlocked must not write to any Dock tile: \(tiles.writes)")
            #expect(!server.calls.contains {
                if case .flushContent = $0 { return true }
                return false
            }, "reopening Settings while unlocked must not flush backing: \(server.calls)")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 4 (4): lock and unlock three times with Settings, Shortcuts, About, and popped-out chart all open: shown and drawn each time")
    func round4_lockAndUnlockThreeTimesWithAllWindowsOpen() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            server.showAtFront(user.window, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true

            user.store.openAuxiliaryWindow("settings")
            user.store.openAuxiliaryWindow("settings.shortcuts")
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            let settings = try #require(await user.opensWindow("settings") as? AuxiliaryWindow)
            let shortcuts = try #require(await user.opensWindow("settings.shortcuts") as? AuxiliaryWindow)
            let chart = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)

            let targets: [(window: NSWindow, vo: String, name: String)] = [
                (settings, "General", "Settings"),
                (shortcuts, "Keyboard Shortcuts", "Shortcuts"),
                (chart, "Back to Main Window", "Chart")
            ]

            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-4 initial")
            for target in targets {
                try self.assertWindowShownReachableAndDrawn(target.window, expectedVoiceOverSubstring: target.vo, context: "R4-4 initial \(target.name)")
            }

            for cycle in 1...3 {
                #expect(await user.store.lockWorkspace())
                await user.settle()
                for target in targets {
                    #expect(target.window.contentView?.isHidden == true, "cycle \(cycle) locked: \(target.name) must be hidden")
                    #expect(target.window.contentView?.isAccessibilityHidden() == true, "cycle \(cycle) locked: \(target.name) must be accessibility-hidden")
                }

                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-4 cycle \(cycle) unlock")
                for target in targets {
                    #expect(server.isVisible(target.window), "cycle \(cycle) unlock: \(target.name) must be visible")
                    try self.assertWindowShownReachableAndDrawn(target.window, expectedVoiceOverSubstring: target.vo, context: "R4-4 cycle \(cycle) \(target.name)")
                }
            }

            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "R4-4")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 4 (5): chart windows restored at a locked start are hidden while locked and shown, reachable, and drawn after unlocking (open and minimized main)")
    func round4_chartWindowsRestoredAtLockedStartShownAfterUnlocking() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a173-r4-restored-charts")
        defer { try? FileManager.default.removeItem(at: folder) }
        let secrets = InMemorySecretStore()
        _ = try await LockManager(
            diskStore: try DiskStore(rootDirectory: folder),
            secretStore: secrets,
            biometricAuth: MockBiometricAuth()
        ).setInitialPIN("123456")

        // Session 1: unlock, pop out two chart windows, quit so layout.json saves them.
        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(!user.store.isLocked)
            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.store.popOutChartsSet(id: "mine"))
            await user.settle()
        }

        // Session 2: starts locked with restored chart windows, unlock with open main window.
        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            server.showAtFront(user.window, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true
            await user.settle()

            #expect(user.store.isLocked)
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            for win in [semis, mine] {
                #expect(!server.isVisible(win))
                #expect(win.contentView?.isHidden == true)
                #expect(win.contentView?.isAccessibilityHidden() == true)
            }

            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-5 open unlock")
            for (name, win) in [("semis", semis), ("mine", mine)] {
                #expect(server.isVisible(win), "restored chart \(name) must be visible after unlock")
                try self.assertWindowShownReachableAndDrawn(win, expectedVoiceOverSubstring: "Back to Main Window", context: "R4-5 open unlock \(name)")
            }
            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "R4-5 open")
            #expect(AppUserStage.screenIsEmpty)
        }

        // Session 3: starts locked with restored chart windows, main minimized before unlock, unlock while main stays minimized.
        try await AppUser.opensKeel(folder: folder, secrets: secrets) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let harness = self.installServerCapturingMainFlush(for: user, appearance: .darkAqua)
            let server = harness.server
            server.showAtFront(user.window, makeKey: true)
            user.controller.chartsPageViewController.isMainWindowShown = true
            await user.settle()

            await self.miniaturizeMain(user, server: server)
            let semis = try #require(user.controller.chartsPageViewController.popOutWindows["semis"]?.window)
            let mine = try #require(user.controller.chartsPageViewController.popOutWindows["mine"]?.window)
            #expect(semis.contentView?.isHidden == true && mine.contentView?.isHidden == true)

            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            Self.assertNoWindowContentHiddenWhenUnlocked(user.controller, context: "R4-5 minimized unlock")
            for (name, win) in [("semis", semis), ("mine", mine)] {
                #expect(server.isVisible(win), "restored chart \(name) must be visible after unlock while main minimized")
                try self.assertWindowShownReachableAndDrawn(win, expectedVoiceOverSubstring: "Back to Main Window", context: "R4-5 minimized unlock \(name)")
            }
            self.assertEveryTitleWriteNonEmpty(harness.tiles.writes, context: "R4-5 minimized")
            #expect(AppUserStage.screenIsEmpty)
        }
    }

    @Test("Round 3 (4): recorded Dock tile writes across the entire A173 suite contain zero empty or missing titles")
    func zzz_recordedTileWritesAcrossSuiteNeverHaveEmptyOrMissingTitle() async throws {
        // Ensure real writes exist even if this test is executed alone or before other tests in the suite.
        let existingTitleCount = TileWriteRecorder.suiteWrites.filter {
            if case .title = $0.kind { return true }
            return false
        }.count
        if existingTitleCount == 0 {
            try await AppUser.opensKeel { user in
                user.marketMoves = false
                await user.store.setHoldPrices(true)
                let harness = self.installServerCapturingMainFlush(for: user)
                harness.server.showAtFront(user.window, makeKey: true)
                user.controller.chartsPageViewController.isMainWindowShown = true
                #expect(await user.store.popOutChartsSet(id: "semis"))
                user.store.openAuxiliaryWindow("settings")
                await user.settle()
                #expect(await user.store.lockWorkspace())
                await user.settle()
                _ = await user.store.enterLockPINText("123456")
                await user.settle()
                #expect(AppUserStage.screenIsEmpty)
            }
        }

        let allWrites = TileWriteRecorder.suiteWrites
        let titleWrites = allWrites.compactMap { write -> (Int, String, String?, String)? in
            if case .title(let title) = write.kind {
                return (write.windowNumber, write.windowTitle, title, write.source)
            }
            return nil
        }
        #expect(!titleWrites.isEmpty, "suite must have recorded real miniwindowTitle writes through WindowOrderSystem")
        for (num, winTitle, written, source) in titleWrites {
            #expect(written != nil, "nil miniwindowTitle written for window #\(num) ('\(winTitle)') in \(source)")
            if let written {
                #expect(!written.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        "empty miniwindowTitle written for window #\(num) ('\(winTitle)') in \(source)")
            }
        }
        #expect(AppUserStage.screenIsEmpty)
    }
}
