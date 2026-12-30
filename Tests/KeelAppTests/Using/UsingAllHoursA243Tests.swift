import AppKit
import Foundation
import KeelStorage
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A243: real window checks — no Extended Hours button at three widths, no right-click menu item on Trade or Charts,
/// no key or search result for it, faint `qp-band` ground in Peek, and 0.0.4 layout file with switch off opens with all hours.
@Suite("Using the app A243: faint session bands and no Extended Hours switch", .serialized)
@MainActor
struct UsingAllHoursA243Tests {
    private struct RGB: Equatable, CustomStringConvertible {
        let r: Int
        let g: Int
        let b: Int

        var description: String { String(format: "#%02X%02X%02X", r, g, b) }

        func blended(veil: Double, alpha: Double) -> RGB {
            RGB(
                r: Int((Double(r) * (1 - alpha) + veil * alpha).rounded()),
                g: Int((Double(g) * (1 - alpha) + veil * alpha).rounded()),
                b: Int((Double(b) * (1 - alpha) + veil * alpha).rounded())
            )
        }

        func isClose(to other: RGB, tolerance: Int = 2) -> Bool {
            abs(r - other.r) <= tolerance && abs(g - other.g) <= tolerance && abs(b - other.b) <= tolerance
        }
    }

    private static func srgbPixel(in rep: NSBitmapImageRep, point: CGPoint, viewSize: CGSize) -> RGB {
        let scaleX = CGFloat(rep.pixelsWide) / max(1, viewSize.width)
        let scaleY = CGFloat(rep.pixelsHigh) / max(1, viewSize.height)
        let px = min(max(0, Int((point.x * scaleX).rounded())), rep.pixelsWide - 1)
        let py = min(max(0, Int((point.y * scaleY).rounded())), rep.pixelsHigh - 1)
        var rgba = [Int](repeating: 0, count: 4)
        rep.getPixel(&rgba, atX: px, y: py)
        return RGB(r: rgba[0], g: rgba[1], b: rgba[2])
    }

    @Test("Trade chart bar has no Extended Hours button at three window widths; Trade & Charts right-click menus have no such item; no key or search result leads to it",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func noSwitchInBarMenusKeysOrSearch(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.store.market.settled()
            await user.settle()

            let page = user.controller.tradePageViewController
            let bar = page.chartToolbarView

            // 1. No Extended Hours button at three window widths (wide, medium, narrow).
            let forbiddenBarTitles = [
                "Extended Hours",
                "\u{76D8}\u{524D}\u{76D8}\u{540E}", // Pre-market/After-hours (old zh-Hans Trade bar label)
                "\u{5EF6}\u{957F}\u{65F6}\u{6BB5}", // Extended Hours (old zh-Hans menu label)
            ]
            let widths: [CGFloat] = [1_440, 1_120, 960]
            for width in widths {
                user.window.setContentSize(NSSize(width: width, height: 900))
                await user.settle()
                bar.layoutSubtreeIfNeeded()
                #expect(bar.visibleGroupFrames.count == 3, "width=\(Int(width)): bar has 3 groups (Range, Interval+More, Tools)")
                for title in forbiddenBarTitles {
                    #expect(!user.sees(.named(title, in: ChartToolbarView.self)), "width=\(Int(width)): must not show \(title)")
                }
            }

            user.window.setContentSize(NSSize(width: 1_440, height: 900))
            await user.settle()

            // 2. Right-click menu on Trade chart has no Extended Hours item.
            let chart = page.chartCanvasView
            try await user.rightClick(.view(chart).part(0.5, 0.5))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            for title in forbiddenBarTitles {
                #expect(!user.sees(.row(title)), "Trade chart menu must not contain \(title)")
            }
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))

            // 3. Right-click menu on Charts tile candles has no Extended Hours item.
            await user.press("3", .command)
            let semisName = user.store.watchlists.first { $0.id == "semis" }?.localizedDisplayName(using: user.store.localizer) ?? "Semis"
            try await user.click(.named(semisName, in: ChartsSetTabsView.self))
            #expect(await user.waits {
                let first = user.controller.chartsPageViewController.gridView.tileViews.first
                return first?.canvas != nil && first?.content.tile.bars.isEmpty == false
            })
            let tile = try #require(user.controller.chartsPageViewController.gridView.tileViews.first)
            try await user.rightClick(.view(tile).part(0.4, 0.5))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            for title in forbiddenBarTitles {
                #expect(!user.sees(.row(title)), "Charts tile menu must not contain \(title)")
            }
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))

            // 4. Toolbar search (via Command-K in the real window) has no result leading to a chart Extended Hours switch
            // (only orders' Default trading hours in Settings > Trading may appear).
            for query in ["Extended Hours", "\u{76D8}\u{524D}\u{76D8}\u{540E}", "\u{5EF6}\u{957F}\u{65F6}\u{6BB5}"] {
                await user.press("k", .command)
                #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
                let palette = user.controller.commandPalettePopover
                if query.allSatisfy(\.isASCII) {
                    await user.type(query)
                } else {
                    palette.setQuery(query)
                }
                await user.settle()
                let vm = try #require(palette.viewModel)
                let nonTradingSettingHits = vm.sections.flatMap(\.rows).compactMap { row -> String? in
                    switch row.kind {
                    case .place(let placeRow):
                        if case .setting(pane: .trading, targetId: "hours") = placeRow.place { return nil }
                        let title = placeRow.title
                        if title.localizedCaseInsensitiveContains("extended")
                            || title.contains("\u{76D8}\u{524D}")
                            || title.contains("\u{5EF6}\u{957F}") {
                            return title
                        }
                        return nil
                    case .symbol:
                        return nil
                    }
                }
                #expect(nonTradingSettingHits.isEmpty, "Search for '\(query)' must not return a chart Extended Hours switch: \(nonTradingSettingHits)")
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))
            }

            // 5. No menu bar item or keyboard shortcut toggles chart extended hours.
            func collectTitles(_ entries: [MenuEntry]) -> [String] {
                entries.flatMap { entry -> [String] in
                    switch entry {
                    case .item(let item):
                        return [item.title] + (item.submenu.map(collectTitles) ?? [])
                    case .header(let title):
                        return [title]
                    case .separator:
                        return []
                    }
                }
            }
            let menuTitles = user.store.menus().flatMap { collectTitles($0.entries) }
            #expect(!menuTitles.contains { title in
                forbiddenBarTitles.contains { title.localizedCaseInsensitiveContains($0) }
            })
            let shortcutRows = CommandRouter.shortcutCheatSheet(from: user.store.menus(), localizer: user.store.localizer).flatMap(\.rows)
            #expect(!shortcutRows.contains { row in
                forbiddenBarTitles.contains { row.actionDescription.localizedCaseInsensitiveContains($0) }
            })
        }
    }

    @Test("PeekStageCanvasView qp-band paints the faint veil in dark and light, normal and Increase Contrast")
    func peekStageBandColor() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("1", .command)
            await user.store.market.settled()
            await user.settle()

            // Open docked preview on NVDA (has Overnight, Pre-market, Regular, After-hours bands on today's stage).
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            let peek = user.controller.peekContainerController
            #expect(await user.waits { peek.stageCanvasView.stage.bands.contains { $0.width >= 20 } })
            let stage = peek.stageCanvasView.stage
            let band = try #require(stage.bands.first { $0.width >= 20 && $0.height >= 40 })

            // Find an X inside the non-regular band and an X in the plain regular session beside it.
            let ox = CGFloat(PeekPanelMetrics.contentInsetX)
            let bandX = ox + CGFloat(band.x + band.width * 0.5)
            // Find plain X outside all bands within the plot box.
            let plotMinX = stage.plotBox.minX
            let plotMaxX = stage.plotBox.maxX
            var plainStageX: Double?
            for candidate in stride(from: plotMinX + 8, to: plotMaxX - 8, by: 4) {
                let insideAnyBand = stage.bands.contains { candidate >= $0.x - 2 && candidate <= $0.x + $0.width + 2 }
                if !insideAnyBand {
                    plainStageX = candidate
                    break
                }
            }
            let plainX = ox + CGFloat(try #require(plainStageX, "Expected regular-session area outside qp-band"))
            // Sample near the top of the well (y = 2..4, inside qp-band y=0..height, above session header text at y=7 and plot at y=26).
            let sampleY: CGFloat = 3.0
            let size = CGSize(width: CGFloat(PeekPanelMetrics.panelWidth), height: PeekStageCanvasView.stageHeight)

            for increaseContrast in [false, true] {
                let theme = KeelTheme(increaseContrast: increaseContrast)
                let canvas = PeekStageCanvasView(stage: stage, theme: theme)
                canvas.frame = CGRect(origin: .zero, size: size)
                canvas.layoutSubtreeIfNeeded()

                for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                    let isDark = appearance == .darkAqua
                    let pngData = try OffscreenRenderer.renderPNGData(view: canvas, size: size, appearance: appearance, scale: 2)
                    let rep = try #require(NSBitmapImageRep(data: pngData))
                    let plainPx = Self.srgbPixel(in: rep, point: CGPoint(x: plainX, y: sampleY), viewSize: size)
                    let bandPx = Self.srgbPixel(in: rep, point: CGPoint(x: bandX, y: sampleY), viewSize: size)

                    let expectedPlain = isDark ? RGB(r: 0x16, g: 0x16, b: 0x1C) : RGB(r: 0xF4, g: 0xF6, b: 0xF4)
                    let veil = isDark ? 255.0 : 0.0
                    let alpha = increaseContrast ? (isDark ? 0.06 : 0.05) : (isDark ? 0.018 : 0.011)
                    let expectedBand = expectedPlain.blended(veil: veil, alpha: alpha)
                    #expect(plainPx.isClose(to: expectedPlain), "Peek dark=\(isDark) hc=\(increaseContrast) plain \(plainPx) != \(expectedPlain)")
                    #expect(bandPx.isClose(to: expectedBand), "Peek dark=\(isDark) hc=\(increaseContrast) band \(bandPx) != \(expectedBand)")
                    #expect(bandPx != plainPx)
                }
            }
        }
    }

    @Test("Opening Keel with a 0.0.4 layout file where showExtendedHours was false renders all hours on Trade and Charts")
    func opensWith004SwitchOffShowsAllHours() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a243-app-004")
        defer { try? FileManager.default.removeItem(at: root) }
        let layoutURL = root.appendingPathComponent("config/layout.json")
        try FileManager.default.createDirectory(at: layoutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let layoutJSON = #"{"chartMode":"candles","chartsArrangeMode":"list","chartsIsCrosshairSynced":true,"chartsIsIntervalSynced":true,"chartsToolbarInterval":"5m","enabledMovingAverages":[20,50],"pinnedIntervals":["1m","5m","15m","1h","D"],"portfolioDisplayMode":"list","schemaVersion":1,"showExtendedHours":false,"showVolume":true,"sidebarWidth":296,"tradeDisplayMode":"list"}"#
        try Data(layoutJSON.utf8).write(to: layoutURL)

        try await AppUser.opensKeel(folder: root) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.store.market.settled()
            await user.settle()

            let canvas = user.controller.tradePageViewController.chartCanvasView
            #expect(canvas.model.showsSessionBands)
            #expect(canvas.model.bars.contains { $0.session != SessionKind.regular.rawValue }, "Trade 5m must include non-regular bars despite 0.0.4 showExtendedHours=false")

            await user.press("3", .command)
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { user.controller.chartsPageViewController.gridView.tileViews.first?.canvas?.model.bars.isEmpty == false })
            let tileCanvas = try #require(user.controller.chartsPageViewController.gridView.tileViews.first?.canvas)
            #expect(tileCanvas.model.showsSessionBands)
            #expect(tileCanvas.model.bars.contains { $0.session != SessionKind.regular.rawValue }, "Charts tile must include non-regular bars despite 0.0.4 showExtendedHours=false")
        }
    }

    @Test("Trade 5m, 1h, and 4h over several days show faint bands and all hours in dark & light, English & Chinese")
    func multiDayTradePicturesAndAllHours() async throws {
        let outDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let langTag = language == .english ? "en" : "zh"
            var settings = KeelSettings()
            settings.language = language
            try await AppUser.opensKeel(width: 1_440, height: 900, settings: settings) { user in
                user.marketMoves = false
                await user.press("2", .command)
                await user.store.market.settled()
                await user.settle()

                let page = user.controller.tradePageViewController
                let rootView = user.controller.workspaceRootView
                let size = CGSize(width: 1_440, height: 900)

                for (intervalId, expectedInterval) in [("5m", BarInterval.minute5), ("1h", .hour1), ("4h", .hour4)] {
                    user.store.selectTradeChartInterval(intervalId)
                    if intervalId == "5m" {
                        // Zoom out once so several trading days with session bands appear on 5m too.
                        user.store.zoomTradeChart(by: -2)
                    }
                    #expect(await user.waits { page.chartCanvasView.model.interval == expectedInterval && !page.chartCanvasView.model.bars.isEmpty })
                    await user.store.market.settled()
                    await user.settle()
                    rootView.layoutSubtreeIfNeeded()

                    let canvas = page.chartCanvasView
                    #expect(canvas.model.showsSessionBands, "[\(langTag) \(intervalId)] must show session bands")
                    #expect(canvas.model.bars.contains { $0.session != SessionKind.regular.rawValue }, "[\(langTag) \(intervalId)] must contain non-regular bars")
                    #expect(!canvas.currentLayout.frame.bands.isEmpty, "[\(langTag) \(intervalId)] must draw non-regular session bands")

                    for themeChoice in [AppearanceThemeChoice.dark, .light] {
                        try await user.store.setTheme(themeChoice)
                        user.controller.syncFromStore()
                        rootView.layoutSubtreeIfNeeded()
                        let appearance: NSAppearance.Name = themeChoice == .dark ? .darkAqua : .aqua
                        let data = try OffscreenRenderer.renderPNGData(view: rootView, size: size, appearance: appearance, scale: 2)
                        let suffix = themeChoice == .dark ? "dark" : "light"
                        try data.write(to: outDir.appendingPathComponent("a243-trade-\(intervalId)-\(langTag)-\(suffix).png"))
                    }
                    if intervalId == "5m" {
                        user.store.zoomTradeChart(by: 2)
                    }
                }
            }
        }
    }
}
