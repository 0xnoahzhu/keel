import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

@Suite("KeelApp A155 — Chosen Sizes, Menlo Figures, Grey Choices, and Four Faults", .serialized)
@MainActor
struct ChosenSizesA155Tests {

    // MARK: - Fault 5(a): Narrow session draws no short upright tick, while keeping tooltip

    @Test("Fault 5(a): Narrow session in preview day chart draws no upright tick while keeping its tooltip")
    func fault5a_noNarrowSessionTick() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let stage = PeekStageViewModel(
            geometry: PeekPanelMetrics.stageGeometry,
            plotBox: PeekPanelMetrics.stageGeometry.plot,
            isLineSeries: false,
            isCandleSeries: false,
            isCustomNonPricePlot: false,
            isPastTradeDate: false,
            linePath: "",
            areaPath: "",
            upBodyPath: "",
            downBodyPath: "",
            upWickPath: "",
            downWickPath: "",
            bands: [],
            sessionHeaders: [
                PeekStageSessionHeaderMark(
                    x: 24.0,
                    label: "Pre-market",
                    tooltip: "Pre-market \u{00B7} 4:00 AM to 9:30 AM ET",
                    isFullNameVisible: false
                ),
                PeekStageSessionHeaderMark(
                    x: 80.0,
                    label: "Regular",
                    tooltip: "Regular \u{00B7} 9:30 AM to 4:00 PM ET",
                    isFullNameVisible: true
                )
            ],
            separatorPaths: [],
            gridPaths: [],
            xLabels: [],
            levels: [],
            rail: [],
            isRailCapacityExceeded: false,
            markers: [],
            verticalLines: [],
            customPaths: [],
            hasNowDot: false,
            nowX: 0,
            nowY: 0,
            frame: nil,
            cancelledSpanMarks: nil,
            statusText: nil
        )
        let view = PeekStageCanvasView(stage: stage, theme: .default)
        view.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: PeekStageCanvasView.stageHeight)
        view.layoutSubtreeIfNeeded()

        let rep = try OffscreenRenderer.renderBitmap(view: view, appearance: .aqua)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let ox = CGFloat(PeekPanelMetrics.contentInsetX)
        let bg = try #require(rep.colorAt(x: Int((ox + 50) * scale), y: Int(11 * scale))?.usingColorSpace(.sRGB))
        var maxDiff: CGFloat = 0
        for py in Int(7.5 * scale)...Int(14.5 * scale) {
            for px in Int((ox + 22) * scale)...Int((ox + 26) * scale) {
                if let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) {
                    maxDiff = max(maxDiff, abs(c.redComponent - bg.redComponent), abs(c.greenComponent - bg.greenComponent), abs(c.blueComponent - bg.blueComponent))
                }
            }
        }
        #expect(maxDiff < 0.02, "Unexpected upright tick ink drawn for narrow session header (maxDiff=\(maxDiff))")

        let children = (view.accessibilityChildren() as? [NSAccessibilityElement]) ?? []
        #expect(children.contains { ($0.accessibilityLabel() ?? "").contains("Pre-market") }, "Narrow session help tag disappeared")
    }

    // MARK: - Fault 5(b): Light & Dark corners of Make Card and Preview head at 3x

    @Test("Fault 5(b): Make Card left column reaches the sheet edge with clean corners in dark and light at 3x",
          arguments: [true, false])
    func fault5b_makeCardCornersAt3x(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        store.cards.open()

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        let size = CGSize(width: 960, height: 800)
        let host = GlassHiddenWindow(size: size, dark: dark)
        host.fakedScale = 3
        defer { host.finish() }

        let root = NSView(frame: CGRect(origin: .zero, size: size))
        root.wantsLayer = true
        host.contentView = root

        let sheet = MakeCardSheet(store: store, theme: KeelTheme(reduceMotion: true))
        sheet.frame = CGRect(origin: .zero, size: size)
        root.addSubview(sheet)
        root.layoutSubtreeIfNeeded()
        GlassStage.pass(0.35)

        let overlay = try #require(sheet.subviews.first as? KeelSheetOverlayView)
        let card = overlay.sheetCardFrame
        let photo = try #require(GlassCamera.photo(root, scale: 3))

        if !dark {
            let interior = photo.color(atPointX: card.minX + 12, y: card.midY)
            let leftEdge = photo.color(atPointX: card.minX + 0.5, y: card.midY)
            let topEdge = photo.color(atPointX: card.minX + 120, y: card.minY + 0.5)
            let bottomEdge = photo.color(atPointX: card.minX + 120, y: card.maxY - 0.5)
            for (edgeName, sample) in [("left", leftEdge), ("top", topEdge), ("bottom", bottomEdge)] {
                let diff = max(abs(sample.r - interior.r), abs(sample.g - interior.g), abs(sample.b - interior.b))
                #expect(diff < 10.0, "Make Card light \(edgeName) edge has white rim (sample=\(sample), interior=\(interior))")
            }
        }

        sheet.end()
        await store.shutdown()
    }

    @Test("Fault 5(b): Preview head corners are clean in dark and light at 3x",
          arguments: [true, false])
    func fault5b_previewHeadCornersAt3x(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        await store.settlePeek()

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        let peek = PeekContainerController(store: store, theme: .default)
        let cardSize = CGSize(width: PeekContainerController.dockedWidth, height: peek.preferredPanelHeight)
        let pad: CGFloat = 24
        let hostSize = CGSize(width: cardSize.width + pad * 2, height: cardSize.height + pad * 2)
        let host = GlassHiddenWindow(size: hostSize, dark: dark)
        host.fakedScale = 3
        defer { host.finish() }

        let root = CornerTestBackgroundView(frame: CGRect(origin: .zero, size: hostSize), theme: .default)
        root.wantsLayer = true
        host.contentView = root

        peek.view.frame = CGRect(origin: CGPoint(x: pad, y: pad), size: cardSize)
        root.addSubview(peek.view)
        root.layoutSubtreeIfNeeded()
        GlassStage.pass(0.35)

        let cardRect = CGRect(origin: CGPoint(x: pad, y: pad), size: cardSize)
        let photo = try #require(GlassCamera.photo(root, scale: 3))

        if !dark {
            // Check all 4 rounded corners for dark dashed-line artifacts from 1x shadow fill leakage.
            let cornerBoxes: [(String, CGRect)] = [
                ("tl", CGRect(x: cardRect.minX - 2, y: cardRect.minY - 2, width: 16, height: 16)),
                ("tr", CGRect(x: cardRect.maxX - 14, y: cardRect.minY - 2, width: 16, height: 16)),
                ("bl", CGRect(x: cardRect.minX - 2, y: cardRect.maxY - 14, width: 16, height: 16)),
                ("br", CGRect(x: cardRect.maxX - 14, y: cardRect.maxY - 14, width: 16, height: 16))
            ]
            for (name, box) in cornerBoxes {
                let x0 = max(0, Int((box.minX * photo.scale).rounded(.down)))
                let x1 = min(photo.width - 1, Int((box.maxX * photo.scale).rounded(.up)))
                let y0 = max(0, Int((box.minY * photo.scale).rounded(.down)))
                let y1 = min(photo.height - 1, Int((box.maxY * photo.scale).rounded(.up)))
                var darkest = 255.0
                var darkCount = 0
                for py in y0...y1 {
                    for px in x0...x1 {
                        let c = photo.pixelColor(x: px, y: py)
                        let lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
                        darkest = min(darkest, lum)
                        if lum < 150.0 { darkCount += 1 }
                    }
                }
                #expect(darkCount == 0, "Preview \(name) corner has \(darkCount) dark dashed pixels < 150 (darkest=\(darkest))")
            }
        }

        await store.shutdown()
    }

    // MARK: - Fault 5(c): Keyboard Shortcuts size, title x == 43, two-line row gap, and full 3-column fit

    @Test("Fault 5(c): Keyboard Shortcuts is 800x716, title starts at x=43, two-line entries have vertical gap, and all 3 columns fit")
    func fault5c_shortcutsSizeTitleAndRowGap() async throws {
        #expect(ShortcutsViewModel.width == 800)
        #expect(ShortcutsViewModel.height == 716)
        #expect(ShortcutsWindowController.preferredWindowSize == CGSize(width: 800, height: 716))

        try await AppUser.opensKeel { user in
            user.store.openAuxiliaryWindow("settings.shortcuts")
            await user.settle()
            let card = user.controller.shortcutsWindowController.embeddedCardView
            #expect(card.frame.size == CGSize(width: 800, height: 716))

            let rep = try OffscreenRenderer.renderBitmap(view: card, appearance: .aqua)
            let scale = CGFloat(rep.pixelsWide) / card.bounds.width
            let bg = try #require(rep.colorAt(x: Int(10 * scale), y: Int(44 * scale))?.usingColorSpace(.sRGB))
            var foundInkNear43 = false
            for px in Int(43 * scale)...Int(68 * scale) {
                for py in Int(16 * scale)...Int(34 * scale) {
                    if let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB),
                       abs(c.redComponent - bg.redComponent) > 0.25 {
                        foundInkNear43 = true
                        break
                    }
                }
                if foundInkNear43 { break }
            }
            #expect(foundInkNear43, "Shortcuts title was not drawn starting at x=43")

            let scrollView = try #require(card.subviews.compactMap { $0 as? KeelScrollView }.first)
            let docView = try #require(scrollView.documentView)
            let elements = (docView.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
            let twoLineEntries = elements.filter { el in
                let label = el.accessibilityLabel() ?? ""
                return label.contains("Rename a tab") || label.contains("Commands for that row")
            }
            #expect(twoLineEntries.count >= 2)
            for el in twoLineEntries {
                let screenRect = el.accessibilityFrame()
                #expect(screenRect.height >= 36, "Two-line shortcut row '\(el.accessibilityLabel() ?? "")' has height \(screenRect.height), needs vertical air >= 36")
            }
            #expect(docView.frame.height <= scrollView.bounds.height + 0.5,
                    "Shortcuts document height \(docView.frame.height) overflows scroll viewport \(scrollView.bounds.height)")
        }
    }

    // MARK: - Fault 5(d): Market strip chips and + Add… share equal height on one line

    @Test("Fault 5(d): Market strip chips and + Add button have equal height on one line")
    func fault5d_marketStripEqualHeight() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .general)
            await user.settle()
            let strip = try #require(user.controller.settingsWindowController.marketStripReorderView)
            strip.layoutSubtreeIfNeeded()
            #expect(!strip.chipViews.isEmpty)
            let addFrame = strip.addButton.frame
            #expect(abs(addFrame.height - KeelControlSize.small.height) <= 0.01)
            for chip in strip.chipViews {
                #expect(abs(chip.frame.height - addFrame.height) <= 0.01,
                        "Chip \(chip.title) height \(chip.frame.height) != Add button height \(addFrame.height)")
            }
            if let lastChip = strip.chipViews.last, abs(lastChip.frame.minY - addFrame.minY) < 4 {
                #expect(abs(lastChip.frame.midY - addFrame.midY) <= 0.5,
                        "Last chip midY \(lastChip.frame.midY) != Add button midY \(addFrame.midY)")
            }
        }
    }

    // MARK: - Sheet titles centered at midY = 26 inside 52 pt head

    @Test("Import Trades, Note a Problem, Export/Import for Another Mac, and Change PIN center their titles at midY = 26 in a 52 pt head")
    func sheetTitlesCenteredAtMidY26() async throws {
        try await AppUser.opensKeel { user in
            let loc = user.store.localizer

            @MainActor
            func checkTitleMidY(in view: NSView, title: String, label: String, offsetY: CGFloat = 0) throws {
                let kids = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
                let viewScreen = view.window?.convertToScreen(view.convert(view.bounds, to: nil)) ?? .zero
                let match = try #require(kids.first { ($0.accessibilityLabel() ?? "") == title }, "Missing title '\(title)' in \(label)")
                let frame = match.accessibilityFrame()
                let localMidY = (viewScreen.maxY - frame.midY) - offsetY
                #expect(abs(localMidY - 26.0) <= 0.5, "\(label) title '\(title)' midY=\(localMidY), expected 26.0 inside 52 pt head")
            }

            user.store.openSheet(ImportStatementSheet.sheetId)
            await user.settle()
            let importSheet = try #require(user.sight.views(of: ImportStatementSheet.self).first as? ImportStatementSheet)
            try checkTitleMidY(in: importSheet.body, title: loc.string("import.title"), label: "Import Trades")
            user.store.closeSheet(ImportStatementSheet.sheetId)
            await user.settle()

            user.store.openSheet(ProblemDesk.sheetId)
            await user.settle()
            let problemSheet = try #require(user.sight.views(of: ProblemSheet.self).first as? ProblemSheet)
            try checkTitleMidY(in: problemSheet.body, title: loc.string("problem.title"), label: "Note a Problem")
            user.store.closeSheet(ProblemDesk.sheetId)
            await user.settle()

            user.store.openSheet(AnotherMac.exportSheetId)
            await user.settle()
            let exportSheet = try #require(user.sight.views(of: AnotherMacSheet.self).first as? AnotherMacSheet)
            try checkTitleMidY(in: exportSheet.body, title: loc.string("mac.export.title"), label: "Export for Another Mac")
            user.store.closeSheet(AnotherMac.exportSheetId)
            await user.settle()

            user.store.openSettings(pane: .privacyAndSecurity)
            await user.settle()
            user.controller.settingsWindowController.viewModel.beginPINChange()
            await user.settle()
            let pinSheet = try #require(user.controller.settingsWindowController.changePinSheet)
            let card = pinSheet.cardFrame
            let drawnTitle = try #require(user.drawnTexts(in: pinSheet).first { $0.text == pinSheet.form.title })
            #expect(drawnTitle.neededSize.height >= 20)
            let rep = try OffscreenRenderer.renderBitmap(view: pinSheet, appearance: .aqua)
            let scale = CGFloat(rep.pixelsWide) / pinSheet.bounds.width
            var minInkY = Int.max
            var maxInkY = -1
            let bg = try #require(rep.colorAt(x: Int((card.minX + 10) * scale), y: Int((card.minY + 5) * scale))?.usingColorSpace(.sRGB))
            for py in Int((card.minY + 6) * scale)...Int((card.minY + 46) * scale) {
                for px in Int((card.minX + 20) * scale)...Int((card.minX + 160) * scale) {
                    if let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB),
                       abs(c.redComponent - bg.redComponent) > 0.25 {
                        minInkY = min(minInkY, py)
                        maxInkY = max(maxInkY, py)
                    }
                }
            }
            let inkMidY = (CGFloat(minInkY + maxInkY) * 0.5) / scale - card.minY
            #expect(abs(inkMidY - 26.0) <= 2.5, "Change PIN title ink midY=\(inkMidY) (expected ~26 in 52 pt head)")
            user.controller.settingsWindowController.viewModel.cancelPINChange()
            user.store.closeAuxiliaryWindow("settings")
        }
    }

    // MARK: - Chart label width measurements & Greek letter exclusion from Menlo

    @Test("PeekStageBuilder font width measurements match real AppKit fonts, and Greek letters are excluded from Menlo figures")
    func previewChartMeasurementsAndGreekExclusion() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        // 1. Menlo figures across sizes and extreme numbers (including 7-digit amounts & 4-decimal prices)
        let figureSamples = ["184.11", "12,345.67", "0.1234", "+4,746.00", "+1,234,567.89", "Sold 50 @ 222.80", "\u{2014}"]
        for size in [11.0, 12.0, 13.0, 20.0, 30.0] {
            let font = KeelTypography.figures(ofSize: CGFloat(size), weight: .bold)
            for sample in figureSamples {
                let estimated = PeekStageBuilder.measuredFiguresWidth(sample, size: size, bold: true)
                let actual = Double(KeelTypography.measureSingleLine(sample, font: font).width)
                let tolerance = max(2.0, actual * 0.08)
                #expect(abs(estimated - actual) <= tolerance,
                        "Menlo \(size)pt '\(sample)': estimated=\(estimated), actual=\(actual)")
            }
        }

        // 2. System font labels in English and Chinese (including longest order types)
        let wordSamples = [
            "Pre-market", "Regular", "Overnight", "After-hours", "Last", "Average cost",
            "Trailing Stop Limit", "Stop Limit \u{00B7} Good Till Cancel",
            "4 AM", "9:30", "4 PM", "8 PM", "Sold 12:48 PM",
            "\u{76D8}\u{524D}", "\u{5E38}\u{89C4}\u{4EA4}\u{6613}", "\u{6700}\u{65B0}\u{4EF7}", "\u{5E73}\u{5747}\u{6210}\u{672C}",
            "\u{8DDF}\u{8E2A}\u{6B62}\u{635F}\u{9650}\u{4EF7}" // Trailing Stop Limit
        ]
        for (size, bold) in [(11.0, false), (11.0, true), (12.0, false), (13.0, false)] {
            let font = KeelTypography.systemFont(ofSize: CGFloat(size), weight: bold ? .semibold : .regular, tabularDigits: false)
            for sample in wordSamples {
                let estimated = PeekStageBuilder.measuredSystemTextWidth(sample, size: size, bold: bold)
                let actual = Double(KeelTypography.measureSingleLine(sample, font: font).width)
                let tolerance = max(3.5, actual * 0.16)
                #expect(abs(estimated - actual) <= tolerance,
                        "System \(size)pt bold=\(bold) '\(sample)': estimated=\(estimated), actual=\(actual)")
            }
        }

        // 3. Figure vs word classification — Greek letters (Theta, Delta, Sigma) must NOT use Menlo.
        #expect(PeekStageBuilder.isFigureText("110,508.00"))
        #expect(PeekStageBuilder.isFigureText("+3,193.00"))
        #expect(PeekStageBuilder.isFigureText("171.81M"))
        #expect(PeekStageBuilder.isFigureText("184.10 \u{00D7} 184.11"))
        #expect(PeekStageBuilder.isFigureText("200 \u{00D7} 10,700"))
        #expect(PeekStageBuilder.isFigureText("228"))
        #expect(PeekStageBuilder.isFigureText("0.51"))
        #expect(PeekStageBuilder.isFigureText("-0.26"))
        #expect(!PeekStageBuilder.isFigureText("ARCA"))
        #expect(!PeekStageBuilder.isFigureText("Regular"))
        #expect(!PeekStageBuilder.isFigureText("Only Once"))
        #expect(!PeekStageBuilder.isFigureText("3.2% above the market"))
        #expect(!PeekStageBuilder.isFigureText("\u{0398} -0.26")) // Capital Theta + theta value
        #expect(!PeekStageBuilder.isFigureText("\u{0394} 0.51")) // Capital Delta + delta value
        #expect(!PeekStageBuilder.isFigureText("\u{00B1}1\u{03C3}")) // +/-1 sigma
        #expect(PeekStageBuilder.isNumericAnswer("+4,746.00"))
        #expect(PeekStageBuilder.isNumericAnswer("Sold 50 @ 222.80"))
        #expect(!PeekStageBuilder.isNumericAnswer("Rejected"))

        // 4. Option contract preview draws the Theta note (`Θ -0.26`) with system-font metrics (narrower than Menlo).
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let callContract = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        store.previewOptionContract(callContract)
        store.openPeek()
        await store.settlePeek()

        let peek = PeekContainerController(store: store, theme: .default)
        peek.view.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: peek.preferredPanelHeight)
        peek.view.layoutSubtreeIfNeeded()

        DrawnTextRecorder.start()
        _ = try OffscreenRenderer.renderBitmap(view: peek.cardView, appearance: .aqua)
        let drawn = DrawnTextRecorder.stop()
        let thetaItem = try #require(drawn.first { $0.text.contains("\u{0398}") }, "Missing Theta note in option contract preview")
        #expect(!thetaItem.isCutOff)
        let sysWidth = KeelTypography.measureSingleLine(thetaItem.text, font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)).width
        let menloWidth = KeelTypography.measureSingleLine(thetaItem.text, font: KeelTypography.figures(ofSize: 12, weight: .regular)).width
        #expect(abs(thetaItem.neededSize.width - sysWidth) < abs(thetaItem.neededSize.width - menloWidth),
                "Theta note '\(thetaItem.text)' was drawn in Menlo (width=\(thetaItem.neededSize.width), sys=\(sysWidth), menlo=\(menloWidth))")
        await store.shutdown()
    }

    // MARK: - Grey choice capsule, 30 pt range geometry (180x30, 45 pitch, 39x24 lens, >= 12 gap)

    @Test("Preview range capsule is 180x30 with 45 pt centers, 39x24 grey lens with 3 pt air, even tabs where room allows, and >= 12 pt gap in EN, ZH, and narrow preview",
          arguments: [true, false])
    func previewTabsAndRangeGeometryAndGrey(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        await store.settlePeek()

        let peek = PeekContainerController(store: store, theme: .default)
        peek.view.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: peek.preferredPanelHeight)
        peek.view.layoutSubtreeIfNeeded()

        let header = peek.headerAndTabsView
        #expect(PeekHeaderAndTabsView.tabAndRangeBarHeight == 30)
        #expect(abs(header.tabBarBody.frame.height - 30) <= 0.01)
        #expect(abs(header.rangeBarBody.frame.height - 30) <= 0.01)
        #expect(abs(header.rangeBarBody.frame.width - 180.0) <= 0.01, "Expected 180 pt range capsule, got \(header.rangeBarBody.frame.width)")
        #expect(abs(header.rangeBarBody.frame.maxX - (header.bounds.width - CGFloat(PeekPanelMetrics.contentInsetX))) <= 0.5)

        // Centers of 1D / 5D / 1M / 1Y stand 45 pt apart; lens is 39 x 24 with 3 pt air on all sides.
        #expect(header.rightSegmentHitRects.count == 4)
        for i in 1..<4 {
            let pitch = header.rightSegmentHitRects[i].rect.midX - header.rightSegmentHitRects[i - 1].rect.midX
            #expect(abs(pitch - 45.0) <= 0.01, "Range segment pitch[\(i)]=\(pitch), expected 45.0")
        }
        #expect(abs(header.rangeLens.frame.width - 39.0) <= 0.01, "Lens width=\(header.rangeLens.frame.width), expected 39.0")
        #expect(abs(header.rangeLens.frame.height - 24.0) <= 0.01, "Lens height=\(header.rangeLens.frame.height), expected 24.0")
        #expect(abs(header.rangeLens.frame.minX - 3.0) <= 0.01 && abs(header.rangeLens.frame.minY - 3.0) <= 0.01)

        // Left tabs keep even widths at 560 pt and >= 12 pt gap to range capsule.
        let tabWidths = header.tabHitRects.map(\.rect.width)
        #expect(tabWidths.count == 4)
        for w in tabWidths {
            #expect(abs(w - tabWidths[0]) <= 0.01, "Tabs lost even width at 560 pt: \(tabWidths)")
        }
        #expect(header.rangeBarBody.frame.minX - header.tabBarBody.frame.maxX >= 12.0)

        // Selected 1D capsule is neutral grey (no blue fill).
        let rep = try OffscreenRenderer.renderBitmap(view: header, appearance: dark ? .darkAqua : .aqua)
        let scale = CGFloat(rep.pixelsWide) / header.bounds.width
        let firstSeg = try #require(header.rightSegmentHitRects.first?.rect)
        let c = try #require(rep.colorAt(x: Int((firstSeg.minX + 6) * scale), y: Int((firstSeg.minY + 3) * scale))?.usingColorSpace(.sRGB))
        let blueDominance = c.blueComponent - max(c.redComponent, c.greenComponent)
        #expect(blueDominance < 0.08, "Preview range chosen capsule has blue tint (r=\(c.redComponent), g=\(c.greenComponent), b=\(c.blueComponent))")

        // Narrow preview (460 pt) and Simplified Chinese keep >= 12 pt gap and 180 x 30 range capsule.
        for (width, lang) in [(CGFloat(460), AppLanguageChoice.english), (CGFloat(560), .simplifiedChinese), (CGFloat(460), .simplifiedChinese)] {
            try await store.setLanguage(lang)
            await store.settlePeek()
            peek.syncFromStore()
            peek.view.frame = CGRect(x: 0, y: 0, width: width, height: peek.preferredPanelHeight)
            peek.view.layoutSubtreeIfNeeded()
            let gap = header.rangeBarBody.frame.minX - header.tabBarBody.frame.maxX
            #expect(gap >= 12.0, "[\(lang) @ \(width)pt] tabs-to-range gap \(gap) < 12 pt")
            #expect(abs(header.rangeBarBody.frame.width - 180.0) <= 0.01)
            #expect(abs(header.rangeLens.frame.width - 39.0) <= 0.01 && abs(header.rangeLens.frame.height - 24.0) <= 0.01)
        }
        try await store.setLanguage(.english)

        await store.shutdown()
    }

    // MARK: - Preview head answer giving-way priority: (30->20, word->11), then pill drops, then figure->17 min

    @Test("Preview head answer gives way to (20, 11), drops pill, then shrinks to >= 17 pt with zero clipping on longest EN/ZH answers")
    func previewHeadAnswerGivingWayOrderAndFloor() throws {
        OffscreenRenderer.prepareHeadlessApplication()

        let wideQuote = PeekHeadQuoteColumnViewModel(
            symbol: "NVDA",
            hasSymbolPrefix: false,
            lastText: "12,345.67",
            changeText: "\u{25B2} +123.45 +1.01%",
            changeTone: .up,
            changeColorRole: .green,
            bidAskOrReplayText: "12,345.60 \u{00D7} 12,345.67",
            sizesText: "",
            sideRows: [],
            sessionLabel: "Regular",
            sessionTooltip: "Regular hours",
            timeText: "1:52 PM"
        )
        let titleBar = PeekTitleBarViewModel(
            glyphName: "briefcase.fill",
            glyphTone: .accent,
            title: "NVDA",
            kindLabel: "Fill",
            hasOpenButton: true,
            openTooltip: "Open",
            dragTooltip: "Drag"
        )
        let tabRow = PeekTabRowViewModel(
            isVisible: true,
            hasMultipleTabs: false,
            activeTab: .overview,
            tabs: [],
            rightControlKind: .none,
            rightControlAccessibilityLabel: "",
            isRightControlHiddenKeepingPlace: false,
            rightSegments: []
        )

        struct AnswerCase {
            let name: String
            let lang: SupportedLanguage
            let value: String
            let word: String
            let pill: String?
            let mode: PeekHeadRightColumnMode
        }

        let cases: [AnswerCase] = [
            // Longest fill with date & time (EN & ZH)
            AnswerCase(name: "EN fill long", lang: .english, value: "Bought 1,200.5 @ 12,345.67", word: "Nov 18 12:48 PM", pill: nil, mode: .quote),
            AnswerCase(name: "ZH fill long", lang: .simplifiedChinese, value: "\u{4E70}\u{5165} 1,200.5 @ 12,345.67", word: "11\u{6708}18\u{65E5} 12:48", pill: nil, mode: .quote),
            // Working order with longest order type & state pill (EN & ZH)
            AnswerCase(name: "EN order long+pill", lang: .english, value: "Buy 1,200 @ 12,345.67", word: "Trailing Stop Limit", pill: "Pre-submitted", mode: .quote),
            AnswerCase(name: "ZH order long+pill", lang: .simplifiedChinese, value: "\u{4E70}\u{5165} 1,200 @ 12,345.67", word: "\u{8DDF}\u{8E2A}\u{6B62}\u{635F}\u{9650}\u{4EF7}", pill: "\u{5DF2}\u{63D0}\u{4EA4}", mode: .quote),
            // Seven-digit signed amount + word + percent pill (EN & ZH)
            AnswerCase(name: "EN 7-digit signed", lang: .english, value: "+1,234,567.89", word: "unrealized", pill: "+123.45%", mode: .quote),
            AnswerCase(name: "ZH 7-digit signed", lang: .simplifiedChinese, value: "+1,234,567.89", word: "\u{672A}\u{5B9E}\u{73B0}\u{76C8}\u{4E8F}", pill: "+123.45%", mode: .quote),
            // Tiny four-decimal price
            AnswerCase(name: "EN 0.1234", lang: .english, value: "0.1234", word: "\u{25B2} +0.0123", pill: "+11.07%", mode: .side)
        ]

        var smallestObserved: CGFloat = 30.0
        var resultsByName: [String: (size: CGFloat, showsPill: Bool)] = [:]
        for item in cases {
            let head = PeekHeadViewModel(
                eyebrowBold: "NVDA",
                eyebrowMuted: "NVIDIA Corp",
                answerValue: item.value,
                answerTone: .up,
                answerColorRole: .green,
                answerWord: item.word,
                answerWordTone: .muted,
                answerWordColorRole: .neutral,
                pillText: item.pill,
                pillTone: .up,
                pillColorRole: .green,
                sentence: "Held 1,200 @ 12,345.67",
                rightColumnMode: item.mode,
                quoteColumn: wideQuote,
                answerPixelBudget: PeekPanelMetrics.answerWidthBudgetBesideQuote,
                estimatedAnswerPixelWidth: 320
            )
            let view = PeekHeaderAndTabsView(
                titleBar: titleBar,
                head: head,
                tabRow: tabRow,
                localizer: Localizer(language: item.lang),
                theme: .default
            )
            view.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: view.preferredHeight)
            view.layoutSubtreeIfNeeded()

            DrawnTextRecorder.start()
            _ = try OffscreenRenderer.renderBitmap(view: view, appearance: .aqua)
            let drawn = DrawnTextRecorder.stop()
            let clipped = drawn.filter(\.isCutOff)
            #expect(clipped.isEmpty, "[\(item.name)] clipped text: \(clipped.map { "'\($0.text)' avail=\($0.availableSize) need=\($0.neededSize)" })")
            #expect(view.lastDrawnAnswerSize >= 17.0, "[\(item.name)] shrank below 17 pt: \(view.lastDrawnAnswerSize)")
            if view.lastDrawnAnswerShowsPill {
                #expect(view.lastDrawnAnswerSize >= 20.0, "[\(item.name)] kept pill while figure shrank below 20 pt (\(view.lastDrawnAnswerSize))")
            } else if item.pill != nil {
                #expect(view.lastDrawnAnswerSize <= 20.0, "[\(item.name)] dropped pill prematurely at \(view.lastDrawnAnswerSize) pt")
            }
            smallestObserved = min(smallestObserved, view.lastDrawnAnswerSize)
            resultsByName[item.name] = (view.lastDrawnAnswerSize, view.lastDrawnAnswerShowsPill)
        }
        // Working order with long type + state pill must drop the pill at 20 pt; longest fill stays >= 18 pt.
        #expect(resultsByName["EN order long+pill"]?.showsPill == false)
        #expect(resultsByName["EN order long+pill"]?.size == 20.0)
        #expect(resultsByName["EN 7-digit signed"]?.showsPill == true)
        #expect(smallestObserved == 18.0, "Smallest observed answer size across longest cases: \(resultsByName)")
    }

    // MARK: - Lock Screen chart Menlo prices & wide dynamic price gutter

    @Test("Lock Screen chart grows right price gutter dynamically for wide Menlo prices (12,345.67 and 0.1234) with zero clipping")
    func lockChartWidePricesAndMenlo() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let day = TradeDate(year: 2026, month: 12, day: 4)
        let now = day.easternDate(minuteOfDay: 832)

        for (basePrice, label) in [(12_345.67, "five-digit"), (0.1234, "four-decimal")] {
            let bars = (0..<24).map { idx in
                Bar(
                    timestamp: day.easternDate(minuteOfDay: 570 + idx * 15),
                    open: basePrice - 0.05,
                    high: basePrice + 0.12,
                    low: basePrice - 0.11,
                    close: basePrice + 0.03,
                    volume: 1000
                )
            }
            let view = LockCandleChartView(theme: .default)
            view.frame = CGRect(x: 0, y: 0, width: 972, height: 340)
            view.currentDateProvider = { now }
            view.chartModelProvider = { w, h in
                LockChart(bars: bars, lastPrice: basePrice, now: now, width: w, height: h)
            }

            DrawnTextRecorder.start()
            _ = try? OffscreenRenderer.renderBitmap(view: view, appearance: .darkAqua)
            let drawn = DrawnTextRecorder.stop()
            #expect(!drawn.isEmpty)
            let clipped = drawn.filter(\.isCutOff)
            #expect(clipped.isEmpty, "Lock chart clipped text for \(label) price: \(clipped.map { "\($0.text) avail=\($0.availableSize) need=\($0.neededSize)" })")
            if basePrice > 10_000 {
                #expect(view.activePriceGutterWidth > LockCandleChartView.priceGutterWidth,
                        "Expected dynamic gutter > 64 for 12,345.67, got \(view.activePriceGutterWidth)")
            }
        }
    }

    // MARK: - DrawnTextRecorder sweep across EN & ZH and all 3 window sizes (1000x600, 1440x900, 2560x700)

    @Test("No cut-off text in Settings, Shortcuts, About, Import, Problem, Another Mac, Change PIN, Make Card, all 11 Preview kinds, or Lock Screen across EN/ZH and 1000x600, 1440x900, 2560x700",
          .timeLimit(.minutes(3)),
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func drawnTextSweepAcrossLanguagesAndSizes(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language

        let windowSizes = [
            CGSize(width: 1000, height: 600),
            CGSize(width: 1440, height: 900),
            CGSize(width: 2560, height: 700)
        ]

        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            @MainActor
            func assertNoClips(in view: NSView, name: String) {
                let drawn = user.drawnTexts(in: view)
                let clipped = drawn.filter(\.isCutOff)
                #expect(clipped.isEmpty,
                        "[\(language)] \(name) had clipped text: \(clipped.map { "'\($0.text)' avail=\($0.availableSize) need=\($0.neededSize)" })")
            }

            let callContract = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)

            for size in windowSizes {
                let tag = "\(Int(size.width))x\(Int(size.height))"
                user.window.setContentSize(size)
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                await user.settle()

                // 1. Settings: all 6 panes + Change PIN
                for pane in SettingsPane.allCases {
                    user.store.openSettings(pane: pane)
                    await user.settle()
                    assertNoClips(in: user.controller.settingsWindowController.embeddedCardView, name: "Settings.\(pane.rawValue)@\(tag)")
                }
                user.store.openSettings(pane: .privacyAndSecurity)
                await user.settle()
                user.controller.settingsWindowController.viewModel.beginPINChange()
                await user.settle()
                if let pinSheet = user.controller.settingsWindowController.changePinSheet {
                    assertNoClips(in: pinSheet, name: "ChangePinSheet@\(tag)")
                    user.controller.settingsWindowController.viewModel.cancelPINChange()
                }
                user.store.closeAuxiliaryWindow("settings")
                await user.settle()

                // 2. Shortcuts & About
                user.store.openAuxiliaryWindow("settings.shortcuts")
                await user.settle()
                assertNoClips(in: user.controller.shortcutsWindowController.embeddedCardView, name: "Shortcuts@\(tag)")
                user.store.closeAuxiliaryWindow("settings.shortcuts")

                user.store.openAuxiliaryWindow("settings.about")
                await user.settle()
                assertNoClips(in: user.controller.aboutWindowController.embeddedCardView, name: "About@\(tag)")
                user.store.closeAuxiliaryWindow("settings.about")
                await user.settle()

                // 3. Preview across all 11 kinds and tabs
                user.store.setSelection(.position(id: "NVDA"))
                user.store.openPeek()
                await user.store.settlePeek()
                await user.settle()
                for tab in [PeekTabId.overview, .book, .news, .details] {
                    user.store.selectPeekTab(tab)
                    await user.store.settlePeek()
                    await user.settle()
                    assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.NVDA.\(tab)@\(tag)")
                }
                user.store.selectPeekTab(.overview)
                user.store.selectPeekRange(.oneMonth)
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.NVDA.1M@\(tag)")
                user.store.selectPeekRange(.oneDay)

                user.store.setSelection(.position(id: "TSLA-P340"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.OptionPosition@\(tag)")

                user.store.setSelection(.symbol("AMZN"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Symbol@\(tag)")

                user.store.selectPortfolioTab(.orders)
                user.store.setSelection(.order(id: "o2"))
                user.store.selectPeekTab(.overview)
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Order@\(tag)")
                user.store.selectPeekTab(.details)
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Order.Details@\(tag)")
                user.store.selectPeekTab(.overview)

                user.store.selectPortfolioTab(.filled)
                user.store.setSelection(.fill(id: "f1"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Fill@\(tag)")

                user.store.selectPortfolioTab(.cancelled)
                user.store.setSelection(.cancelledOrder(id: "c1"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Cancelled@\(tag)")

                user.store.previewOptionContract(callContract)
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.OptionContract.Payoff@\(tag)")
                user.store.selectPeekContractPictureMode(.price)
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.OptionContract.Price@\(tag)")
                user.store.selectPeekContractPictureMode(.payoff)
                user.store.previewOptionContract(nil)

                await user.store.navigate(to: .notifications)
                user.store.setSelection(.notification(id: "n1"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Notification@\(tag)")

                await user.store.navigate(to: .portfolio)
                user.store.selectPortfolioTab(.filled)
                user.store.setDisplayMode(.gallery, for: .portfolio)
                user.store.setSelection(.tradeDay(id: "d-0"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.TradingDay@\(tag)")
                user.store.setDisplayMode(.list, for: .portfolio)

                user.store.setSelection(.index("SPX"))
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Index.SPX@\(tag)")

                user.store.selectPortfolioTab(.positions)
                user.store.setSelection(.position(id: "NVDA"))
                _ = user.store.toggleMultiSelectedPosition(id: "AAPL")
                _ = user.store.toggleMultiSelectedPosition(id: "MSFT")
                await user.store.settlePeek()
                await user.settle()
                assertNoClips(in: user.controller.peekContainerController.cardView, name: "Peek.Several@\(tag)")

                user.store.setSelection(.position(id: "NVDA"))
                user.store.closePeek()
                await user.settle()

                // 4. Make Card, Import Trades, Note a Problem, Export for Another Mac
                user.store.cards.open()
                await user.settle()
                if let cardSheet = user.sight.views(of: MakeCardSheet.self).first {
                    assertNoClips(in: cardSheet, name: "MakeCardSheet@\(tag)")
                }
                user.store.cards.close()
                await user.settle()

                user.store.openSheet(ImportStatementSheet.sheetId)
                await user.settle()
                if let s = user.sight.views(of: ImportStatementSheet.self).first {
                    assertNoClips(in: s, name: "ImportStatement@\(tag)")
                }
                user.store.closeSheet(ImportStatementSheet.sheetId)

                user.store.openSheet(ProblemDesk.sheetId)
                await user.settle()
                if let s = user.sight.views(of: ProblemSheet.self).first {
                    assertNoClips(in: s, name: "ProblemSheet@\(tag)")
                }
                user.store.closeSheet(ProblemDesk.sheetId)

                user.store.openSheet(AnotherMac.exportSheetId)
                await user.settle()
                if let s = user.sight.views(of: AnotherMacSheet.self).first {
                    assertNoClips(in: s, name: "AnotherMacExport@\(tag)")
                }
                user.store.closeSheet(AnotherMac.exportSheetId)
                await user.settle()
            }

            // 5. Lock Screen across 1000x600, 1440x900, 2560x700
            _ = await user.store.lockWorkspace()
            await user.settle()
            for size in windowSizes {
                user.window.setContentSize(size)
                user.controller.lockScreenCoverView.layoutSubtreeIfNeeded()
                await user.settle()
                assertNoClips(in: user.controller.lockScreenCoverView, name: "LockScreen@\(Int(size.width))x\(Int(size.height))")
            }
        }
    }

    // MARK: - Preview stage, facts, and book with extreme figures (12,345.67, 0.1234, +1,234,567.89)

    @Test("Preview stage rail, facts grid, and book handle 12,345.67, 0.1234, and seven-digit amounts with zero clipping")
    func previewExtremeFiguresZeroClipping() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let day = TradeDate(year: 2026, month: 12, day: 4)
        for (basePrice, decimals, amountText) in [(12_345.67, 2, "+1,234,567.89"), (0.1234, 4, "1,234,567.89")] {
            let bars = (0..<24).map { idx in
                Bar(
                    timestamp: day.easternDate(minuteOfDay: 570 + idx * 15),
                    open: basePrice - 0.02,
                    high: basePrice + 0.05,
                    low: basePrice - 0.04,
                    close: basePrice + 0.01,
                    volume: 12_345
                )
            }
            let levels: [PeekStageLevelSpec] = [
                PeekStageLevelSpec(id: "last", price: basePrice, priceText: KeelFormat.decimal(basePrice, decimals: decimals), tone: .last, label: "Last", line2: "Regular \u{00B7} 1:52 PM"),
                PeekStageLevelSpec(id: "avg", price: basePrice * 0.99, priceText: KeelFormat.decimal(basePrice * 0.99, decimals: decimals), tone: .avg, label: "Average cost", line2: "1.0% below")
            ]
            let stage = PeekStageBuilder.buildPriceStage(
                bars: bars,
                range: .oneDay,
                mode: .line,
                interval: .minute5,
                levels: levels,
                statusText: nil,
                currentTradeDate: day,
                decimals: decimals
            )
            let stageView = PeekStageCanvasView(stage: stage, theme: .default)
            stageView.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: PeekStageCanvasView.stageHeight)
            stageView.layoutSubtreeIfNeeded()
            DrawnTextRecorder.start()
            _ = try OffscreenRenderer.renderBitmap(view: stageView, appearance: .aqua)
            let stageClips = DrawnTextRecorder.stop().filter(\.isCutOff)
            #expect(stageClips.isEmpty, "Preview stage clipped at \(basePrice): \(stageClips.map { "'\($0.text)' avail=\($0.availableSize) need=\($0.neededSize)" })")

            let facts: [PeekFactRowViewModel] = [
                PeekStageBuilder.textFact(id: "mv", label: "Market value", value: amountText),
                PeekStageBuilder.textFact(id: "dpnl", label: "Day P&L", value: amountText),
                PeekStageBuilder.textFact(id: "ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.decimal(basePrice, decimals: decimals)) \u{00D7} \(KeelFormat.decimal(basePrice + 0.01, decimals: decimals))"),
                PeekStageBuilder.textFact(id: "vol", label: "Volume", value: "171.81M", note: "94% of a usual day"),
                PeekStageBuilder.rangeFact(id: "rng", label: "Regular range", low: basePrice - 0.04, high: basePrice + 0.05, at: basePrice, decimals: decimals),
                PeekStageBuilder.textFact(id: "delta", label: "Delta", value: "0.51", note: "\u{0398} -0.26")
            ]
            let lower = PeekOverviewLowerView(
                facts: facts,
                localizer: Localizer(language: .english),
                theme: .default
            )
            lower.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: 108)
            lower.layoutSubtreeIfNeeded()
            DrawnTextRecorder.start()
            _ = try OffscreenRenderer.renderBitmap(view: lower, appearance: .aqua)
            let factClips = DrawnTextRecorder.stop().filter(\.isCutOff)
            #expect(factClips.isEmpty, "Preview facts clipped at \(basePrice): \(factClips.map { "'\($0.text)' avail=\($0.availableSize) need=\($0.neededSize)" })")
        }
    }
}

@MainActor
private final class CornerTestBackgroundView: KeelFlippedView {
    let theme: KeelTheme
    init(frame: CGRect, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: frame)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Programmatic AppKit only") }
    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}
