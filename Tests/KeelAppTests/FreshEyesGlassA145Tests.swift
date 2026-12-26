import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A145 diagnostic & verification suite:
/// - Point 6: Narrowest window (`960×600` and `1000×700` with docked preview) in English and Simplified Chinese, every page (Portfolio first).
/// - Point 7: Light-mode chosen lens ground vs row ground contrast measurement in active front and inactive behind windows.
@Suite("Step A145: Fresh eyes on glass — narrow windows and light lens measurements", .serialized)
@MainActor
struct FreshEyesGlassA145Tests {

    private static let narrowDir = ".build/pictures-of-mine/a145-narrow"

    // MARK: - Luminance & Contrast Helpers

    private static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = min(max(c / 255.0, 0), 1)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private static func contrastRatio(_ c1: (r: Double, g: Double, b: Double), _ c2: (r: Double, g: Double, b: Double)) -> Double {
        let l1 = relativeLuminance(r: c1.r, g: c1.g, b: c1.b)
        let l2 = relativeLuminance(r: c2.r, g: c2.g, b: c2.b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Samples background pixels along a clean horizontal strip near the top interior of `rect` (above text glyphs),
    /// using the brightest 50% median so stray glyph antialiasing is excluded.
    private static func sampleGroundRGB(in pixels: GlassPixels, rect: CGRect) -> (r: Double, g: Double, b: Double) {
        let yPt = rect.minY + min(3.0, max(1.5, rect.height * 0.16))
        let xStart = rect.minX + min(6.0, rect.width * 0.2)
        let xEnd = rect.maxX - min(6.0, rect.width * 0.2)
        guard xEnd > xStart else { return pixels.color(atPointX: rect.midX, y: yPt) }
        var samples: [(r: Double, g: Double, b: Double, lum: Double)] = []
        let steps = 12
        for i in 0...steps {
            let x = xStart + (xEnd - xStart) * CGFloat(i) / CGFloat(steps)
            let c = pixels.color(atPointX: x, y: yPt)
            samples.append((c.r, c.g, c.b, relativeLuminance(r: c.r, g: c.g, b: c.b)))
        }
        samples.sort { $0.lum < $1.lum }
        // In light mode, background pixels are the brightest pixels (text ink is dark).
        let topHalf = samples.suffix(max(1, samples.count / 2))
        let count = Double(topHalf.count)
        let r = topHalf.map(\.r).reduce(0, +) / count
        let g = topHalf.map(\.g).reduce(0, +) / count
        let b = topHalf.map(\.b).reduce(0, +) / count
        return (r, g, b)
    }

    // MARK: - Point 7: Measure Light-Mode Lens Contrast (Front & Behind)

    @Test("Point 7: Measure light-mode lens ground vs row ground contrast in front and behind windows")
    func measureLightLensContrastFrontAndBehind() throws {
        try GlassStage.withActiveStage {
        let size = CGSize(width: 900, height: 640)
        var lines: [String] = []
        lines.append("Control | Surface | Active Lens RGB | Active Row RGB | Active Ratio | Active dRGB | Inactive Lens RGB | Inactive Row RGB | Inactive Ratio | Inactive dRGB")
        lines.append("---|---|---|---|---|---|---|---|---|---")

        @MainActor func capturePair(
            name: String,
            surfaceName: String,
            surfaceBg: NSColor,
            isChoiceSurface: Bool,
            isOnGlass: Bool,
            makeControl: @MainActor (KeelTheme) -> (view: NSView, lensRect: (NSView) -> CGRect, rowRect: (NSView) -> CGRect)
        ) {
            @MainActor func renderOne(inactive: Bool) -> (lens: (r: Double, g: Double, b: Double), row: (r: Double, g: Double, b: Double)) {
                var theme = KeelTheme(reduceMotion: true, isWindowInactive: inactive)
                if isOnGlass { theme = theme.onGlass }
                if isChoiceSurface { theme = theme.onChoiceSurface }

                let win = GlassHiddenWindow(size: size, dark: false)
                win.pretendsActive = !inactive
                defer { win.finish() }

                let root = KeelFlippedView(frame: CGRect(origin: .zero, size: size))
                root.wantsLayer = true
                win.contentView = root
                NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                    root.layer?.backgroundColor = surfaceBg.cgColor
                }

                let built = makeControl(theme)
                let ctrl = built.view
                let sz = ctrl.intrinsicContentSize
                let w = sz.width > 20 ? sz.width : max(280, ctrl.frame.width)
                let h = sz.height > 10 ? sz.height : max(30, ctrl.frame.height)
                ctrl.frame = CGRect(x: 40, y: 40, width: w, height: h)
                root.addSubview(ctrl)
                ctrl.applyKeelTheme(theme)
                root.layoutSubtreeIfNeeded()
                GlassStage.pass(0.12)

                guard let photo = GlassCamera.photo(root, scale: 2) else {
                    return ((255, 255, 255), (240, 240, 240))
                }
                let lRect = built.lensRect(ctrl).offsetBy(dx: ctrl.frame.minX, dy: ctrl.frame.minY)
                let rRect = built.rowRect(ctrl).offsetBy(dx: ctrl.frame.minX, dy: ctrl.frame.minY)
                return (
                    Self.sampleGroundRGB(in: photo, rect: lRect),
                    Self.sampleGroundRGB(in: photo, rect: rRect)
                )
            }

            let active = renderOne(inactive: false)
            let inactive = renderOne(inactive: true)
            let actRatio = Self.contrastRatio(active.lens, active.row)
            let inactRatio = Self.contrastRatio(inactive.lens, inactive.row)
            let actDelta = (abs(active.lens.r - active.row.r) + abs(active.lens.g - active.row.g) + abs(active.lens.b - active.row.b)) / 3.0
            let inactDelta = (abs(inactive.lens.r - inactive.row.r) + abs(inactive.lens.g - inactive.row.g) + abs(inactive.lens.b - inactive.row.b)) / 3.0

            func fmtRGB(_ c: (r: Double, g: Double, b: Double)) -> String {
                String(format: "(%.0f,%.0f,%.0f)", c.r, c.g, c.b)
            }
            let line = "\(name) | \(surfaceName) | \(fmtRGB(active.lens)) | \(fmtRGB(active.row)) | \(String(format: "%.3f:1", actRatio)) | \(String(format: "%.1f", actDelta)) | \(fmtRGB(inactive.lens)) | \(fmtRGB(inactive.row)) | \(String(format: "%.3f:1", inactRatio)) | \(String(format: "%.1f", inactDelta))"
            lines.append(line)
        }

        let baseTheme = KeelTheme.default

        // 1. Page bar KeelTabBar (Portfolio Positions / Orders / Filled / Cancelled)
        capturePair(name: "Portfolio KeelTabBar (30pt)", surfaceName: "Page (#F4F6F4)", surfaceBg: baseTheme.background, isChoiceSurface: false, isOnGlass: false) { theme in
            let bar = KeelTabBar(
                tabs: [
                    KeelTabItem(id: "pos", title: "Positions", countText: "8"),
                    KeelTabItem(id: "ord", title: "Orders", countText: "4"),
                    KeelTabItem(id: "fil", title: "Filled", countText: "3")
                ],
                selectedTabId: "pos",
                theme: theme
            )
            return (bar, { v in (v as! KeelTabBar).lens.frame }, { v in
                let b = v as! KeelTabBar
                return CGRect(x: b.bounds.width * 0.68, y: 3, width: b.bounds.width * 0.28, height: b.bounds.height - 6)
            })
        }

        // 2. Page bar KeelSegmentedControl (Portfolio All / Stocks / Options)
        capturePair(name: "Portfolio Filter Segment (30pt)", surfaceName: "Page (#F4F6F4)", surfaceBg: baseTheme.background, isChoiceSurface: false, isOnGlass: false) { theme in
            let seg = KeelSegmentedControl(
                segments: [
                    KeelSegmentItem(id: "all", title: "All"),
                    KeelSegmentItem(id: "stk", title: "Stocks"),
                    KeelSegmentItem(id: "opt", title: "Options")
                ],
                selectedId: "all",
                size: .largeCapsule,
                theme: theme
            )
            return (seg, { v in (v as! KeelSegmentedControl).lens.frame }, { v in
                let s = v as! KeelSegmentedControl
                let cells = s.cellRects()
                return cells.count > 1 ? cells[1] : s.bounds
            })
        }

        // 3. Sheet KeelSegmentedControl (Order Window DAY / GTC / IOC / GTD)
        capturePair(name: "Order Window TIF Segment (26pt)", surfaceName: "Sheet (#FFFFFF, choiceGround)", surfaceBg: baseTheme.panel, isChoiceSurface: true, isOnGlass: false) { theme in
            let seg = KeelSegmentedControl(
                segments: [
                    KeelSegmentItem(id: "day", title: "DAY"),
                    KeelSegmentItem(id: "gtc", title: "GTC"),
                    KeelSegmentItem(id: "ioc", title: "IOC"),
                    KeelSegmentItem(id: "gtd", title: "GTD")
                ],
                selectedId: "day",
                size: .medium,
                theme: theme
            )
            return (seg, { v in (v as! KeelSegmentedControl).lens.frame }, { v in
                let s = v as! KeelSegmentedControl
                let cells = s.cellRects()
                return cells.count > 2 ? cells[2] : s.bounds
            })
        }

        // 4. Settings card KeelSegmentedControl (currently WITHOUT choiceGround vs WITH choiceGround)
        capturePair(name: "Settings Segment (26pt, current)", surfaceName: "Settings Card (#FFFFFF)", surfaceBg: baseTheme.panel, isChoiceSurface: false, isOnGlass: false) { theme in
            let seg = KeelSegmentedControl(
                segments: [
                    KeelSegmentItem(id: "g", title: "Green up"),
                    KeelSegmentItem(id: "r", title: "Red up")
                ],
                selectedId: "g",
                size: .medium,
                theme: theme
            )
            return (seg, { v in (v as! KeelSegmentedControl).lens.frame }, { v in
                let s = v as! KeelSegmentedControl
                let cells = s.cellRects()
                return cells.count > 1 ? cells[1] : s.bounds
            })
        }

        // 5. Bell Popover KeelSegmentedControl (onGlass -> choiceGround)
        capturePair(name: "Bell Filter Segment (24pt)", surfaceName: "Popover (#F6F8F6, onGlass)", surfaceBg: baseTheme.glassFill(for: .popover, isOffscreen: true), isChoiceSurface: false, isOnGlass: true) { theme in
            let seg = KeelSegmentedControl(
                segments: [
                    KeelSegmentItem(id: "all", title: "All"),
                    KeelSegmentItem(id: "u", title: "Unread"),
                    KeelSegmentItem(id: "t", title: "Trading")
                ],
                selectedId: "all",
                size: .small,
                theme: theme
            )
            return (seg, { v in (v as! KeelSegmentedControl).lens.frame }, { v in
                let s = v as! KeelSegmentedControl
                let cells = s.cellRects()
                return cells.count > 1 ? cells[1] : s.bounds
            })
        }

        // 6. Trade Pinned Intervals (24pt)
        capturePair(name: "Trade Pinned Intervals (24pt)", surfaceName: "Page (#F4F6F4)", surfaceBg: baseTheme.background, isChoiceSurface: false, isOnGlass: false) { theme in
            let strip = CompactPinnedIntervalsView(theme: theme)
            strip.chips = [
                ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5m", isSelected: true, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "15m", shortLabel: "15m", tooltip: "15m", isSelected: false, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "1h", shortLabel: "1h", tooltip: "1h", isSelected: false, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "1d", shortLabel: "1D", tooltip: "1D", isSelected: false, isAvailable: true)
            ]
            return (strip, { v in (v as! CompactPinnedIntervalsView).lens.frame }, { v in
                let s = v as! CompactPinnedIntervalsView
                return CGRect(x: s.bounds.width * 0.55, y: 3, width: s.bounds.width * 0.22, height: s.bounds.height - 6)
            })
        }

        // 7. Preview Tab & Range bar (30pt, choiceGround)
        capturePair(name: "Preview Tabs & Range (30pt)", surfaceName: "Peek Card (#FFFFFF, choiceGround)", surfaceBg: baseTheme.panel, isChoiceSurface: true, isOnGlass: false) { theme in
            let bar = KeelTabBar(
                tabs: [
                    KeelTabItem(id: "ov", title: "Overview"),
                    KeelTabItem(id: "bk", title: "Book"),
                    KeelTabItem(id: "nw", title: "News"),
                    KeelTabItem(id: "dt", title: "Details")
                ],
                selectedTabId: "ov",
                theme: theme
            )
            return (bar, { v in (v as! KeelTabBar).lens.frame }, { v in
                let b = v as! KeelTabBar
                return CGRect(x: b.bounds.width * 0.52, y: 3, width: b.bounds.width * 0.22, height: b.bounds.height - 6)
            })
        }

        // 8. Alert Window Repeat Rules (40pt, choiceGround)
        capturePair(name: "Alert Repeat Rules (40pt)", surfaceName: "Sheet (#FFFFFF, choiceGround)", surfaceBg: baseTheme.panel, isChoiceSurface: true, isOnGlass: false) { theme in
            let rules = AlertRepeatRulesView(theme: theme)
            rules.frame = CGRect(x: 0, y: 0, width: 420, height: AlertRepeatRulesView.height)
            rules.show([
                AlertRepeatButton(id: .onlyOnce, title: "Only Once", countText: "1 time", isSelected: true, hint: "", keyDigit: 1),
                AlertRepeatButton(id: .onceADay, title: "Once a Day", countText: "5 times", isSelected: false, hint: "", keyDigit: 2),
                AlertRepeatButton(id: .everyTime, title: "Every Time", countText: "83 times", isSelected: false, hint: "", keyDigit: 3)
            ], caption: "Repeat")
            return (rules, { v in (v as! AlertRepeatRulesView).lens.frame }, { v in
                let r = v as! AlertRepeatRulesView
                return CGRect(x: r.bounds.width * 0.42, y: 4, width: r.bounds.width * 0.24, height: r.bounds.height - 8)
            })
        }

        // 9. Settings card WITH choiceGround (for comparison)
        capturePair(name: "Settings Segment (26pt, choiceGround)", surfaceName: "Settings Card (#FFFFFF, choiceGround)", surfaceBg: baseTheme.panel, isChoiceSurface: true, isOnGlass: false) { theme in
            let seg = KeelSegmentedControl(
                segments: [
                    KeelSegmentItem(id: "g", title: "Green up"),
                    KeelSegmentItem(id: "r", title: "Red up")
                ],
                selectedId: "g",
                size: .medium,
                theme: theme
            )
            return (seg, { v in (v as! KeelSegmentedControl).lens.frame }, { v in
                let s = v as! KeelSegmentedControl
                let cells = s.cellRects()
                return cells.count > 1 ? cells[1] : s.bounds
            })
        }

        let report = lines.joined(separator: "\n")
        print("=== Point 7: Light Lens Contrast Measurements ===\n\(report)\n===")
        let dir = URL(fileURLWithPath: ".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try (report + "\n").write(to: dir.appendingPathComponent("a145-light-lens-contrast.txt"), atomically: true, encoding: .utf8)
        #expect(lines.count > 5)
        }
    }

    // MARK: - Point 6: Narrowest Window (960x600 & 1000x700 docked) in EN & ZH, Every Page (Portfolio First)

    @Test("Point 6: Narrowest windows (960x600 and 1000x700 docked) in English and Chinese across every page")
    func narrowWindowsEnglishAndChineseSweep() async throws {
        let outDir = URL(fileURLWithPath: Self.narrowDir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        var reportLines: [String] = []
        let configs: [(label: String, size: CGSize, dockedPeek: Bool, lang: AppLanguageChoice)] = [
            ("960x600-en", CGSize(width: 960, height: 600), false, .english),
            ("960x600-zh", CGSize(width: 960, height: 600), false, .simplifiedChinese),
            ("1000x700-docked-en", CGSize(width: 1000, height: 700), true, .english),
            ("1000x700-docked-zh", CGSize(width: 1000, height: 700), true, .simplifiedChinese)
        ]

        for cfg in configs {
            try await AppUser.opensKeel(width: cfg.size.width, height: cfg.size.height) { user in
                user.marketMoves = false
                try await user.store.setLanguage(cfg.lang)
                await user.settle()

                let sample = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 11, day: 30))
                await user.store.tradeHistory.importStatement(ActivityStatement(
                    account: sample.account, period: sample.period, generatedAt: sample.generatedAt, trades: sample.trades
                ))
                await user.settle()

                @MainActor func checkScreen(_ pageTag: String, savePhoto: Bool = true) async throws {
                    await user.settle()
                    let root = user.controller.workspaceRootView
                    root.frame = CGRect(origin: .zero, size: cfg.size)
                    root.layoutSubtreeIfNeeded()

                    DrawnTextRecorder.start()
                    let repLight = try OffscreenRenderer.renderBitmap(view: root, appearance: .aqua)
                    let drawn = DrawnTextRecorder.stop()
                    let cutOffs = drawn.filter(\.isCutOff).sorted { $0.text < $1.text }

                    if savePhoto {
                        if let png = repLight.representation(using: .png, properties: [:]) {
                            try png.write(to: outDir.appendingPathComponent("\(cfg.label)-\(pageTag)-light.png"))
                        }
                        let repDark = try OffscreenRenderer.renderBitmap(view: root, appearance: .darkAqua)
                        if let png = repDark.representation(using: .png, properties: [:]) {
                            try png.write(to: outDir.appendingPathComponent("\(cfg.label)-\(pageTag)-dark.png"))
                        }
                    }

                    if !cutOffs.isEmpty {
                        for item in cutOffs {
                            let line = "CUT [\(cfg.label) | \(pageTag)] \"\(item.text)\" avail=\(Int(item.availableSize.width))x\(Int(item.availableSize.height)) need=\(Int(item.neededSize.width))x\(Int(item.neededSize.height)) wrapped=\(item.isWrapped)"
                            reportLines.append(line)
                        }
                    }
                }

                // 1. Portfolio (Positions, Orders, Filled, Cancelled, Gallery, WhatIf) — Portfolio first!
                user.store.selectPortfolioTab(.positions)
                user.store.setSelection(.position(id: "NVDA"))
                if cfg.dockedPeek { user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("portfolio-positions")

                user.store.selectPortfolioTab(.orders)
                user.store.setSelection(.order(id: "o2"))
                if cfg.dockedPeek { user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("portfolio-orders")

                user.store.selectPortfolioTab(.filled)
                user.store.setSelection(.fill(id: "f1"))
                if cfg.dockedPeek { user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("portfolio-filled")

                user.store.selectPortfolioTab(.cancelled)
                user.store.setSelection(.cancelledOrder(id: "c1"))
                if cfg.dockedPeek { user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("portfolio-cancelled")

                user.store.selectPortfolioTab(.positions)
                user.store.setDisplayMode(.gallery, for: .portfolio)
                try await checkScreen("portfolio-gallery", savePhoto: false)
                user.store.setDisplayMode(.list, for: .portfolio)

                if !cfg.dockedPeek {
                    user.store.setWhatIfOpen(true)
                    user.store.setWhatIfMovePercent(-5.0)
                    try await checkScreen("portfolio-whatif")
                    user.store.setWhatIfOpen(false)
                }

                // 2. Trade & Options
                _ = await user.store.dispatchCommand(.trade)
                if cfg.dockedPeek { user.store.setSelection(.symbol("NVDA")); user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("trade-chart")

                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                await user.controller.tradePageViewController.optionChainViewController.ensureChainLoaded()
                if cfg.dockedPeek { user.store.setSelection(.symbol("NVDA")); user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("trade-options")

                // 3. Charts
                _ = await user.store.dispatchCommand(.charts)
                if cfg.dockedPeek { user.store.setSelection(.symbol("NVDA")); user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("charts")

                // 4. History
                _ = await user.store.dispatchCommand(.history)
                if cfg.dockedPeek {
                    if let first = user.store.tradeHistory.content.trades.first {
                        user.store.setSelection(.trade(first.id))
                    }
                    user.store.openPeek()
                    await user.store.settlePeek()
                }
                try await checkScreen("history")

                // 5. Notifications
                _ = await user.store.dispatchCommand(.notifications)
                if cfg.dockedPeek { user.store.setSelection(.notification(id: "n1")); user.store.openPeek(); await user.store.settlePeek() }
                try await checkScreen("notifications")
            }
        }

        let summary = reportLines.isEmpty ? "ZERO cut-off texts across all 4 narrow configs!" : reportLines.joined(separator: "\n")
        print("=== Point 6: Narrow Windows Cut-Off Audit (\(reportLines.count) entries) ===\n\(summary)\n===")
        try (summary + "\n").write(
            to: URL(fileURLWithPath: ".build/pictures-of-mine/a145-narrow-cutoffs.txt"),
            atomically: true,
            encoding: .utf8
        )
        // Toolbar search placeholder and Trade detail header caption must never be cut off in narrow windows.
        #expect(!reportLines.contains { $0.contains("Search symbols, pages, settings") }, "Toolbar search placeholder cut off in narrow window")
        #expect(!reportLines.contains { $0.contains("NVDA \u{00B7} NVIDIA Corp") }, "Trade detail header caption cut off in narrow docked window")
    }

    // MARK: - Verification of A145 Large & Small Repairs

    @Test("Repairs verification: neutral grey KeelChip lens, glass working-order chips, unified metrics and ChoiceSurface")
    func verifyA145Repairs() async throws {
        // 1. Chosen KeelChip uses neutral grey lens (never blue) on live glass.
        try GlassStage.withActiveStage {
            for isDark in [true, false] {
                let win = GlassHiddenWindow(size: CGSize(width: 240, height: 80), dark: isDark)
                defer { win.finish() }
                let root = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 240, height: 80))
                root.wantsLayer = true
                win.contentView = root
                let theme = KeelTheme(reduceMotion: true)
                NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                    root.layer?.backgroundColor = theme.background.cgColor
                }
                let chip = KeelChip(title: "NVDA only", isSelected: true, showsRemoveButton: true, theme: theme, onRemove: {})
                let sz = chip.intrinsicContentSize
                chip.frame = CGRect(x: 20, y: 24, width: sz.width, height: sz.height)
                root.addSubview(chip)
                root.layoutSubtreeIfNeeded()
                GlassStage.pass(0.08)
                let photo = try #require(GlassCamera.photo(root, scale: 2))
                let sample = photo.color(atPointX: chip.frame.minX + 5, y: chip.frame.midY)
                #expect(abs(sample.b - sample.r) < 18, "Chosen KeelChip looks blue instead of neutral grey: \(sample)")
            }
        }

        // 2. Positions working-order chips stand on KeelGlassBody (Orders/Filled/Cancelled two-line layout is owned by A165).
        try await AppUser.opensKeel(width: 1000, height: 700) { user in
            user.marketMoves = false
            let table = user.controller.portfolioPageViewController.tableView

            user.store.selectPortfolioTab(.positions)
            user.store.setSelection(.position(id: "NVDA"))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            #expect(!table.positionsTableView.orderChipsOverlay.bodiesById.isEmpty, "Working-order chips must stand on KeelGlassBody")
        }

        // 3. Row neighbor heights, ChartFitButton glass on non-.full charts, & ChoiceSurface checks.
        let compactChart = ChartCanvasView(style: .order)
        let fitBtn = ChartFitButton()
        compactChart.addSubview(fitBtn)
        fitBtn.show(title: "Auto", toolTip: nil, theme: .default)
        #expect(fitBtn.subviews.contains { $0 is KeelGlassBody }, "ChartFitButton must stand on KeelGlassBody on non-.full charts too")

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let listPane = user.controller.sidebarViewController.listPaneView
            let headerButtons = user.sight.views(of: KeelIconButton.self, in: listPane).filter { !$0.isHidden }
            #expect(!headerButtons.isEmpty && headerButtons.allSatisfy { $0.frame.height == listPane.titleButtonRect.height })

            user.store.setWhatIfOpen(true)
            await user.settle()
            let whatIf = try #require(user.sight.views(of: WhatIfStressView.self).first)
            #expect(whatIf is KeelChoiceSurface)
            user.store.setWhatIfOpen(false)
        }
    }
}
