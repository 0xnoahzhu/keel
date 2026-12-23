import AppKit
import Foundation
import Testing
import KeelDomain
import KeelCore
@testable import KeelUI

/// Flipped opaque canvas container used to lay out control galleries for `.build/pictures/` inspection.
private final class GalleryCanvasView: NSView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            for child in subviews {
                child.applyKeelTheme(theme)
            }
            needsDisplay = true
        }
    }

    var usesPanelBackground = false
    var sectionCaptions: [(frame: CGRect, text: String)] = []

    init(frame: CGRect, theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        (usesPanelBackground ? theme.panel : theme.background).setFill()
        bounds.fill()

        let capFont = KeelTypography.font(.subheadline, emphasized: true)
        for caption in sectionCaptions {
            KeelTypography.drawSingleLine(
                caption.text,
                in: caption.frame,
                font: capFont,
                color: theme.muted,
                alignment: .left
            )
        }
    }
}

@Suite("KeelUI A13 — Theme Tokens, Shared AppKit Controls, Table, Reorder, Layers, and Offscreen Rendering", .serialized)
@MainActor
struct ControlsTests {
    private var picturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures", isDirectory: true)
    }

    private func resolveRGB(_ color: NSColor, appearanceName: NSAppearance.Name) -> (r: Double, g: Double, b: Double, a: Double) {
        let appearance = NSAppearance(named: appearanceName)
        var out: (Double, Double, Double, Double) = (0, 0, 0, 0)
        appearance?.performAsCurrentDrawingAppearance {
            if let srgb = color.usingColorSpace(.sRGB) {
                out = (
                    Double(srgb.redComponent),
                    Double(srgb.greenComponent),
                    Double(srgb.blueComponent),
                    Double(srgb.alphaComponent)
                )
            }
        }
        return out
    }

    @Test("Graphite theme tokens resolve distinct Light/Dark values, swap rise/fall polarity without swapping danger, and respect accessibility flags")
    func themeTokensAndAccessibilityModes() {
        let standard = KeelTheme.default

        let darkBg = resolveRGB(standard.background, appearanceName: .darkAqua)
        let lightBg = resolveRGB(standard.background, appearanceName: .aqua)
        #expect(darkBg.r < 0.16 && lightBg.r > 0.94)

        let darkText = resolveRGB(standard.text, appearanceName: .darkAqua)
        let lightText = resolveRGB(standard.text, appearanceName: .aqua)
        #expect(darkText.r > 0.85 && lightText.r < 0.15)

        // Default polarity: rise is green, fall is red
        let stdRise = resolveRGB(standard.rise, appearanceName: .darkAqua)
        let stdFall = resolveRGB(standard.fall, appearanceName: .darkAqua)
        let stdDanger = resolveRGB(standard.danger, appearanceName: .darkAqua)
        #expect(stdRise.g > stdRise.r)
        #expect(stdFall.r > stdFall.g)

        // Swapped polarity (`ud-swap`): rise becomes red, fall becomes green, while destructive danger stays red
        let swapped = KeelTheme(riseAndFallSwapped: true)
        let swpRise = resolveRGB(swapped.rise, appearanceName: .darkAqua)
        let swpFall = resolveRGB(swapped.fall, appearanceName: .darkAqua)
        let swpDanger = resolveRGB(swapped.danger, appearanceName: .darkAqua)
        #expect(abs(swpRise.r - stdFall.r) < 0.005)
        #expect(abs(swpFall.g - stdRise.g) < 0.005)
        #expect(abs(swpDanger.r - stdDanger.r) < 0.005)
        #expect(swpDanger.r > swpDanger.g)

        // Accessibility modes: Reduce Motion zeroes animation durations; Reduce Transparency & Increase Contrast adjust glass & borders
        let a11y = KeelTheme(
            riseAndFallSwapped: true,
            glassLevel: .tinted,
            reduceTransparency: true,
            increaseContrast: true,
            showBorders: true,
            reduceMotion: true,
            isWindowInactive: false,
            layoutDirection: .rightToLeft
        )
        #expect(a11y.reorderAnimationDuration == 0)
        #expect(a11y.tickFlashDuration == 0)
        #expect(a11y.popoverAnimationDuration == 0)
        #expect(a11y.appKitLayoutDirection == .rightToLeft)

        for kind in [KeelGlassKind.sidebarPane, .inspectorPane, .menu, .popover, .alert] {
            for name in [NSAppearance.Name.darkAqua, .aqua] {
                #expect(resolveRGB(a11y.glassFill(for: kind, isOffscreen: false), appearanceName: name).a == 1.0, "\(kind)")
            }
        }
        // A well of the toolbar lies on the plain page: nothing shows through it, and it is the same in every contrast.
        let well = resolveRGB(a11y.glassFill(for: .capsule, isOffscreen: false), appearanceName: .darkAqua)
        #expect(well.a == resolveRGB(standard.glassFill(for: .capsule, isOffscreen: false), appearanceName: .darkAqua).a)
        let borderStrong = resolveRGB(a11y.glassBorderRing, appearanceName: .darkAqua)
        let borderStd = resolveRGB(standard.glassBorderRing, appearanceName: .darkAqua)
        #expect(borderStrong.a > borderStd.a)

        // Tabular figures across all text styles
        for style in KeelTextStyle.allCases {
            let font = KeelTypography.font(style, emphasized: true, tabularDigits: true)
            let w111 = KeelTypography.measureSingleLine("1,111.11", font: font).width
            let w888 = KeelTypography.measureSingleLine("8,888.88", font: font).width
            #expect(w111 == w888, "Digits must be tabular for style \(style.rawValue)")
        }
    }

    @Test("Every shared AppKit control draws non-blank in Light and Dark at 2x without a window and writes .build/pictures/controls-*.png")
    func everyControlDrawsInLightAndDarkAndBehavesDeterministically() throws {
        var actionLog: [String] = []

        let btnPlain = KeelButton(title: "Clear", role: .plain, size: .medium) { actionLog.append("plain") }
        let btnStd = KeelButton(title: "Options", role: .standard, size: .medium) { actionLog.append("std") }
        let btnPri = KeelButton(title: "Review…", role: .primary, size: .largeCapsule) { actionLog.append("primary") }
        let btnBuy = KeelButton(title: "Buy", role: .buy, size: .medium) { actionLog.append("buy") }
        let btnSell = KeelButton(title: "Sell", role: .sell, size: .medium) { actionLog.append("sell") }
        let btnDestructive = KeelButton(title: "Cancel Order", role: .destructive, size: .largeCapsule) { actionLog.append("destructive") }
        let btnDisabled = KeelButton(title: "Send", role: .primary, size: .medium, isEnabled: false, disabledReason: "Confirm is arming.") { actionLog.append("disabled") }

        #expect(btnPri.trigger() == true)
        #expect(btnDisabled.trigger() == false)
        #expect(btnDisabled.toolTip == "Confirm is arming.")
        #expect(actionLog == ["primary"])

        let glassCapsule = KeelGlassCapsuleGroup(
            items: [
                KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications, 3 unread", badgeText: "3", badgeIsUrgent: true),
                KeelGlassCapsuleItem(id: "lock", symbolName: "lock", accessibilityLabel: "Lock Keel")
            ],
            onSelect: { actionLog.append("capsule:\($0)") }
        )
        #expect(glassCapsule.triggerItem(id: "lock") == true)
        #expect(actionLog.last == "capsule:lock")

        let iconBtn = KeelIconButton(
            symbolName: "eye",
            accessibilityTitle: "Quick Look",
            sizeStyle: .regular24,
            isBordered: true,
            isToggled: true
        ) { actionLog.append("icon") }
        #expect(iconBtn.accessibilityLabel() == "Quick Look")
        #expect(iconBtn.trigger() == true)

        let segContent = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "all", title: "All"),
                KeelSegmentItem(id: "stocks", title: "Stocks"),
                KeelSegmentItem(id: "options", title: "Options")
            ],
            selectedId: "all",
            visualStyle: .content
        ) { actionLog.append("seg:\($0)") }
        #expect(segContent.selectSegment(id: "options") == true)
        #expect(segContent.selectedId == "options")

        let segToolbar = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "list", title: "List"),
                KeelSegmentItem(id: "gallery", title: "Gallery")
            ],
            selectedId: "list",
            visualStyle: .toolbarGlass
        )

        let tabs = KeelTabBar(
            tabs: [
                KeelTabItem(id: "positions", title: "Positions", countText: "8"),
                KeelTabItem(id: "orders", title: "Orders", countText: "4"),
                KeelTabItem(id: "filled", title: "Filled", countText: "3"),
                KeelTabItem(id: "cancelled", title: "Cancelled", countText: "2")
            ],
            selectedTabId: "positions"
        ) { actionLog.append("tab:\($0)") }
        #expect(tabs.selectTab(id: "orders") == true)
        tabs.selectedTabId = "positions"

        let popUp = KeelPopUpButton(
            options: [
                KeelMenuChoiceOption(id: "lmt", title: "Limit"),
                KeelMenuChoiceOption(id: "mkt", title: "Market"),
                KeelMenuChoiceOption(id: "stp", title: "Stop"),
                KeelMenuChoiceOption(id: "mit", title: "Market if Touched", isEnabled: false, disabledReason: "Regular hours only.")
            ],
            selectedId: "lmt",
            accessibilityLabel: "Order type"
        )
        #expect(popUp.handleTypeSelect(characters: "st", at: 10.0) == true)
        #expect(popUp.selectedId == "stp")
        #expect(popUp.selectOption(id: "mit") == false)
        popUp.selectedId = "lmt"

        let pullDown = KeelPullDownButton(title: "Mine", style: .bordered, accessibilityLabel: "Watchlist")
        let swOn = KeelSwitch(isOn: true, labelText: "Show the market strip")
        let swInvalid = KeelSwitch(isOn: true, labelText: "Outside RTH conflict", isInvalidWhenOn: true)
        #expect(swOn.toggle() == true && swOn.isOn == false)
        _ = swOn.toggle()

        let chkOn = KeelCheckbox(state: .on, labelText: "Attach stop and target")
        let chkMix = KeelCheckbox(state: .mixed, labelText: "Partial selection")
        #expect(chkMix.toggle() == true && chkMix.state == .on)
        chkMix.state = .mixed

        let textField = KeelTextField(
            text: "NVDA",
            placeholder: "Symbol",
            labelText: "Symbol",
            accessibilityLabel: "Symbol"
        )
        let errTextField = KeelTextField(
            text: "",
            placeholder: "Price",
            labelText: "Trigger",
            errorText: "Enter a price above zero."
        )
        #expect(errTextField.hasError)

        let numField = KeelNumberField(
            value: 184.35,
            decimals: 2,
            increment: 0.05,
            minimumValue: 0.05,
            maximumValue: 999.00,
            accessibilityLabel: "Limit price"
        )
        #expect(numField.step(direction: 1, largeStep: false) == 184.40)
        #expect(numField.step(direction: 1, largeStep: true) == 184.90)
        numField.rawText = "\u{2212}5.00"
        #expect(numField.value == 0.05) // Clamped to minimumValue after U+2212 normalization
        numField.value = 184.35

        let errNumField = KeelNumberField(
            value: 0,
            decimals: 0,
            increment: 10,
            errorText: "Quantity is zero.",
            accessibilityLabel: "Quantity"
        )

        let searchField = KeelSearchField(
            text: "",
            placeholder: "Search symbol or company",
            shortcutHint: "\u{2318}K",
            accessibilityLabel: "Search symbol or company",
            surfaceStyle: .toolbar
        )

        var removedChip = false
        let chip = KeelChip(
            title: "SPX",
            isSelected: true,
            showsRemoveButton: true,
            removeAccessibilityLabel: "Remove SPX",
            onRemove: { removedChip = true }
        )
        chip.onRemove?()
        #expect(removedChip)

        let chipStrip = KeelReorderableChipStripView(
            items: [
                .init(id: "SPX", title: "SPX"),
                .init(id: "NDX", title: "NDX"),
                .init(id: "RUT", title: "RUT"),
                .init(id: "VIX", title: "VIX")
            ]
        )

        let tagPaper = KeelTagView(text: "PAPER", tone: .warning)
        let tagIB = KeelTagView(text: "IB", tone: .scannerIB, isCompact: true)
        let tagOrder = KeelTagView(text: "Sell stop 172.00", tone: .orderChip)
        let tagPreview = KeelTagView(text: "IB preview", tone: .info)
        let tagHeld = KeelTagView(text: "+5", tone: .rise, isCompact: true)

        let badgeNeutral = KeelBadgeView(style: .neutralCount("4"), accessibilityLabel: "4 working orders")
        let badgeUrgent = KeelBadgeView(style: .urgentRedCount("3"), accessibilityLabel: "3 urgent notifications")
        let badgeDot = KeelBadgeView(style: .statusDot(.accent), accessibilityLabel: "Unread")

        let meterNormal = KeelMeterView(value: 41, maximum: 100, captionText: "41 of 100", accessibilityLabel: "Market data lines")
        let meterWarn = KeelMeterView(value: 80, maximum: 100, captionText: "80 of 100", accessibilityLabel: "History budget")
        let meterCrit = KeelMeterView(value: 96, maximum: 100, captionText: "96 of 100", accessibilityLabel: "Critical budget")
        #expect(meterNormal.resolvedTone == .normal)
        #expect(meterWarn.resolvedTone == .warning)
        #expect(meterCrit.resolvedTone == .critical)

        let flashUp = KeelFlashingValueLabel(text: "184.35", style: .body, emphasized: true, tone: .rise)
        flashUp.triggerFlash(.up, intensity: 0.95, animated: false)
        #expect(flashUp.activeFlashDirection == .up && flashUp.flashIntensity > 0.9)

        let flashDown = KeelFlashingValueLabel(text: "221.26", style: .body, emphasized: true, tone: .fall)
        flashDown.triggerFlash(.down, intensity: 0.95, animated: false)

        let motionOffLabel = KeelFlashingValueLabel(
            text: "184.35",
            theme: KeelTheme(reduceMotion: true)
        )
        motionOffLabel.triggerFlash(.up, intensity: 1.0, animated: false)
        #expect(motionOffLabel.activeFlashDirection == nil && motionOffLabel.flashIntensity == 0)

        let sparkRise = KeelSparklineView(
            values: [179.4, 180.1, 179.8, 181.2, 182.6, 183.0, 184.35],
            referenceValue: 180.0,
            tone: .autoFromReference,
            showsAreaFill: true,
            showsEndDot: true,
            accessibilityLabel: "NVDA sparkline"
        )
        let sparkFall = KeelSparklineView(
            values: [226.1, 225.4, 224.8, 223.1, 222.0, 221.26],
            referenceValue: 225.5,
            tone: .autoFromReference,
            showsAreaFill: true,
            showsEndDot: true,
            accessibilityLabel: "AAPL sparkline"
        )
        let sparkSinglePoint = KeelSparklineView(values: [100.0])

        let emptyState = KeelEmptyStateView(
            symbolName: "bell",
            title: "No Active Alerts",
            subtitle: "Add an alert on a symbol, position, option, or your account.",
            actionTitle: "New Alert…"
        )

        // Individually verify every control renders non-blank at 2x in both Light and Dark without a window
        let individualControls: [(String, NSView, CGSize)] = [
            ("KeelButton", btnPri, CGSize(width: 112, height: 30)),
            ("KeelGlassCapsuleGroup", glassCapsule, glassCapsule.intrinsicContentSize),
            ("KeelIconButton", iconBtn, CGSize(width: 28, height: 28)),
            ("KeelSegmentedControl", segContent, CGSize(width: 210, height: 24)),
            ("KeelTabBar", tabs, CGSize(width: 340, height: 28)),
            ("KeelPopUpButton", popUp, CGSize(width: 140, height: 24)),
            ("KeelPullDownButton", pullDown, CGSize(width: 96, height: 24)),
            ("KeelSwitch", swOn, swOn.intrinsicContentSize),
            ("KeelCheckbox", chkOn, chkOn.intrinsicContentSize),
            ("KeelTextField", textField, CGSize(width: 150, height: 42)),
            ("KeelNumberField", numField, CGSize(width: 144, height: 24)),
            ("KeelSearchField", searchField, CGSize(width: 232, height: 36)),
            ("KeelChip", chip, chip.intrinsicContentSize),
            ("KeelTagView", tagPaper, tagPaper.intrinsicContentSize),
            ("KeelBadgeView", badgeUrgent, badgeUrgent.intrinsicContentSize),
            ("KeelMeterView", meterNormal, CGSize(width: 185, height: 16)),
            ("KeelFlashingValueLabel", flashUp, CGSize(width: 84, height: 24)),
            ("KeelSparklineView", sparkRise, CGSize(width: 120, height: 32)),
            ("KeelSparklineSingle", sparkSinglePoint, CGSize(width: 80, height: 24)),
            ("KeelEmptyStateView", emptyState, CGSize(width: 300, height: 136))
        ]

        for (label, control, size) in individualControls {
            let lightBmp = try OffscreenRenderer.renderBitmap(view: control, size: size, appearance: .aqua, scale: 2.0)
            let darkBmp = try OffscreenRenderer.renderBitmap(view: control, size: size, appearance: .darkAqua, scale: 2.0)
            let lm = OffscreenRenderer.inspect(bitmap: lightBmp)
            let dm = OffscreenRenderer.inspect(bitmap: darkBmp)
            #expect(lm.pixelWidth == Int((size.width * 2).rounded()), "\(label) light width mismatch")
            #expect(dm.pixelHeight == Int((size.height * 2).rounded()), "\(label) dark height mismatch")
            #expect(lm.distinctQuantizedColors >= 2, "\(label) light rendered blank")
            #expect(dm.distinctQuantizedColors >= 2, "\(label) dark rendered blank")
        }

        // Compose complete control showcase canvas -> `.build/pictures/controls-{light,dark}.png`
        let boardSize = CGSize(width: 980, height: 660)
        let canvas = GalleryCanvasView(frame: CGRect(origin: .zero, size: boardSize))
        canvas.sectionCaptions = [
            (CGRect(x: 24, y: 18, width: 420, height: 16), "Push Buttons, Glass Capsules & Icon Controls"),
            (CGRect(x: 24, y: 108, width: 420, height: 16), "Segments, Tabs With Counts, Pop-Up & Pull-Down"),
            (CGRect(x: 24, y: 204, width: 420, height: 16), "Switches, Checkboxes & Fields With Stepper / Error"),
            (CGRect(x: 24, y: 344, width: 420, height: 16), "Search, Draggable Chips, Tags, Badges & Meters"),
            (CGRect(x: 24, y: 472, width: 420, height: 16), "Tick-Flashing Labels, Sparklines & Empty State")
        ]

        btnPlain.frame = CGRect(x: 24, y: 44, width: 68, height: 24)
        btnStd.frame = CGRect(x: 100, y: 44, width: 82, height: 24)
        btnBuy.frame = CGRect(x: 190, y: 44, width: 64, height: 24)
        btnSell.frame = CGRect(x: 262, y: 44, width: 64, height: 24)
        btnPri.frame = CGRect(x: 336, y: 41, width: 104, height: 30)
        btnDestructive.frame = CGRect(x: 450, y: 41, width: 124, height: 30)
        btnDisabled.frame = CGRect(x: 584, y: 44, width: 76, height: 24)
        glassCapsule.frame = CGRect(x: 678, y: 38, width: 73, height: 36)
        iconBtn.frame = CGRect(x: 764, y: 42, width: 28, height: 28)

        segContent.frame = CGRect(x: 24, y: 136, width: 206, height: 24)
        segToolbar.frame = CGRect(x: 244, y: 130, width: 152, height: 36)
        tabs.frame = CGRect(x: 410, y: 134, width: 348, height: 28)
        popUp.frame = CGRect(x: 772, y: 136, width: 112, height: 24)
        pullDown.frame = CGRect(x: 892, y: 136, width: 68, height: 24)

        swOn.frame = CGRect(x: 24, y: 232, width: 190, height: 22)
        swInvalid.frame = CGRect(x: 224, y: 232, width: 185, height: 22)
        chkOn.frame = CGRect(x: 424, y: 232, width: 190, height: 22)
        chkMix.frame = CGRect(x: 624, y: 232, width: 160, height: 22)

        textField.frame = CGRect(x: 24, y: 268, width: 164, height: 42)
        errTextField.frame = CGRect(x: 204, y: 268, width: 200, height: 58)
        numField.frame = CGRect(x: 420, y: 284, width: 148, height: 24)
        errNumField.frame = CGRect(x: 584, y: 284, width: 148, height: 40)

        searchField.frame = CGRect(x: 24, y: 370, width: 246, height: 36)
        chipStrip.frame = CGRect(x: 286, y: 374, width: 280, height: 28)

        tagPaper.frame = CGRect(x: 24, y: 422, width: 54, height: 20)
        tagIB.frame = CGRect(x: 86, y: 424, width: 24, height: 16)
        tagOrder.frame = CGRect(x: 118, y: 422, width: 108, height: 20)
        tagPreview.frame = CGRect(x: 234, y: 422, width: 74, height: 20)
        tagHeld.frame = CGRect(x: 316, y: 424, width: 26, height: 16)
        badgeNeutral.frame = CGRect(x: 354, y: 424, width: 22, height: 16)
        badgeUrgent.frame = CGRect(x: 384, y: 424, width: 22, height: 16)
        badgeDot.frame = CGRect(x: 416, y: 428, width: 8, height: 8)

        meterNormal.frame = CGRect(x: 452, y: 424, width: 162, height: 16)
        meterWarn.frame = CGRect(x: 626, y: 424, width: 162, height: 16)
        meterCrit.frame = CGRect(x: 800, y: 424, width: 162, height: 16)

        flashUp.frame = CGRect(x: 24, y: 504, width: 92, height: 26)
        flashDown.frame = CGRect(x: 126, y: 504, width: 92, height: 26)
        sparkRise.frame = CGRect(x: 238, y: 498, width: 156, height: 42)
        sparkFall.frame = CGRect(x: 408, y: 498, width: 156, height: 42)
        emptyState.frame = CGRect(x: 590, y: 486, width: 366, height: 150)

        for v in [
            btnPlain, btnStd, btnBuy, btnSell, btnPri, btnDestructive, btnDisabled, glassCapsule, iconBtn,
            segContent, segToolbar, tabs, popUp, pullDown,
            swOn, swInvalid, chkOn, chkMix, textField, errTextField, numField, errNumField,
            searchField, chipStrip,
            tagPaper, tagIB, tagOrder, tagPreview, tagHeld, badgeNeutral, badgeUrgent, badgeDot,
            meterNormal, meterWarn, meterCrit,
            flashUp, flashDown, sparkRise, sparkFall, emptyState
        ] {
            canvas.addSubview(v)
        }

        let stdResult = try OffscreenRenderer.renderLightAndDark(
            view: canvas,
            size: boardSize,
            scale: 2.0,
            to: picturesDirectory,
            name: "controls"
        )
        #expect(FileManager.default.fileExists(atPath: stdResult.lightURL.path))
        #expect(FileManager.default.fileExists(atPath: stdResult.darkURL.path))
        #expect(stdResult.lightMetrics.distinctQuantizedColors >= 24)
        #expect(stdResult.darkMetrics.distinctQuantizedColors >= 24)
        #expect(stdResult.lightMetrics.meanBrightness - stdResult.darkMetrics.meanBrightness >= 20)

        // Render accessibility & swapped-polarity pass -> `.build/pictures/controls-accessibility-{light,dark}.png`
        let a11yTheme = KeelTheme(
            riseAndFallSwapped: true,
            glassLevel: .tinted,
            reduceTransparency: true,
            increaseContrast: true,
            showBorders: true,
            reduceMotion: false
        )
        canvas.applyKeelTheme(a11yTheme)
        flashUp.triggerFlash(.up, intensity: 0.95, animated: false)
        flashDown.triggerFlash(.down, intensity: 0.95, animated: false)

        let a11yResult = try OffscreenRenderer.renderLightAndDark(
            view: canvas,
            size: boardSize,
            scale: 2.0,
            to: picturesDirectory,
            name: "controls-accessibility"
        )
        #expect(a11yResult.lightMetrics.meanBrightness - a11yResult.darkMetrics.meanBrightness >= 20)
        #expect(NSApplication.shared.windows.filter(\.isVisible).isEmpty)
    }

    @Test("Table sorts in 3 clicks, resizes within min/max bounds, drags columns and rows with Esc revert, navigates by keyboard, and writes table/reorder PNGs")
    func tableSortingResizingReorderingEscapeAndKeyboard() throws {
        let columns: [KeelTableColumn] = [
            KeelTableColumn(id: "sym", title: "Symbol", alignment: .left, width: 220, minWidth: 72, maxWidth: 340, defaultWidth: 220, isFlexible: true, isPinnedLeading: true),
            KeelTableColumn(id: "qty", title: "Qty", alignment: .right, width: 64, minWidth: 48, maxWidth: 120, defaultWidth: 64),
            KeelTableColumn(id: "avg", title: "Avg cost", alignment: .right, width: 84, minWidth: 56, maxWidth: 160, defaultWidth: 84),
            KeelTableColumn(id: "last", title: "Last", alignment: .right, width: 82, minWidth: 48, maxWidth: 132, defaultWidth: 82, resizeEdge: .leading),
            KeelTableColumn(id: "day", title: "Day P&L", alignment: .right, width: 102, minWidth: 64, maxWidth: 180, defaultWidth: 102, accessibilitySortAnnouncement: "Day P&L, sorted, largest first"),
            KeelTableColumn(id: "unrl", title: "Unrealized", alignment: .right, width: 138, minWidth: 84, maxWidth: 220, defaultWidth: 138),
            KeelTableColumn(id: "mv", title: "Market value", alignment: .right, width: 112, minWidth: 76, maxWidth: 200, defaultWidth: 112),
            KeelTableColumn(id: "pct", title: "% Net liq", alignment: .right, width: 82, minWidth: 56, maxWidth: 140, defaultWidth: 82),
            KeelTableColumn(id: "acts", title: "", alignment: .right, width: 252, minWidth: 220, maxWidth: 280, defaultWidth: 252, isSortable: false, isResizable: false)
        ]

        let posActions: [KeelTableRowAction] = [
            KeelTableRowAction(id: "add", title: "Add…"),
            KeelTableRowAction(id: "reduce", title: "Reduce…"),
            KeelTableRowAction(id: "close", title: "Close…"),
            KeelTableRowAction(id: "options", title: "Options")
        ]

        let entries: [KeelTableEntry] = [
            .groupHeader(KeelTableGroupHeader(
                id: "core-holdings",
                title: "Account DU0000000 · Positions",
                summaryItems: [
                    KeelTableSummaryItem(text: "5 positions"),
                    KeelTableSummaryItem(text: "Day +5,640.20", tone: .rise, isBold: true)
                ],
                trailingTag: KeelTagModel(text: "Today (from IBKR)", tone: .neutral),
                isCollapsible: true,
                isExpanded: true
            )),
            .row(KeelTableRow(
                id: "NVDA",
                cells: [
                    "sym": KeelTableCell(text: "NVDA", isBold: true, isTabularNumeric: false, leadingDotTone: .accent, inlineTag: KeelTagModel(text: "Sell stop 172.00", tone: .orderChip)),
                    "qty": KeelTableCell(text: "600"),
                    "avg": KeelTableCell(text: "176.20"),
                    "last": KeelTableCell(text: "184.35", tickFlash: .up),
                    "day": KeelTableCell(text: "+3,295.00", tone: .rise),
                    "unrl": KeelTableCell(text: "+4,890.00 +4.63%", tone: .rise),
                    "mv": KeelTableCell(text: "110,610.00"),
                    "pct": KeelTableCell(text: "44.5%")
                ],
                isDraggable: true,
                hoverActions: posActions
            )),
            .row(KeelTableRow(
                id: "NVDA-PUT",
                cells: [
                    "sym": KeelTableCell(text: "NVDA Dec 18 170 Put", isTabularNumeric: false),
                    "qty": KeelTableCell(text: "Long 1"),
                    "avg": KeelTableCell(text: "0.71"),
                    "last": KeelTableCell(text: "0.70"),
                    "day": KeelTableCell(text: "\u{2212}1.00", tone: .fall),
                    "unrl": KeelTableCell(text: "\u{2212}1.00 \u{2212}1.41%", tone: .fall),
                    "mv": KeelTableCell(text: "70.00"),
                    "pct": KeelTableCell(text: "0.0%")
                ],
                isIndentedChild: true,
                isDraggable: true,
                hoverActions: posActions
            )),
            .groupSubtotal(KeelTableSubtotalRow(
                id: "nvda-sub",
                cells: [
                    "sym": KeelTableCell(text: "NVDA subtotal", tone: .muted, isTabularNumeric: false),
                    "day": KeelTableCell(text: "+3,294.00", tone: .rise),
                    "unrl": KeelTableCell(text: "+4,889.00", tone: .rise),
                    "mv": KeelTableCell(text: "110,680.00", tone: .muted),
                    "pct": KeelTableCell(text: "44.5%", tone: .muted)
                ]
            )),
            .row(KeelTableRow(
                id: "AAPL",
                cells: [
                    "sym": KeelTableCell(text: "AAPL", isBold: true, isTabularNumeric: false, inlineTag: KeelTagModel(text: "Sell limit 238.00", tone: .orderChip)),
                    "qty": KeelTableCell(text: "300"),
                    "avg": KeelTableCell(text: "214.50"),
                    "last": KeelTableCell(text: "221.26", tickFlash: .down),
                    "day": KeelTableCell(text: "\u{2212}1,617.00", tone: .fall),
                    "unrl": KeelTableCell(text: "+2,028.00 +3.15%", tone: .rise),
                    "mv": KeelTableCell(text: "66,378.00"),
                    "pct": KeelTableCell(text: "26.7%")
                ],
                isDraggable: true,
                hoverActions: posActions
            )),
            .row(KeelTableRow(
                id: "MSFT",
                cells: [
                    "sym": KeelTableCell(text: "MSFT", isBold: true, isTabularNumeric: false),
                    "qty": KeelTableCell(text: "120"),
                    "avg": KeelTableCell(text: "430.10"),
                    "last": KeelTableCell(text: "451.55"),
                    "day": KeelTableCell(text: "+435.60", tone: .rise),
                    "unrl": KeelTableCell(text: "+2,574.00 +4.99%", tone: .rise),
                    "mv": KeelTableCell(text: "54,186.00"),
                    "pct": KeelTableCell(text: "21.8%")
                ],
                isDraggable: true,
                hoverActions: posActions
            )),
            .row(KeelTableRow(
                id: "AMD",
                cells: [
                    "sym": KeelTableCell(text: "AMD", isBold: true, isTabularNumeric: false, inlineTag: KeelTagModel(text: "Buy limit 134.00", tone: .orderChip)),
                    "qty": KeelTableCell(text: "400"),
                    "avg": KeelTableCell(text: "129.40"),
                    "last": KeelTableCell(text: "141.12"),
                    "day": KeelTableCell(text: "+1,623.00", tone: .rise),
                    "unrl": KeelTableCell(text: "+4,688.00 +9.06%", tone: .rise),
                    "mv": KeelTableCell(text: "56,448.00"),
                    "pct": KeelTableCell(text: "22.7%")
                ],
                isDraggable: true,
                hoverActions: posActions
            ))
        ]

        let footer = KeelTableFooter(cells: [
            "sym": KeelTableCell(text: "Total · 5 positions", isBold: true, isTabularNumeric: false),
            "day": KeelTableCell(text: "+3,735.60", tone: .rise, isBold: true),
            "unrl": KeelTableCell(text: "+14,179.00", tone: .rise, isBold: true),
            "mv": KeelTableCell(text: "287,692.00", isBold: true),
            "pct": KeelTableCell(text: "115.7%", isBold: true)
        ])

        let tableSize = CGSize(width: 1180, height: 360)
        let table = KeelTableView(
            columns: columns,
            entries: entries,
            footer: footer,
            usesAlternatingRowBackgrounds: true,
            allowsColumnReordering: true,
            allowsRowReordering: true
        )
        table.frame = CGRect(origin: .zero, size: tableSize)
        table.layoutSubtreeIfNeeded()

        // 1. 3-click sort cycle (`ANSWERS.md`: numbers largest first -> ascending -> nil; Symbol A first -> descending -> nil)
        var observedSorts: [KeelTableSortState?] = []
        table.onSortChanged = { observedSorts.append($0) }

        #expect(table.clickColumnHeader(id: "day") == KeelTableSortState(columnId: "day", direction: .descending))
        #expect(table.clickColumnHeader(id: "day") == KeelTableSortState(columnId: "day", direction: .ascending))
        #expect(table.clickColumnHeader(id: "day") == nil)
        #expect(table.clickColumnHeader(id: "sym") == KeelTableSortState(columnId: "sym", direction: .ascending))
        #expect(table.clickColumnHeader(id: "sym") == KeelTableSortState(columnId: "sym", direction: .descending))
        #expect(table.clickColumnHeader(id: "sym") == nil)
        #expect(observedSorts.count == 6)

        // Leave sorted by Day P&L descending for visual inspection
        _ = table.clickColumnHeader(id: "day")

        // 2. Bounded edge resize + double-click reset to defaultWidth
        #expect(table.resizeColumn(id: "last", toWidth: 12) == 48)
        #expect(table.resizeColumn(id: "last", toWidth: 500) == 132)
        #expect(table.resetColumnWidthToDefault(id: "last") == 82)

        // 3. Column drag reorder: < 4 pt is not a drag; Symbol pinned leading; Esc reverts mid-drag; drop commits once
        var colMoves: [(Int, Int)] = []
        table.onColumnsReordered = { colMoves.append(($0, $1)) }

        let origColumnIds = table.columns.map(\.id)
        table.beginColumnDrag(columnId: "qty", at: CGPoint(x: 260, y: 14))
        table.updateColumnDrag(to: CGPoint(x: 262.5, y: 14)) // 2.5 pt < 4 pt threshold
        #expect(table.columnReorderController.isDragging == false)
        let tinyOut = table.endColumnDrag(at: CGPoint(x: 262.5, y: 14))
        #expect(tinyOut.didActivateDrag == false)
        #expect(colMoves.isEmpty)

        // Dragging `qty` far left cannot displace pinned `sym` at index 0; Esc cancels without committing
        table.beginColumnDrag(columnId: "qty", at: CGPoint(x: 260, y: 14))
        table.updateColumnDrag(to: CGPoint(x: 20, y: 14))
        #expect(table.columnReorderController.activeDragState?.targetIndex == 1)
        table.updateColumnDrag(to: CGPoint(x: 430, y: 14))
        #expect(table.columnReorderController.isDragging == true)
        #expect(table.handleKeyEvent(keyCode: 53) == true) // Esc reverts!
        #expect(table.columnReorderController.isDragging == false)
        #expect(table.columns.map(\.id) == origColumnIds)
        #expect(colMoves.isEmpty)

        // Real column drag drop commits once, then restore
        table.beginColumnDrag(columnId: "qty", at: CGPoint(x: 260, y: 14))
        table.updateColumnDrag(to: CGPoint(x: 365, y: 14))
        let colDrop = table.endColumnDrag(at: CGPoint(x: 365, y: 14))
        #expect(colDrop.committedMove?.from == 1 && colDrop.committedMove?.to == 2)
        #expect(colMoves.count == 1)
        #expect(table.columns[2].id == "qty")
        // Move back so canonical column order is shown in picture
        table.beginColumnDrag(columnId: "qty", at: CGPoint(x: 345, y: 14))
        table.updateColumnDrag(to: CGPoint(x: 250, y: 14))
        _ = table.endColumnDrag(at: CGPoint(x: 250, y: 14))
        #expect(table.columns.map(\.id) == origColumnIds)

        // 4. Keyboard selection & actions (skipping group headers and subtotals)
        var activatedRows: [String] = []
        var peekedRows: [String] = []
        var deletedSets: [Set<String>] = []
        table.onRowActivated = { activatedRows.append($0) }
        table.onQuickLookRequested = { peekedRows.append($0) }
        table.onDeleteRequested = { deletedSets.append($0) }

        #expect(table.handleKeyEvent(keyCode: 125)) // Down -> NVDA
        #expect(table.primarySelectedRowId == "NVDA")
        #expect(table.handleKeyEvent(keyCode: 125)) // Down -> NVDA-PUT
        #expect(table.primarySelectedRowId == "NVDA-PUT")
        #expect(table.handleKeyEvent(keyCode: 125)) // Down -> skips NVDA subtotal -> AAPL!
        #expect(table.primarySelectedRowId == "AAPL")
        #expect(table.handleKeyEvent(keyCode: 119)) // End -> AMD
        #expect(table.primarySelectedRowId == "AMD")
        #expect(table.handleKeyEvent(keyCode: 115)) // Home -> NVDA
        #expect(table.primarySelectedRowId == "NVDA")
        #expect(table.handleKeyEvent(keyCode: 36)) // Return
        #expect(activatedRows == ["NVDA"])
        #expect(table.handleKeyEvent(keyCode: 49)) // Space
        #expect(peekedRows == ["NVDA"])
        #expect(table.handleKeyEvent(keyCode: 51)) // Delete
        #expect(deletedSets == [Set(["NVDA"])])

        // Hover state reveals row action buttons & triggers pointer-hover freeze callback
        var hoverStates: [Bool] = []
        table.onPointerHoverChanged = { hoverStates.append($0) }
        table.setHoveredRow(id: "AAPL")
        #expect(hoverStates == [true])

        let tablePics = try OffscreenRenderer.renderLightAndDark(
            view: table,
            size: tableSize,
            scale: 2.0,
            to: picturesDirectory,
            name: "table"
        )
        #expect(tablePics.lightMetrics.distinctQuantizedColors >= 20)
        #expect(tablePics.darkMetrics.distinctQuantizedColors >= 20)
        #expect(tablePics.lightMetrics.meanBrightness - tablePics.darkMetrics.meanBrightness >= 20)

        // 5. Row drag reorder: mid-drag picture (`reorder-*.png`), Esc revert, drop commit, Option-Down keyboard reorder, and sorted refusal
        var rowMoves: [(Int, Int)] = []
        table.onRowReordered = { rowMoves.append(($0, $1)) }

        table.beginRowDrag(rowId: "AAPL", at: CGPoint(x: 120, y: 140))
        table.updateRowDrag(to: CGPoint(x: 120, y: 196))
        #expect(table.rowReorderController.isDragging == true)

        // Capture mid-drag picture showing lifted AAPL row and shifted neighbors!
        let reorderPics = try OffscreenRenderer.renderLightAndDark(
            view: table,
            size: tableSize,
            scale: 2.0,
            to: picturesDirectory,
            name: "reorder"
        )
        #expect(reorderPics.lightMetrics.meanBrightness - reorderPics.darkMetrics.meanBrightness >= 20)

        // Press Esc to cancel active row drag -> zero moves committed!
        #expect(table.handleKeyEvent(keyCode: 53) == true)
        #expect(table.rowReorderController.isDragging == false)
        #expect(rowMoves.isEmpty)

        // Drag AAPL downward and drop -> commits once!
        table.beginRowDrag(rowId: "AAPL", at: CGPoint(x: 120, y: 140))
        table.updateRowDrag(to: CGPoint(x: 120, y: 178))
        let rowDrop = table.endRowDrag(at: CGPoint(x: 120, y: 178))
        #expect(rowDrop.didActivateDrag && rowDrop.committedMove != nil)
        #expect(rowMoves.count == 1)

        // Keyboard Option-Up moves selected AAPL back up by 1 slot
        _ = table.selectRow(id: "AAPL")
        #expect(table.handleKeyEvent(keyCode: 126, modifiers: [.option]) == true)
        #expect(rowMoves.count == 2)

        // Refused drag when sorted/scanner rule blocks reordering
        var refusalCount = 0
        table.canReorderRowsProvider = { false }
        table.onRowReorderRefused = { refusalCount += 1 }
        table.beginRowDrag(rowId: "NVDA", at: CGPoint(x: 90, y: 52))
        table.updateRowDrag(to: CGPoint(x: 90, y: 80))
        _ = table.endRowDrag(at: CGPoint(x: 90, y: 80))
        #expect(refusalCount == 1)
        #expect(rowMoves.count == 2)
    }

    @Test("Menus built from MenuEntry and ContextMenuItemSpec preserve items, states, checkmarks, submenus, and shortcuts; popovers, sheets, R5 alerts, tooltips, and note bars render cleanly")
    func menusPopoversSheetsAlertsTooltipsAndNoteBar() throws {
        var menuState = CommandMenuState()
        menuState.undoLabel = "Hide Column"
        menuState.isSidebarVisible = true
        menuState.tradeGate = TradeActionGate(
            isAllowed: false,
            blockReason: .disconnected,
            reason: "Not connected to IB Gateway."
        )

        let sections = CommandRouter.menus(for: menuState, localizer: .english)
        var firedCommands: [CommandId] = []
        let mainMenu = KeelMenuBuilder.buildMainMenu(sections: sections) { firedCommands.append($0) }

        #expect(mainMenu.items.count == sections.count)

        for (secIdx, section) in sections.enumerated() {
            let topItem = mainMenu.items[secIdx]
            #expect(topItem.title == section.title)
            #expect(topItem.isEnabled == section.isEnabled)
            guard let sub = topItem.submenu else {
                Issue.record("Missing submenu for section \(section.id.rawValue)")
                continue
            }
            #expect(sub.items.count == section.entries.count)

            for (entryIdx, entry) in section.entries.enumerated() {
                let nsItem = sub.items[entryIdx]
                switch entry {
                case .separator:
                    #expect(nsItem.isSeparatorItem)
                case .header(let text):
                    #expect(nsItem.isSectionHeader)
                    #expect(nsItem.title == text)
                case .item(let cmd):
                    #expect(nsItem.title == cmd.title)
                    #expect(nsItem.image == nil) // macOS 27 hides menu icons
                    let expectedEnabled = cmd.isSystemCommand ? true : cmd.isEnabled
                    #expect(nsItem.isEnabled == expectedEnabled)
                    let expectedState: NSControl.StateValue = (cmd.isChecked == true) ? .on : .off
                    #expect(nsItem.state == expectedState)

                    let (expectedEq, expectedMask) = KeelMenuBuilder.appKitKeyEquivalent(for: cmd.shortcut)
                    #expect(nsItem.keyEquivalent == expectedEq)
                    #expect(nsItem.keyEquivalentModifierMask == expectedMask)

                    if !expectedEnabled {
                        #expect(nsItem.toolTip == cmd.disabledReason)
                    }
                    if let subEntries = cmd.submenu {
                        #expect(nsItem.submenu?.items.count == subEntries.count)
                    }
                }
            }
        }

        // Spot-check key shortcuts (`⌃⌘S`, `⇧⌘L`, `⌘,`, `B`, `?`)
        let viewSection = sections.first(where: { $0.id == .view })!
        let viewMenu = mainMenu.items.first(where: { $0.title == viewSection.title })!.submenu!
        let sidebarItem = viewMenu.items.first(where: { $0.keyEquivalent == "s" && $0.keyEquivalentModifierMask == [.control, .command] })
        #expect(sidebarItem != nil)

        // Context menu from `ContextMenuItemSpec`: zero shortcuts, zero icons, exact enabled states
        let ctxSpecs: [ContextMenuItemSpec] = [
            ContextMenuItemSpec(id: "buy", title: "Buy NVDA…", commandId: .buy, isEnabled: true),
            ContextMenuItemSpec(id: "sell", title: "Sell NVDA…", commandId: .sell, isEnabled: true),
            ContextMenuItemSpec(id: "sep-1", title: "-"),
            ContextMenuItemSpec(id: "modify", title: "Modify Order…", isEnabled: false, disabledReason: "Select a working order."),
            ContextMenuItemSpec(id: "delete", title: "Remove from List", isEnabled: true, isDestructive: true)
        ]
        var pickedCtx: String?
        let ctxMenu = KeelMenuBuilder.buildContextMenu(items: ctxSpecs) { pickedCtx = $0.id }
        #expect(ctxMenu.items.count == 5)
        #expect(ctxMenu.items[2].isSeparatorItem)
        #expect(ctxMenu.items[3].isEnabled == false)
        #expect(ctxMenu.items[3].toolTip == "Select a working order.")
        for item in ctxMenu.items {
            #expect(item.keyEquivalent.isEmpty)
            #expect(item.image == nil)
        }
        _ = pickedCtx

        // Popover & Tooltip window-bounded placement (`KU.place`)
        let bounds = CGRect(x: 8, y: 28, width: 964, height: 540)
        let nearBottomAnchor = CGRect(x: 880, y: 520, width: 60, height: 28)
        let flippedPlacement = KeelPlacement.place(
            anchor: nearBottomAnchor,
            size: CGSize(width: 240, height: 140),
            preferredSide: .bottom,
            alignment: .center,
            bounds: bounds
        )
        #expect(flippedPlacement.side == .top) // Flipped above because bottom lacked room
        #expect(bounds.contains(flippedPlacement.frame))

        // Note bar with Undo & Dismiss + Connection Banner
        var noteEvents: [String] = []
        let noteBar = KeelNoteBarView(
            model: KeelNoteBarModel(
                text: "The Avg cost column is hidden.",
                tone: .neutral,
                leadingSymbolName: "eye.slash",
                undoTitle: "Undo",
                actionTitle: "Columns…",
                dismissAccessibilityLabel: "Dismiss"
            ),
            onUndo: { noteEvents.append("undo") },
            onAction: { noteEvents.append("action") },
            onDismiss: { noteEvents.append("dismiss") }
        )
        noteBar.onUndo?()
        noteBar.onDismiss?()
        #expect(noteEvents == ["undo", "dismiss"])

        let banner = KeelBannerView(
            state: .lost(
                sinceTimeText: "1:52\u{00A0}PM",
                attempt: 2,
                title: "Not connected to IB Gateway since 1:52\u{00A0}PM.",
                body: "Prices are frozen. Working orders stay live at IBKR.",
                attemptSubtitle: "Trying to reconnect: attempt 2.",
                reconnectButtonTitle: "Reconnect Now",
                settingsButtonTitle: "Connection Settings…"
            )
        )

        // Compose non-overlapping layers showcase -> `.build/pictures/layers-{light,dark}.png`
        let layersSize = CGSize(width: 980, height: 640)
        let layersCanvas = GalleryCanvasView(frame: CGRect(origin: .zero, size: layersSize))

        banner.frame = CGRect(x: 0, y: 0, width: 980, height: 36)
        noteBar.frame = CGRect(x: 16, y: 48, width: 520, height: 28)

        let viewMenuView = KeelMenuView(
            entries: viewSection.entries,
            includeShortcuts: true,
            highlightedRowIndex: 0
        )
        let vmSize = viewMenuView.intrinsicContentSize
        viewMenuView.frame = CGRect(x: 16, y: 92, width: vmSize.width, height: vmSize.height)

        let ctxMenuView = KeelMenuView(contextItems: ctxSpecs, highlightedRowIndex: 0)
        let cmSize = ctxMenuView.intrinsicContentSize
        ctxMenuView.frame = CGRect(x: 284, y: 92, width: cmSize.width, height: cmSize.height)

        let popBody = KeelFlippedView(frame: .zero)
        let popTitle = KeelFlashingValueLabel(text: "Modify Working Order", style: .headline, emphasized: true, alignment: .left)
        let popPx = KeelNumberField(value: 172.00, decimals: 2, increment: 0.05, accessibilityLabel: "Stop price")
        let popBtn = KeelButton(title: "Review Change…", role: .primary, size: .medium)
        popTitle.frame = CGRect(x: 8, y: 6, width: 220, height: 20)
        popPx.frame = CGRect(x: 8, y: 36, width: 160, height: 24)
        popBtn.frame = CGRect(x: 8, y: 72, width: 140, height: 24)
        popBody.addSubview(popTitle)
        popBody.addSubview(popPx)
        popBody.addSubview(popBtn)

        let popover = KeelPopoverView(contentView: popBody)
        _ = popover.place(
            at: CGRect(x: 560, y: 54, width: 96, height: 26),
            bodySize: CGSize(width: 248, height: 120),
            preferredSide: .bottom,
            alignment: .start,
            bounds: CGRect(x: 12, y: 12, width: 956, height: 616)
        )

        let tooltip = KeelTooltipView(
            overlay: TooltipOverlay(
                text: "IB's scanner ranks Most active: its order cannot be changed.",
                anchor: OverlayAnchorRect(x: 560, y: 260, width: 120, height: 24)
            ),
            bounds: CGRect(x: 12, y: 12, width: 956, height: 616)
        )

        for v in [banner, noteBar, viewMenuView, ctxMenuView, popover, tooltip] {
            layersCanvas.addSubview(v)
        }

        let layersPics = try OffscreenRenderer.renderLightAndDark(
            view: layersCanvas,
            size: layersSize,
            scale: 2.0,
            to: picturesDirectory,
            name: "layers"
        )
        #expect(layersPics.lightMetrics.distinctQuantizedColors >= 20)
        #expect(layersPics.darkMetrics.distinctQuantizedColors >= 20)
        #expect(layersPics.lightMetrics.meanBrightness - layersPics.darkMetrics.meanBrightness >= 20)

        // ConfirmationAlertOverlay safety rule R5: Return does NOTHING when there is no `.default` button; Escape cancels!
        let cancelOverlay = ConfirmationAlertOverlay(
            kind: .cancelSingleOrder(orderId: "ord-1"),
            title: "Cancel this order?",
            message: "Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (until 4:00\u{00A0}PM\u{00A0}ET). It may still fill until IBKR confirms the cancel.",
            buttons: [
                AlertButtonSpec(id: "keep", title: "Keep Order", role: .cancel),
                AlertButtonSpec(id: "cancelOrder", title: "Cancel Order", role: .destructive)
            ],
            suppressionLabel: "Do not ask again today",
            isSuppressionChecked: false
        )
        var alertAnswers: [String] = []
        let alertView = KeelConfirmationAlertView(overlay: cancelOverlay) { btnId, _ in
            alertAnswers.append(btnId)
        }
        #expect(alertView.hasDefaultReturnButton == false)
        _ = alertView.handleKeyEvent(keyCode: 36) // Return -> MUST NOT fire destructive Cancel Order!
        #expect(alertAnswers.isEmpty)
        _ = alertView.handleKeyEvent(keyCode: 53) // Escape -> fires Keep Order (.cancel)
        #expect(alertAnswers == ["keep"])

        // Informational alert WITH `.default` button DOES answer Return
        let infoOverlay = ConfirmationAlertOverlay(
            kind: .informational,
            title: "Replaying a Past Day",
            message: "Return to today before placing or modifying an order.",
            buttons: [AlertButtonSpec(id: "ok", title: "OK", role: .default)]
        )
        var infoAnswered = false
        let infoAlertView = KeelConfirmationAlertView(overlay: infoOverlay) { id, _ in
            if id == "ok" { infoAnswered = true }
        }
        _ = infoAlertView.handleKeyEvent(keyCode: 36)
        #expect(infoAnswered)

        // Centered opaque Sheet + R5 Confirmation Alert side-by-side showcase -> `.build/pictures/modals-{light,dark}.png`
        let modalsSize = CGSize(width: 980, height: 420)
        let modalsCanvas = GalleryCanvasView(frame: CGRect(origin: .zero, size: modalsSize))

        let sheetContent = GalleryCanvasView(frame: .zero)
        sheetContent.usesPanelBackground = true
        sheetContent.sectionCaptions = [
            (CGRect(x: 20, y: 18, width: 380, height: 18), "Buy 100 NVDA at 184.30 · Limit · Day · DU0000000 PAPER")
        ]
        let warnChk = KeelCheckbox(state: .on, labelText: "I understand this order works outside regular hours.", wrapsLabel: true)
        warnChk.frame = CGRect(x: 20, y: 54, width: 380, height: 42)
        sheetContent.addSubview(warnChk)

        let sheetOverlay = KeelSheetOverlayView(
            sheetTitle: "Review Order",
            cardSize: CGSize(width: 430, height: 240),
            contentView: sheetContent,
            cancelButtonTitle: "Back",
            confirmButtonTitle: "Send Order",
            isConfirmEnabled: true
        )
        sheetOverlay.frame = CGRect(x: 0, y: 0, width: 490, height: 420)
        alertView.frame = CGRect(x: 490, y: 0, width: 490, height: 420)

        modalsCanvas.addSubview(sheetOverlay)
        modalsCanvas.addSubview(alertView)

        let modalsPics = try OffscreenRenderer.renderLightAndDark(
            view: modalsCanvas,
            size: modalsSize,
            scale: 2.0,
            to: picturesDirectory,
            name: "modals"
        )
        #expect(modalsPics.lightMetrics.distinctQuantizedColors >= 16)
        #expect(modalsPics.darkMetrics.distinctQuantizedColors >= 16)

        #expect(modalsPics.lightMetrics.meanBrightness - modalsPics.darkMetrics.meanBrightness >= 20)
        #expect(NSApplication.shared.windows.filter(\.isVisible).isEmpty)
    }

    @Test("A14 — KeelGlassCapsuleGroup gives largeCapsule buttons their full requested width and KeelMenuView opens submenus on hover, click, and Right Arrow")
    func glassCapsuleButtonWidthAndMenuSubmenus() throws {
        // 1. KeelGlassCapsuleGroup takes the full width its `.largeCapsule` button asks for (`Back to Today`)
        let rawButton = KeelButton(title: "Back to Today", role: .primary, size: .largeCapsule)
        let group = KeelGlassCapsuleGroup(
            items: [
                KeelGlassCapsuleItem(
                    id: "backToToday",
                    title: "Back to Today",
                    accessibilityLabel: "Back to Today"
                )
            ],
            prominence: .tintedPrimary
        )
        group.frame = CGRect(origin: .zero, size: group.intrinsicContentSize)
        group.layoutSubtreeIfNeeded()
        #expect(group.intrinsicContentSize.width >= rawButton.intrinsicContentSize.width + KeelMetrics.toolbarGroupInset * 2)

        // 2. KeelMenuView opens submenus on hover, click, and Right Arrow, closes on Left Arrow, and forwards selection
        let host = GalleryCanvasView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        var selectedIds: [String] = []
        let menu = KeelMenuView(
            rows: [
                .item(.init(id: "sidebar", title: "Hide Sidebar")),
                .item(.init(
                    id: "appearance",
                    title: "Appearance",
                    submenuRows: [
                        .item(.init(id: "appearance.auto", title: "Automatic", isChecked: true)),
                        .item(.init(id: "appearance.light", title: "Light", isChecked: false)),
                        .item(.init(id: "appearance.dark", title: "Dark", isChecked: false))
                    ]
                ))
            ],
            onSelectItem: { selectedIds.append($0) }
        )
        let menuSize = menu.intrinsicContentSize
        menu.frame = CGRect(x: 16, y: 16, width: menuSize.width, height: menuSize.height)
        host.addSubview(menu)
        host.layoutSubtreeIfNeeded()

        // Hover over row 1 (`Appearance`) opens submenu
        let row1PointInWindow = menu.convert(CGPoint(x: 24, y: KeelMetrics.menuPadding + KeelMetrics.menuItemHeight + 10), to: nil)
        let hoverEvent = try #require(NSEvent.mouseEvent(
            with: .mouseMoved,
            location: row1PointInWindow,
            modifierFlags: [],
            timestamp: 1,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 0,
            pressure: 0
        ))
        menu.mouseMoved(with: hoverEvent)
        #expect(menu.openSubmenuRowIndex == 1)
        #expect(menu.openSubmenuView?.superview === host)

        // Hovering row 0 (`Hide Sidebar`) closes submenu
        let row0PointInWindow = menu.convert(CGPoint(x: 24, y: KeelMetrics.menuPadding + 10), to: nil)
        let hoverOther = try #require(NSEvent.mouseEvent(
            with: .mouseMoved,
            location: row0PointInWindow,
            modifierFlags: [],
            timestamp: 2,
            windowNumber: 0,
            context: nil,
            eventNumber: 2,
            clickCount: 0,
            pressure: 0
        ))
        menu.mouseMoved(with: hoverOther)
        #expect(menu.openSubmenuView == nil)

        // Click on row 1 (`Appearance`) opens submenu
        let clickEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: row1PointInWindow,
            modifierFlags: [],
            timestamp: 3,
            windowNumber: 0,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 1
        ))
        menu.mouseDown(with: clickEvent)
        #expect(menu.openSubmenuView != nil)
        menu.closeSubmenu()
        #expect(menu.openSubmenuView == nil)

        // Right Arrow opens submenu and focuses first item; Down + Return selects `"appearance.light"`; Left Arrow closes submenu
        menu.highlightedRowIndex = 1
        func makeKey(_ code: UInt16, chars: String = "") throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 4,
                windowNumber: 0,
                context: nil,
                characters: chars,
                charactersIgnoringModifiers: chars,
                isARepeat: false,
                keyCode: code
            ))
        }
        menu.keyDown(with: try makeKey(124)) // Right Arrow
        #expect(menu.openSubmenuView?.highlightedRowIndex == 0)
        menu.keyDown(with: try makeKey(123)) // Left Arrow closes submenu
        #expect(menu.openSubmenuView == nil)

        menu.keyDown(with: try makeKey(124)) // Right Arrow again
        menu.keyDown(with: try makeKey(125)) // Down Arrow -> Light
        #expect(menu.openSubmenuView?.highlightedRowIndex == 1)
        menu.keyDown(with: try makeKey(36, chars: "\r")) // Return
        #expect(selectedIds == ["appearance.light"])
    }

    @Test("A14: a segmented control that fits its titles is narrower, and a click still finds the segment under it")
    func segmentsFitTheirTitles() {
        let items = ["All", "Stocks", "Options"].map { KeelSegmentItem(id: $0, title: $0) }
        let equal = KeelSegmentedControl(segments: items, visualStyle: .content, size: .small, fitsTitles: false)
        let fitted = KeelSegmentedControl(segments: items, visualStyle: .content, size: .small, fitsTitles: true)
        #expect(fitted.intrinsicContentSize.width < equal.intrinsicContentSize.width)
        fitted.frame = CGRect(origin: .zero, size: fitted.intrinsicContentSize)
        #expect(fitted.indexAtPoint(CGPoint(x: 8, y: 8)) == 0)
        #expect(fitted.indexAtPoint(CGPoint(x: fitted.bounds.width * 0.36, y: 8)) == 1)
        #expect(fitted.indexAtPoint(CGPoint(x: fitted.bounds.width - 4, y: 8)) == 2)
    }

    @Test("A14: a menu that is drawn anew keeps its highlighted row, its open submenu and the submenu's keyboard")
    func menuResumes() throws {
        let host = GalleryCanvasView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        func makeMenu() -> KeelMenuView {
            let menu = KeelMenuView(rows: [
                .item(.init(id: "a", title: "First")),
                .item(.init(id: "b", title: "Second", submenuRows: [
                    .item(.init(id: "b1", title: "One")),
                    .item(.init(id: "b2", title: "Two"))
                ]))
            ])
            menu.frame = CGRect(origin: CGPoint(x: 16, y: 16), size: menu.intrinsicContentSize)
            host.addSubview(menu)
            return menu
        }
        let old = makeMenu()
        #expect(old.openSubmenu(atRow: 1, focusFirstItem: true))
        old.openSubmenuView?.highlightedRowIndex = 1
        old.removeFromSuperview()

        let new = makeMenu()
        new.resume(from: old)
        #expect(new.openSubmenuRowIndex == 1)
        #expect(new.openSubmenuView?.superview === host)
        #expect(new.openSubmenuView?.highlightedRowIndex == 1)
        #expect(new.keyboardView === new.openSubmenuView)
    }
}
