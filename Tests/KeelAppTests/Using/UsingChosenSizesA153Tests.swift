import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

@Suite("Using the app A153 — Chosen Sizes, Menlo vs Words, Inline Rename, Grey Lens, and Layout Sweep", .serialized)
@MainActor
struct UsingChosenSizesA153Tests {
    private var picturesOfMineDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func glassBodies(in root: NSView) -> [KeelGlassBody] {
        var found: [KeelGlassBody] = []
        if let body = root as? KeelGlassBody { found.append(body) }
        for child in root.subviews { found.append(contentsOf: glassBodies(in: child)) }
        return found
    }

    private func drawnTexts(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        func visitScrollDocs(_ root: NSView) {
            guard !root.isHidden else { return }
            if let scroll = root as? NSScrollView, let doc = scroll.documentView,
               doc.bounds.height > scroll.contentView.bounds.height + 1,
               doc.bounds.width > 0, doc.bounds.height > 0, doc.bounds.height <= 4_000,
               let rep = doc.bitmapImageRepForCachingDisplay(in: doc.bounds) {
                doc.cacheDisplay(in: doc.bounds, to: rep)
            }
            for child in root.subviews { visitScrollDocs(child) }
        }
        visitScrollDocs(view)
        return DrawnTextRecorder.stop()
    }

    private func findDrawn(_ text: String, in drawn: Set<DrawnText>) -> DrawnText? {
        for entry in drawn where entry.text == text { return entry }
        return nil
    }

    private func findDrawnBookFigure(in drawn: Set<DrawnText>) -> DrawnText? {
        for entry in drawn where entry.availableSize.height == 24 && entry.text.contains(".") { return entry }
        return nil
    }

    private func unexpectedCutOffs(
        in drawn: Set<DrawnText>,
        knownNames: Set<String>,
        knownHeadlines: Set<String>
    ) -> [DrawnText] {
        var result: [DrawnText] = []
        for entry in drawn where entry.isCutOff && !isAllowedIntentionalTruncation(entry, knownNames: knownNames, knownHeadlines: knownHeadlines) {
            result.append(entry)
        }
        return result
    }

    private func closerToMenlo(_ drawn: DrawnText, size: CGFloat, weight: NSFont.Weight = .regular) -> Bool {
        let menlo = KeelTypography.measureSingleLine(drawn.text, font: KeelTypography.figures(ofSize: size, weight: weight)).width
        let sf = KeelTypography.measureSingleLine(drawn.text, font: KeelTypography.systemFont(ofSize: size, weight: weight)).width
        guard abs(menlo - sf) >= 1.2 else { return true }
        return abs(drawn.neededSize.width - menlo) <= abs(drawn.neededSize.width - sf)
    }

    private func closerToSF(_ drawn: DrawnText, size: CGFloat, weight: NSFont.Weight = .regular) -> Bool {
        let menlo = KeelTypography.measureSingleLine(drawn.text, font: KeelTypography.figures(ofSize: size, weight: weight)).width
        let sf = KeelTypography.measureSingleLine(drawn.text, font: KeelTypography.systemFont(ofSize: size, weight: weight)).width
        guard abs(menlo - sf) >= 1.2 else { return true }
        return abs(drawn.neededSize.width - sf) <= abs(drawn.neededSize.width - menlo)
    }

    // MARK: - 1. Figures vs Words across Trade, Charts, Options, Search, and Exercise

    @Test("Trade, Charts, Options, Search, and Exercise draw figures in Menlo and words in system font at chosen sizes")
    func figuresVsWordsAcrossA153Pages() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false

            // 1. Trade page: header price 30 pt Menlo-Bold (never shrunk), change 15 pt Menlo, Bid x Ask 13 pt Menlo, Range without spaces.
            await user.press("2", .command)
            await user.settle()
            let trade = user.controller.tradePageViewController
            let header = trade.quoteHeaderView
            #expect(header.frame.height >= TradeQuoteHeaderView.headerHeight)
            let headerDrawn = drawnTexts(in: header)
            if let display = header.displayModel {
                let priceEntry = try #require(findDrawn(display.lastText, in: headerDrawn))
                let menlo30 = KeelTypography.measureSingleLine(display.lastText, font: KeelTypography.figures(ofSize: 30, weight: .semibold)).width
                #expect(abs(priceEntry.neededSize.width - menlo30) <= 1.5, "Trade header price must stay 30 pt Menlo-Bold")
                #expect(!priceEntry.isCutOff)

                let combinedChange = "\(display.changeText) \(display.changePercentText)"
                let changeEntry = try #require(findDrawn(combinedChange, in: headerDrawn))
                #expect(closerToMenlo(changeEntry, size: 15, weight: .regular), "Trade header change must be 15 pt Menlo")

                if let bidAsk = display.bidAskText, let bidAskEntry = findDrawn(bidAsk, in: headerDrawn) {
                    #expect(closerToMenlo(bidAskEntry, size: 13), "Bid x Ask prices must be 13 pt Menlo")
                }
                #expect(!display.dayRangeText.contains(" \u{2013} "), "Range must have no spaces around the dash: \(display.dayRangeText)")
                let symEntry = try #require(findDrawn(display.symbol, in: headerDrawn))
                #expect(closerToSF(symEntry, size: 15, weight: .semibold), "Trade symbol must be 15 pt SF Pro semibold")
            }

            // Even at 1000 px narrow width, header price remains 30 pt (never shrunk).
            user.window.setContentSize(NSSize(width: 1_000, height: 700))
            await user.settle()
            let narrowHeaderDrawn = drawnTexts(in: header)
            if let display = header.displayModel,
               let narrowPrice = findDrawn(display.lastText, in: narrowHeaderDrawn) {
                let menlo30 = KeelTypography.measureSingleLine(display.lastText, font: KeelTypography.figures(ofSize: 30, weight: .semibold)).width
                #expect(abs(narrowPrice.neededSize.width - menlo30) <= 1.5, "Trade header price must never shrink on narrow windows")
            }
            user.window.setContentSize(NSSize(width: 1_440, height: 900))
            await user.settle()

            // Order book & tape: rows 24 high, figures Menlo 13/12, column heads SF Pro 11.
            let bookDrawn = drawnTexts(in: trade.detailViewController.bookAndTapeView)
            if let venueHead = findDrawn("Venue", in: bookDrawn) {
                #expect(closerToSF(venueHead, size: 11, weight: .semibold))
            }
            if let bidFigure = findDrawnBookFigure(in: bookDrawn) {
                #expect(closerToMenlo(bidFigure, size: 13))
            }

            // 2. Charts page: tile prices Menlo, symbols SF Pro; controls 30 pt.
            await user.press("3", .command)
            await user.settle()
            let charts = user.controller.chartsPageViewController
            #expect(charts.setTabs.frame.height == KeelMetrics.controlHeightLarge)
            #expect(charts.intervalSegments.frame.height == KeelMetrics.controlHeightLarge)
            let chartsDrawn = drawnTexts(in: charts.gridView)
            if let firstTile = charts.gridView.tileViews.first?.content.tile {
                if let symEntry = findDrawn(firstTile.symbol, in: chartsDrawn) {
                    #expect(closerToSF(symEntry, size: 13, weight: .semibold))
                }
                if let pxEntry = findDrawn(firstTile.lastText, in: chartsDrawn) {
                    #expect(closerToMenlo(pxEntry, size: 13, weight: .regular))
                }
            }

            // 3. Options page: rows 28, header 32, strikes 13 pt Menlo-Bold, 5 expiry days at 1440 wide (140 x 28).
            await user.press("2", .command)
            await user.settle()
            try await user.click(.named("Options", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            let oc = trade.optionChainViewController
            #expect(OptionChainTableView.rowHeight == 28)
            #expect(OptionChainTableView.headerHeight == KeelMetrics.tableHeaderHeight)
            #expect(OptionExpiryStripView.stripHeight == 38)
            #expect(OptionExpiryStripView.chipHeight == 28)
            #expect(OptionExpiryStripView.preferredChipWidth == 140)
            #expect(oc.expiryStripView.strip.chips.count >= 5, "At 1440 wide five expiry days stand side by side")

            try await user.click(.named("Iron condor", in: StrategyBuilderView.self))
            #expect(await user.waits { oc.strategyBuilderView.reviewButton.isEnabled })
            let chainDrawn = drawnTexts(in: oc.chainTableView)
            var firstStrikeText: String?
            for row in oc.chainTableView.rows {
                if case .strike(let s) = row { firstStrikeText = s.strikeText; break }
            }
            if let firstStrikeText,
               let strikeEntry = findDrawn(firstStrikeText, in: chainDrawn) {
                #expect(closerToMenlo(strikeEntry, size: 13, weight: .semibold), "Option strike must be 13 pt Menlo-Bold")
            }
            let stratDrawn = drawnTexts(in: oc.strategyBuilderView)
            if let firstLeg = oc.strategyBuilderView.builder.legRows.first,
               let priceEntry = findDrawn(firstLeg.priceText, in: stratDrawn) {
                #expect(closerToMenlo(priceEntry, size: 13), "Strategy leg price must be 13 pt Menlo")
            }

            // 4. Exercise contract field uses Menlo 13 pt.
            let exView = ExerciseContractsView(theme: .default)
            #expect(exView.field.usesFiguresFont)
            #expect(exView.field.fieldForKeyboard.font?.fontName == "Menlo-Regular")
            #expect(exView.field.fieldForKeyboard.font?.pointSize == 13)

            // 5. Command Palette search: prices & change % in Menlo 13, symbols in SF Pro 13 semibold, headings in SF Pro 11.
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            let palette = try #require(user.sight.views(of: CommandPalettePopover.self).first as? CommandPalettePopover)
            let palDrawn = drawnTexts(in: palette.panel)
            if let row = palette.viewModel?.rows.first {
                if let lastEntry = findDrawn(row.lastText, in: palDrawn) {
                    #expect(closerToMenlo(lastEntry, size: 13), "Palette last price must be 13 pt Menlo")
                }
                if let chgEntry = findDrawn(row.changeText, in: palDrawn) {
                    #expect(closerToMenlo(chgEntry, size: 13), "Palette change % must be 13 pt Menlo")
                }
                if let symEntry = findDrawn(row.symbol, in: palDrawn) {
                    #expect(closerToSF(symEntry, size: 13, weight: .semibold), "Palette symbol must be 13 pt SF Pro semibold")
                }
            }
            await user.press(.escape)
        }
    }

    // MARK: - 2. ChartsSetTabsView Inline Rename Field Exact Alignment

    @Test("ChartsSetTabsView inline rename field matches chosen tab font, weight, height, and letter x/y with zero jump")
    func chartsSetTabsInlineRenameMatchesTabExactly() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            await user.press("3", .command)
            await user.settle()
            let page = user.controller.chartsPageViewController
            let tabs = page.setTabs

            // Select a user-editable set so rename is available.
            let foundEditableIdx = tabs.tabs.firstIndex(where: { $0.kind == .user })
            let editableIdx = try #require(foundEditableIdx)
            let editable = tabs.tabs[editableIdx]
            tabs.onSelect?(editable.setId)
            await user.settle()
            let foundChosenIdx = tabs.tabs.firstIndex(where: { $0.setId == editable.setId })
            let chosenIdx = try #require(foundChosenIdx)
            let tabFrameBefore = tabs.frame(ofTab: chosenIdx)
            let tabTextOriginX = tabFrameBefore.minX + 9 // ChartsSetTabsView.padding == 9

            // Open inline rename on the chosen set.
            tabs.onBeginRename?(editable.setId)
            await user.settle()
            let renameField = try #require(tabs.renameField)

            #expect(tabs.lens.isHidden, "Grey lens must hide while inline rename field is open so frames do not double up")
            #expect(renameField.controlSize == .small)
            #expect(renameField.fontWeight == .semibold)
            #expect(renameField.fieldForKeyboard.font?.pointSize == 13)
            #expect(abs(renameField.frame.height - KeelControlSize.small.height) <= 0.5)
            #expect(abs(renameField.frame.midY - tabFrameBefore.midY) <= 0.5)

            // Verify first-letter x of the inner NSTextField matches the tab label's x within 1 pt (zero jump).
            let innerInTabs = renameField.fieldForKeyboard.convert(renameField.fieldForKeyboard.bounds, to: tabs)
            let fieldLetterX = innerInTabs.minX + 2
            #expect(abs(fieldLetterX - tabTextOriginX) <= 1.0,
                    "Inline rename text jumps horizontally: fieldLetterX=\(fieldLetterX), tabTextOriginX=\(tabTextOriginX)")
            #expect(abs(renameField.frame.minX - tabFrameBefore.minX) <= 0.5)
            tabs.onCancelRename?()
        }
    }

    // MARK: - 3. Point 6 Grey Lens & 3x GlassCamera Pictures

    @Test("Point 6 grey lens replaces blue on expiry strip, interval popover, pinned bar, 4h More, and strategy template; captures 3x GlassCamera PNGs")
    func greyLensEverywhereAndGlassCamera3x() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            let toolbar = user.controller.tradePageViewController.chartToolbarView

            // 1. Pinned intervals: single capsule bar + grey KeelGlassLens (not blue).
            #expect(!toolbar.pinnedStripView.bar.isPlain && !toolbar.pinnedStripView.lens.isPlain && !toolbar.pinnedStripView.lens.isHidden)
            #expect(toolbar.pinnedStripView.bar.tint != toolbar.theme.tint)

            // 2. Interval popover (`More`): chosen interval uses grey KeelGlassLens over untinted KeelGlassBody.
            try await user.click(.named("More", in: ChartToolbarView.self))
            #expect(await user.nowSees(.kind(ChartIntervalPopover.self)))
            let popover = try #require(user.sight.views(of: ChartIntervalPopover.self).first as? ChartIntervalPopover)
            #expect(!popover.selectedIntervalLens.isHidden && !popover.selectedIntervalLens.isPlain)
            #expect(popover.intervalPillBodies.values.allSatisfy { $0.tint == nil }, "Interval pills must never be tinted blue")

            // 3. Choosing a non-pinned interval ("4h") puts the grey lens on `More` (`4h ▾`) inside Group 2, not blue.
            try await user.click(.named("4 hours", in: ChartIntervalPopover.self))
            #expect(await user.waits { user.store.tradeChartState.instance().intervalId == "4h" })
            #expect(toolbar.pinnedStripView.isMoreSelected && toolbar.pinnedStripView.moreTitle == "4h")
            #expect(!toolbar.pinnedStripView.lens.isHidden && !toolbar.pinnedStripView.lens.isPlain)
            #expect(toolbar.pinnedStripView.bar.tint != toolbar.theme.tint, "Active More segment (4h) must use grey lens, not blue tint")

            // 4. Extended Hours toggle keeps its faint blue switched-on tint.
            #expect(toolbar.extendedHoursButton.isOn)
            let standaloneExt = CompactToolbarToggleButton(title: "Extended Hours", theme: toolbar.theme)
            standaloneExt.isOn = true
            #expect(glassBodies(in: standaloneExt).first?.tint != nil)

            // 5. Options expiry strip (one capsule + grey lens) & Strategy chosen template (grey lens).
            try await user.click(.named("Options", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            let oc = user.controller.tradePageViewController.optionChainViewController
            let strip = oc.expiryStripView
            #expect(!strip.bar.isHidden && !strip.bar.isPlain)
            #expect(!strip.lens.isHidden && !strip.lens.isPlain)
            #expect(strip.bar.tint != strip.theme.tint)

            try await user.click(.named("Iron condor", in: StrategyBuilderView.self))
            #expect(await user.waits { oc.strategyBuilderView.reviewButton.isEnabled })
            #expect(!oc.strategyBuilderView.selectedTemplateLens.isHidden && !oc.strategyBuilderView.selectedTemplateLens.isPlain)
            let templateBodies = oc.strategyBuilderView.templateGlassBodies
            #expect(templateBodies.count == 6)
            #expect(templateBodies.allSatisfy { $0.tint == nil }, "Selected strategy template must use grey lens, not blue tint")
        }

        // B. 3x GlassCamera renders of the real macOS 27 grey lenses in dark and light -> `.build/pictures-of-mine/`.
        try FileManager.default.createDirectory(at: picturesOfMineDir, withIntermediateDirectories: true)
        try GlassStage.withActiveStage {
            for dark in [true, false] {
                let mode = dark ? "dark" : "light"
                let theme = KeelTheme.default
                let size = NSSize(width: 780, height: 220)
                let win = GlassHiddenWindow(size: size, dark: dark)
                win.fakedScale = 3
                defer { win.finish() }

                let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
                bg.wantsLayer = true
                bg.onDraw = { rect in theme.background.setFill(); rect.fill() }
                win.contentView = bg

                // Row 1: OptionExpiryStripView (one capsule, 5 days of 140 x 28, grey lens under Dec 11).
                let expiryStrip = OptionExpiryStripView(
                    strip: OptionExpiryStrip(
                        chips: [
                            OptionExpiryChip(id: "2026-12-04", title: "Dec 4", daysText: "Today", moveText: "\u{00B1}1.38", kindText: "Weekly", hasEarnings: false, isSelected: false, help: "", earningsHelp: nil),
                            OptionExpiryChip(id: "2026-12-11", title: "Dec 11", daysText: "7d", moveText: "\u{00B1}12.33", kindText: "Weekly", hasEarnings: false, isSelected: true, help: "", earningsHelp: nil),
                            OptionExpiryChip(id: "2026-12-18", title: "Dec 18", daysText: "14d", moveText: "\u{00B1}17.39", kindText: "Monthly", hasEarnings: true, isSelected: false, help: "", earningsHelp: nil),
                            OptionExpiryChip(id: "2026-12-24", title: "Dec 24", daysText: "20d", moveText: "\u{00B1}20.76", kindText: "Weekly", hasEarnings: false, isSelected: false, help: "", earningsHelp: nil),
                            OptionExpiryChip(id: "2026-12-31", title: "Dec 31", daysText: "27d", moveText: "\u{00B1}24.11", kindText: "Weekly", hasEarnings: false, isSelected: false, help: "", earningsHelp: nil)
                        ],
                        canGoBack: true,
                        canGoOn: true
                    ),
                    theme: theme
                )
                expiryStrip.frame = CGRect(x: 4, y: 14, width: 772, height: OptionExpiryStripView.stripHeight)

                // Row 2: Pinned intervals (5m selected on grey lens) + active `4h ▾` pull-down (inner grey lens) + Extended Hours (faint blue).
                let pinned = CompactPinnedIntervalsView(theme: theme)
                pinned.chips = [
                    ChartPinnedChipDisplayItem(id: "1m", shortLabel: "1m", tooltip: "1m", isSelected: false, isAvailable: true),
                    ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5m", isSelected: true, isAvailable: true),
                    ChartPinnedChipDisplayItem(id: "15m", shortLabel: "15m", tooltip: "15m", isSelected: false, isAvailable: true),
                    ChartPinnedChipDisplayItem(id: "1h", shortLabel: "1h", tooltip: "1h", isSelected: false, isAvailable: true),
                    ChartPinnedChipDisplayItem(id: "1D", shortLabel: "1D", tooltip: "1D", isSelected: false, isAvailable: true)
                ]
                pinned.frame = CGRect(origin: CGPoint(x: 16, y: 74), size: pinned.intrinsicContentSize)

                let activeMore = CompactToolbarPullDownButton(title: "4h", theme: theme)
                // As in the strip of the toolbar, whose glass it shares.
                activeMore.usesOwnGlass = false
                activeMore.isTintedActive = true
                activeMore.frame = CGRect(origin: CGPoint(x: pinned.frame.maxX + 10, y: 74), size: activeMore.intrinsicContentSize)

                let extToggle = CompactToolbarToggleButton(title: "Extended Hours", theme: theme)
                extToggle.isOn = true
                extToggle.frame = CGRect(origin: CGPoint(x: activeMore.frame.maxX + 10, y: 74), size: extToggle.intrinsicContentSize)

                // Row 3: Tab bar grey lens reference beside strategy templates.
                let strategyBar = KeelTabBar(
                    tabs: [
                        KeelTabItem(id: "longCall", title: "Long call"),
                        KeelTabItem(id: "coveredCall", title: "Covered call"),
                        KeelTabItem(id: "ironCondor", title: "Iron condor"),
                        KeelTabItem(id: "straddle", title: "Straddle")
                    ],
                    selectedTabId: "ironCondor",
                    equalWidths: false,
                    theme: theme
                )
                strategyBar.frame = CGRect(origin: CGPoint(x: 16, y: 122), size: strategyBar.intrinsicContentSize)

                for sub in [expiryStrip, pinned, activeMore, extToggle, strategyBar] as [NSView] {
                    bg.addSubview(sub)
                }
                bg.layoutSubtreeIfNeeded()
                GlassStage.pass(0.35)

                #expect(!expiryStrip.bar.isPlain && !expiryStrip.lens.isPlain)
                #expect(!pinned.bar.isPlain && !pinned.lens.isPlain)
                #expect(!activeMore.activeLens.isPlain && !activeMore.activeLens.isHidden)

                let shot = try #require(GlassCamera.photo(bg, scale: 3))
                #expect(shot.width == Int(size.width * 3) && shot.height == Int(size.height * 3))
                try shot.write(to: picturesOfMineDir.appendingPathComponent("a153-lens-\(mode).png"))
            }
        }
    }

    // MARK: - 4. DrawnTextRecorder Sweep Across Widths, Heights, Languages, and Extreme Prices

    /// Texts that are deliberately ellipsized by design: strictly company names and news headlines (`A153` second round).
    private func isAllowedIntentionalTruncation(_ entry: DrawnText, knownNames: Set<String>, knownHeadlines: Set<String>) -> Bool {
        let t = entry.text
        return knownNames.contains(t) || knownHeadlines.contains(t)
    }

    @Test("DrawnTextRecorder sweep: EN & zh-Hans across 1000/1440/2560 x 900/700/600 with 184.35, 12,345.67, 0.1234, 7-digit sizes, and -100.00%")
    func drawnTextSweepAcrossSizesLanguagesAndExtremes() async throws {
        let matrix: [(width: CGFloat, height: CGFloat)] = [
            (1_000, 900),
            (1_000, 700),
            (1_000, 600),
            (1_440, 900),
            (1_440, 700),
            (1_440, 600),
            (2_560, 900),
            (2_560, 700),
            (2_560, 600)
        ]
        var loggedCutOffs: Set<String> = []
        var totalDrawnCount = 0

        // A. Extreme prices (184.35, 12,345.67, 0.1234), 7-digit sizes, and -100.00% change on Trade.
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let app = try await WholeWorkspace()
            try await app.store.setLanguage(language)

            let extremes: [(symbol: String, last: Double, prev: Double, bidSize: Int, askSize: Int, volume: Int)] = [
                ("QRNX", 184.35, 180.00, 1_234_567, 2_345_678, 9_876_543),
                ("BRMX", 12_345.67, 12_100.00, 1_500_000, 2_500_000, 8_765_432),
                ("ZZTA", 0.1234, 100.00, 3_456_789, 4_567_890, 9_999_999)
            ]
            let zeroCrash = OtherMarketBroker.contract(for: "KLYR")

            var knownNames = Set<String>()
            for item in extremes {
                let contract = OtherMarketBroker.contract(for: item.symbol)
                if let name = contract.name {
                    knownNames.insert(name)
                    knownNames.insert("\(contract.symbol) \u{00B7} \(name)")
                }
                let quote = Quote(
                    symbol: item.symbol,
                    last: item.last,
                    lastSize: 1_234_567,
                    bid: max(0.0001, item.last - (item.last < 1 ? 0.0005 : 0.05)),
                    ask: item.last + (item.last < 1 ? 0.0005 : 0.05),
                    bidSize: item.bidSize,
                    askSize: item.askSize,
                    open: item.prev,
                    high: max(item.prev, item.last) + 0.10,
                    low: max(0.0001, min(item.prev, item.last)),
                    previousClose: item.prev,
                    regularClose: item.prev,
                    markPrice: item.last,
                    vwap: item.last,
                    volume: item.volume,
                    averageVolume: 5_000_000,
                    feedKind: .live,
                    lastTradeTimestamp: OtherMarketBroker.referenceNow
                )
                await app.broker.emit(.quoteUpdated(contractId: contract.id, quote: quote))
            }
            let crashQuote = Quote(
                symbol: "KLYR",
                last: 0.0,
                lastSize: 1_000_000,
                bid: 0.0,
                ask: 0.01,
                bidSize: 1_111_111,
                askSize: 2_222_222,
                open: 50.0,
                high: 50.0,
                low: 0.0,
                previousClose: 50.0,
                regularClose: 50.0,
                markPrice: 0.0,
                vwap: 10.0,
                volume: 7_654_321,
                averageVolume: 2_000_000,
                feedKind: .live,
                lastTradeTimestamp: OtherMarketBroker.referenceNow
            )
            await app.broker.emit(.quoteUpdated(contractId: zeroCrash.id, quote: crashQuote))
            if let name = zeroCrash.name {
                knownNames.insert(name)
                knownNames.insert("\(zeroCrash.symbol) \u{00B7} \(name)")
            }

            let testSymbols = ["QRNX", "BRMX", "ZZTA", "KLYR"]
            for (w, h) in matrix {
                app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: w, height: h)
                for sym in testSymbols {
                    await app.store.selectSymbol(sym, page: .trade, tradeSubView: .chart)
                    await app.settle()
                    let trade = app.window.tradePageViewController
                    let viewsToCheck: [(String, NSView)] = [
                        ("TradeHeader[\(language),\(Int(w))x\(Int(h)),\(sym)]", trade.quoteHeaderView),
                        ("ChartToolbar[\(language),\(Int(w))x\(Int(h)),\(sym)]", trade.chartToolbarView),
                        ("ChartReadout[\(language),\(Int(w))x\(Int(h)),\(sym)]", trade.chartReadoutView),
                        ("ChartCanvas[\(language),\(Int(w))x\(Int(h)),\(sym)]", trade.chartCanvasView)
                    ]
                    for (label, view) in viewsToCheck {
                        let drawn = drawnTexts(in: view)
                        totalDrawnCount += drawn.count
                        for entry in drawn where entry.isCutOff {
                            let allowed = isAllowedIntentionalTruncation(entry, knownNames: knownNames, knownHeadlines: [])
                            loggedCutOffs.insert("\(allowed ? "ALLOWED" : "UNEXPECTED") \(label): '\(entry.text)' need=(\(Int(entry.neededSize.width.rounded()))x\(Int(entry.neededSize.height.rounded()))) avail=(\(Int(entry.availableSize.width.rounded()))x\(Int(entry.availableSize.height.rounded()))) wrap=\(entry.isWrapped)")
                        }
                        let bad = unexpectedCutOffs(in: drawn, knownNames: knownNames, knownHeadlines: [])
                        #expect(bad.isEmpty, "\(label) cut off: \(bad.map { "'\($0.text)' need=\($0.neededSize) avail=\($0.availableSize)" })")
                    }
                }
            }
            await app.close()
        }

        // B. Full A153 pages & popovers sweep in EN and zh-Hans across all 9 sizes (1000/1440/2560 x 900/700/600).
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1_440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                var knownNames = Set<String>()
                for c in user.store.contractsById.values {
                    if let name = c.name {
                        knownNames.insert(name)
                        knownNames.insert("\(c.symbol) \u{00B7} \(name)")
                    }
                }

                @MainActor func check(_ label: String, view: NSView, knownHeadlines: Set<String> = []) {
                    let drawn = drawnTexts(in: view)
                    totalDrawnCount += drawn.count
                    for entry in drawn where entry.isCutOff {
                        let allowed = isAllowedIntentionalTruncation(entry, knownNames: knownNames, knownHeadlines: knownHeadlines)
                        loggedCutOffs.insert("\(allowed ? "ALLOWED" : "UNEXPECTED") \(label): '\(entry.text)' need=(\(Int(entry.neededSize.width.rounded()))x\(Int(entry.neededSize.height.rounded()))) avail=(\(Int(entry.availableSize.width.rounded()))x\(Int(entry.availableSize.height.rounded()))) wrap=\(entry.isWrapped)")
                    }
                    let bad = unexpectedCutOffs(in: drawn, knownNames: knownNames, knownHeadlines: knownHeadlines)
                    #expect(bad.isEmpty, "\(label) cut off: \(bad.map { "'\($0.text)' need=\($0.neededSize) avail=\($0.availableSize)" })")
                }

                for (w, h) in matrix {
                    user.window.setContentSize(NSSize(width: w, height: h))
                    await user.settle()
                    let tag = "\(language),\(Int(w))x\(Int(h))"

                    // Trade tabs: Book & Tape, News (+ open reader), Facts, Activity, Interval Popover, Calendar Popover, Indicators menu.
                    await user.press("2", .command)
                    await user.settle()
                    let trade = user.controller.tradePageViewController
                    for tab in [TradeDetailTabId.book, .news, .facts, .activity] {
                        user.store.selectTradeDetailTab(tab)
                        await user.settle()
                        let headlines = Set(trade.detailViewController.newsView.viewModel?.headlines.map(\.cleanHeadline) ?? [])
                        check("Trade[\(tag),\(tab)]", view: trade.view, knownHeadlines: headlines)
                        if tab == .news, let firstId = trade.detailViewController.newsView.viewModel?.headlines.first?.id {
                            await trade.detailViewController.openArticle(id: firstId)
                            await user.settle()
                            check("TradeNewsReader[\(tag)]", view: trade.detailViewController.newsView, knownHeadlines: headlines)
                            user.store.closeNewsArticle()
                            await user.settle()
                        }
                    }

                    // Trade beside docked Peek at narrow and standard widths (all 4 detail tabs).
                    if (w == 1_000 && h == 700) || (w == 1_440 && h == 900) {
                        await user.press(.space)
                        _ = await user.waits { user.store.overlays.isPeekOpen }
                        await user.settle()
                        for tab in [TradeDetailTabId.book, .news, .facts, .activity] {
                            user.store.selectTradeDetailTab(tab)
                            await user.settle()
                            let headlines = Set(trade.detailViewController.newsView.viewModel?.headlines.map(\.cleanHeadline) ?? [])
                            check("TradeDocked[\(tag),\(tab)]", view: trade.view, knownHeadlines: headlines)
                        }
                        user.store.selectTradeDetailTab(.book)
                        await user.press(.space)
                        _ = await user.waits { !user.store.overlays.isPeekOpen }
                        await user.settle()
                    }

                    // Trade Gallery
                    if h == 700 || h == 900 {
                        _ = await user.store.dispatchCommand(.asGallery)
                        await user.settle()
                        check("TradeGallery[\(tag)]", view: trade.view)
                        _ = await user.store.dispatchCommand(.asList)
                        await user.settle()
                    }

                    // Interval popover
                    trade.chartToolbarView.toggleIntervalPopover()
                    await user.settle()
                    if let pop = user.sight.views(of: ChartIntervalPopover.self).first {
                        check("IntervalPopover[\(tag)]", view: pop)
                    }
                    await user.press(.escape)
                    await user.settle()

                    // Replay calendar popover
                    if h == 700 || h == 900 {
                        trade.replayTimelineBarView.toggleCalendar()
                        await user.settle()
                        if let cal = user.sight.views(of: ReplayCalendarPopover.self).first {
                            check("ReplayCalendar[\(tag)]", view: cal)
                        }
                        await user.press(.escape)
                        await user.settle()
                    }

                    // Charts page (default 9-up + Held 4-up candles + Add Symbol popover)
                    await user.press("3", .command)
                    await user.settle()
                    let charts = user.controller.chartsPageViewController
                    check("Charts[\(tag)]", view: charts.view)
                    if let heldId = charts.viewModel.visibleTabSets.first(where: { $0.setId == WatchlistSet.automaticHeldId })?.setId,
                       let prevSetId = charts.viewModel.activeSetId {
                        user.store.selectChartsGridSet(id: heldId)
                        await user.settle()
                        check("Charts4Up[\(tag)]", view: charts.view)
                        user.store.selectChartsGridSet(id: prevSetId)
                        await user.settle()
                    }
                    if h == 700 || h == 900 {
                        charts.toggleAddPopover()
                        await user.settle()
                        if let addPop = user.sight.views(of: ChartsAddSymbolPopover.self).first {
                            check("ChartsAddSymbol[\(tag)]", view: addPop)
                        }
                        await user.press(.escape)
                        await user.settle()
                    }

                    // Options chain + Columns popover + Strategy builder (Iron Condor)
                    await user.press("2", .command)
                    await user.settle()
                    await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                    await user.settle()
                    let oc = trade.optionChainViewController
                    await oc.ensureChainLoaded()
                    _ = await oc.applyStrategyTemplate(.ironCondor)
                    await user.settle()
                    check("Options[\(tag)]", view: oc.view)

                    // Column chooser popover
                    oc.toggleColumnChooserPopover()
                    await user.settle()
                    if let colPop = user.sight.views(of: OptionColumnChooserPopover.self).first {
                        check("OptionsColumns[\(tag)]", view: colPop)
                    }
                    await user.press(.escape)
                    await user.settle()

                    // Command Palette search
                    await user.press("k", .command)
                    await user.settle()
                    if let pal = user.sight.views(of: CommandPalettePopover.self).first {
                        check("CommandPalette[\(tag)]", view: pal)
                    }
                    await user.press(.escape)
                    await user.settle()
                }
            }
        }
        if let outPath = ProcessInfo.processInfo.environment["KEEL_A153_SWEEP_LOG"], !outPath.isEmpty {
            let report = (["TOTAL_DRAWN=\(totalDrawnCount) CUTOFFS=\(loggedCutOffs.count)"] + loggedCutOffs.sorted()).joined(separator: "\n") + "\n"
            try? report.write(toFile: outPath, atomically: true, encoding: .utf8)
        }
    }

    @Test("Read-only index keeps its explanation beside 560 pt Peek, and Greek letters stay in the system font")
    func readOnlyIndexAndGreekLetters() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            await user.store.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
            await user.store.market.settled()
            await user.settle()
            user.store.toggleQuickLook()
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()

            let head = try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
            let explanation = try #require(head.displayModel?.readOnlyIndexExplanation)
            #expect(explanation.contains("An index cannot be traded"))
            #expect(head.accessibilityLabel()?.contains(explanation) == true)

            let drawn1440 = drawnTexts(in: head)
            var foundExplanation = false
            for entry in drawn1440 where entry.text.hasPrefix("An index cannot be traded") {
                foundExplanation = true
            }
            #expect(foundExplanation)
            #expect(head.shownTips.contains { $0.text == explanation })

            // Even in a tight narrow header where 2-line text cannot fit, VoiceOver and the tooltip still carry the explanation.
            let originalFrame = head.frame
            head.frame = CGRect(x: 0, y: 0, width: 300, height: head.preferredHeight(forWidth: 300))
            _ = drawnTexts(in: head)
            #expect(head.accessibilityLabel()?.contains(explanation) == true)
            #expect(head.shownTips.contains { $0.text == explanation })
            head.frame = originalFrame

            // Capital Theta (U+0398) and other Greek letters stay in the system font while figures beside them stay in Menlo.
            let attributed = OptionsLook.attributedValue("\u{0398} -0.04", color: .labelColor)
            let thetaFont = try #require(attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            let numberFont = try #require(attributed.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
            #expect(!thetaFont.fontName.contains("Menlo"))
            #expect(numberFont.fontName.contains("Menlo"))
        }
    }

    // MARK: - 5. Second-Round Verifications (Points 2, 3, 4, 6, 7)

    @Test("Point 2: strategy breakevens drop the middle dot when stacked across two lines and keep it on one line, EN & zh-Hans")
    func strategyBreakevensWrapWithoutHangingDot() async throws {
        let pairs: [(String, String)] = [
            ("171.37", "198.63"),
            ("11,234.50", "12,345.50")
        ]
        for (a, b) in pairs {
            let joined = "\(a) \u{00B7} \(b)"
            let figure = StrategyFigure(id: .breakevens, label: "Breakevens", value: joined, tone: .neutral, help: "")
            let narrow = StrategyBuilderView.displayValue(for: figure, width: 94)
            #expect(narrow == "\(a)\n\(b)", "narrow breakeven must not leave a trailing dot: \(narrow)")
            #expect(!narrow.contains("\u{00B7}"))
            let wide = StrategyBuilderView.displayValue(for: figure, width: 220)
            #expect(wide == joined, "wide breakeven keeps middle dot on one line: \(wide)")
        }

        // Verify live StrategyBuilderView in English and Chinese: drawn text has no hanging dot, VoiceOver reads both.
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1_440, height: 900, settings: KeelSettings(language: language)) { user in
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                await user.settle()
                let oc = user.controller.tradePageViewController.optionChainViewController
                await oc.ensureChainLoaded()
                _ = await oc.applyStrategyTemplate(.ironCondor)
                await user.settle()

                let builder = oc.strategyBuilderView
                let shown = try #require(builder.displayedFigureValue(for: .breakevens))
                #expect(shown.contains("\n") && !shown.contains("\u{00B7}"), "\(language): \(shown)")
                let parts = shown.split(separator: "\n").map(String.init)
                #expect(parts.count == 2)

                let drawn = drawnTexts(in: builder)
                var hasHangingDot = false
                for entry in drawn where entry.text.hasSuffix("\u{00B7}") || entry.text.hasSuffix("\u{00B7} ") {
                    hasHangingDot = true
                }
                #expect(!hasHangingDot, "\(language): breakeven left a hanging middle dot")

                // VoiceOver still exposes both breakeven numbers on the figure element.
                let doc = try #require(builder.subviews.compactMap { $0 as? NSScrollView }.first?.documentView)
                let labels = (doc.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
                let beSpoken = labels.first { $0.contains(parts[0]) && $0.contains(parts[1]) }
                #expect(beSpoken != nil, "\(language): VoiceOver missing breakevens \(parts) in \(labels)")
            }
        }
    }

    @Test("Point 3: Trade quote header preferredHeight never bounces back and forth when ticks cross 10, 100 and 1,000")
    func tradeHeaderHeightNeverBouncesOnTicks() async throws {
        let app = try await WholeWorkspace()
        let header = TradeQuoteHeaderView(store: app.store, theme: .default)

        func makeModel(symbol: String, last: Double, change: Double, pct: Double) -> TradeQuoteHeaderDisplayModel {
            TradeQuoteHeaderDisplayModel(
                symbol: symbol,
                name: "Sample Corp",
                lastText: KeelFormat.decimal(last, decimals: 2),
                changeText: KeelFormat.signed(change, decimals: 2),
                changePercentText: "+\(KeelFormat.decimal(pct, decimals: 2))%",
                directionArrow: "\u{25B2}",
                tone: .positive,
                sessionTag: nil,
                extendedCloseComparisonLine: nil,
                lastTradeTimestampText: "",
                hasOrderBookQuote: true,
                bidAskText: "\(KeelFormat.decimal(last - 0.01, decimals: 2)) \u{00D7} \(KeelFormat.decimal(last + 0.01, decimals: 2))",
                bidAskSizesText: "600 \u{00D7} 4,000",
                dayRangeText: "\(KeelFormat.decimal(max(0.01, last - 2), decimals: 2))\u{2013}\(KeelFormat.decimal(last + 2, decimals: 2))",
                volumeText: "10.0M",
                isDelayed: false,
                isFrozen: false,
                frozenText: nil,
                isReadOnlyIndex: false,
                readOnlyIndexExplanation: nil,
                proxyETFSymbol: nil,
                isBuyEnabled: true,
                buyDisabledReason: nil,
                isSellEnabled: true,
                sellDisabledReason: nil,
                isOptionsEnabled: true,
                optionsDisabledReason: nil,
                isAlertEnabled: true,
                alertDisabledReason: nil,
                activeAlertCount: 1,
                activeAlertBadgeText: "1",
                activeAlertBadgeTooltip: nil
            )
        }

        // Crossing sequences round 10, 100, and 1,000 (up, down, up, down at each boundary).
        let sequences: [[(Double, Double, Double)]] = [
            [(9.99, 0.50, 5.27), (10.01, 0.52, 5.48), (9.99, 0.50, 5.27), (10.01, 0.52, 5.48), (9.98, 9.99, 9.99), (10.02, 10.01, 10.01), (9.98, 9.99, 9.99)],
            [(99.99, 9.99, 9.99), (100.01, 10.01, 10.01), (99.99, 9.99, 9.99), (100.01, 10.01, 10.01)],
            [(999.99, 99.99, 9.99), (1_000.01, 100.01, 10.01), (999.99, 99.99, 9.99), (1_000.01, 100.01, 10.01)]
        ]

        for width in stride(from: CGFloat(560), through: CGFloat(900), by: 20) {
            for (seqIndex, seq) in sequences.enumerated() {
                // Fresh symbol per sequence so the decision starts clean for each boundary test.
                let sym = "T\(seqIndex)X"
                var heights: [CGFloat] = []
                for tick in seq {
                    header.displayModel = makeModel(symbol: sym, last: tick.0, change: tick.1, pct: tick.2)
                    heights.append(header.preferredHeight(forWidth: width))
                }
                // Count transitions and ensure monotonic (never shrinks back -> never bounces back and forth).
                var transitions = 0
                for idx in 1..<heights.count {
                    #expect(heights[idx] >= heights[idx - 1], "width=\(Int(width)) seq=\(seqIndex) bounced down: \(heights)")
                    if heights[idx] != heights[idx - 1] { transitions += 1 }
                }
                #expect(transitions <= 1, "width=\(Int(width)) seq=\(seqIndex) jumped \(transitions) times: \(heights)")
            }
        }
        await app.close()
    }

    @Test("Point 4: moving the pointer over ten pills in ChartIntervalPopover and StrategyBuilderView adds no subviews")
    func hoveringPillsAndTemplatesAddsNoSubviews() async throws {
        try await AppUser.opensKeel { user in
            // 1. ChartIntervalPopover: hover across 12 distinct interval pills.
            await user.press("2", .command)
            await user.settle()
            let trade = user.controller.tradePageViewController
            trade.chartToolbarView.toggleIntervalPopover()
            await user.settle()
            let pop = try #require(user.sight.views(of: ChartIntervalPopover.self).first as? ChartIntervalPopover)
            pop.layoutSubtreeIfNeeded()
            let pillBodies = Array(pop.intervalPillBodies.values)
            #expect(pillBodies.count >= 12)
            let popBefore = pop.cardSubviewAdditionCount
            for body in pillBodies.prefix(12) {
                let winPt = body.convert(CGPoint(x: body.bounds.midX, y: body.bounds.midY), to: nil)
                try await user.hover(over: .at(winPt.x, user.window.frame.height - winPt.y))
            }
            #expect(pop.cardSubviewAdditionCount == popBefore, "Interval popover re-added subviews on hover: \(pop.cardSubviewAdditionCount - popBefore)")
            await user.press(.escape)
            await user.settle()

            // 2. StrategyBuilderView: hover across all 6 strategy templates + leg controls (10+ glass targets).
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await user.settle()
            let oc = trade.optionChainViewController
            await oc.ensureChainLoaded()
            _ = await oc.applyStrategyTemplate(.ironCondor)
            await user.settle()
            let builder = oc.strategyBuilderView
            builder.layoutSubtreeIfNeeded()
            let doc = try #require(builder.subviews.compactMap { $0 as? NSScrollView }.first?.documentView)
            let bodies = glassBodies(in: doc)
            #expect(bodies.count >= 10)
            let docBefore = builder.documentSubviewAdditionCount
            for body in bodies.prefix(12) {
                let winPt = body.convert(CGPoint(x: body.bounds.midX, y: body.bounds.midY), to: nil)
                try await user.hover(over: .at(winPt.x, user.window.frame.height - winPt.y))
            }
            #expect(builder.documentSubviewAdditionCount == docBefore, "Strategy builder re-added subviews on hover: \(builder.documentSubviewAdditionCount - docBefore)")
        }
    }

    @Test("Point 6: narrow windows (1000x700, 1280x800, 1000x700 docked) render cleanly and replay chevron stands 12 pt from right edge")
    func narrowWindowsRenderAndReplayButtonStands12FromEdge() async throws {
        try FileManager.default.createDirectory(at: picturesOfMineDir, withIntermediateDirectories: true)

        @MainActor func snap(_ user: AppUser, size: CGSize, name: String) async throws {
            user.window.setContentSize(size)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()
            guard let root = user.window.contentView else { return }
            _ = try OffscreenRenderer.renderLightAndDark(view: root, size: size, scale: 2.0, to: picturesOfMineDir, name: name)
        }

        // English: Trade, Charts, Options at 1000x700 and 1280x800, plus Trade at 1000x700 with docked preview.
        try await AppUser.opensKeel(width: 1_280, height: 800, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            let trade = user.controller.tradePageViewController

            for (size, suffix) in [(CGSize(width: 1_000, height: 700), "1000x700"), (CGSize(width: 1_280, height: 800), "1280x800")] {
                try await snap(user, size: size, name: "a153-narrow-trade-\(suffix)")
                let bar = trade.replayTimelineBarView
                let rightGap = bar.bounds.width - bar.detailsButton.frame.maxX
                #expect(abs(rightGap - 12) <= 1.0, "Trade \(suffix) replay chevron gap=\(rightGap), frame=\(bar.detailsButton.frame) in \(bar.bounds)")
            }

            // Trade at 1000x700 with preview docked.
            user.window.setContentSize(CGSize(width: 1_000, height: 700))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            try await snap(user, size: CGSize(width: 1_000, height: 700), name: "a153-narrow-trade-1000x700-docked")
            let dockedBar = trade.replayTimelineBarView
            let dockedGap = dockedBar.bounds.width - dockedBar.detailsButton.frame.maxX
            #expect(abs(dockedGap - 12) <= 1.0, "Trade 1000x700 docked replay chevron gap=\(dockedGap), frame=\(dockedBar.detailsButton.frame) in \(dockedBar.bounds)")
            await user.press(.space)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            await user.settle()

            // Charts at 1000x700 and 1280x800.
            await user.press("3", .command)
            await user.settle()
            try await snap(user, size: CGSize(width: 1_000, height: 700), name: "a153-narrow-charts-1000x700")
            try await snap(user, size: CGSize(width: 1_280, height: 800), name: "a153-narrow-charts-1280x800")

            // Options at 1000x700 and 1280x800.
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await user.settle()
            let oc = trade.optionChainViewController
            await oc.ensureChainLoaded()
            _ = await oc.applyStrategyTemplate(.ironCondor)
            await user.settle()
            try await snap(user, size: CGSize(width: 1_000, height: 700), name: "a153-narrow-options-1000x700")
            try await snap(user, size: CGSize(width: 1_280, height: 800), name: "a153-narrow-options-1280x800")
        }

        // Chinese: Trade at 1000x700, 1280x800, and 1000x700 with preview docked.
        try await AppUser.opensKeel(width: 1_280, height: 800, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            let trade = user.controller.tradePageViewController

            for (size, suffix) in [(CGSize(width: 1_000, height: 700), "1000x700"), (CGSize(width: 1_280, height: 800), "1280x800")] {
                try await snap(user, size: size, name: "a153-narrow-trade-\(suffix)-zh")
                let bar = trade.replayTimelineBarView
                let rightGap = bar.bounds.width - bar.detailsButton.frame.maxX
                #expect(abs(rightGap - 12) <= 1.0, "zh Trade \(suffix) replay chevron gap=\(rightGap)")
            }

            user.window.setContentSize(CGSize(width: 1_000, height: 700))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            try await snap(user, size: CGSize(width: 1_000, height: 700), name: "a153-narrow-trade-1000x700-docked-zh")
            let dockedBar = trade.replayTimelineBarView
            let dockedGap = dockedBar.bounds.width - dockedBar.detailsButton.frame.maxX
            #expect(abs(dockedGap - 12) <= 1.0, "zh Trade 1000x700 docked replay chevron gap=\(dockedGap)")
        }
    }

    @Test("Point 7: Trade quote header yields company name before Range at 1280, 1440 and 1600 with 600 x 4,000 and 7-digit sizes")
    func tradeHeaderRangeYieldsCompanyNameFirst() async throws {
        let app = try await WholeWorkspace()
        let header = TradeQuoteHeaderView(store: app.store, theme: .default)

        func renderHeader(windowWidth: CGFloat, sizes: String) -> (shownFigures: [String], drawn: Set<DrawnText>) {
            let mainW = windowWidth - KeelMetrics.sidebarDefaultWidth - 28
            header.displayModel = TradeQuoteHeaderDisplayModel(
                symbol: "NVDA",
                name: "NVIDIA Corp",
                lastText: "184.35",
                changeText: "+5.96",
                changePercentText: "+3.34%",
                directionArrow: "\u{25B2}",
                tone: .positive,
                sessionTag: nil,
                extendedCloseComparisonLine: nil,
                lastTradeTimestampText: "",
                hasOrderBookQuote: true,
                bidAskText: "184.35 \u{00D7} 184.36",
                bidAskSizesText: sizes,
                dayRangeText: "180.33\u{2013}185.83",
                volumeText: "80.4M",
                isDelayed: false,
                isFrozen: false,
                frozenText: nil,
                isReadOnlyIndex: false,
                readOnlyIndexExplanation: nil,
                proxyETFSymbol: nil,
                isBuyEnabled: true,
                buyDisabledReason: nil,
                isSellEnabled: true,
                sellDisabledReason: nil,
                isOptionsEnabled: true,
                optionsDisabledReason: nil,
                isAlertEnabled: true,
                alertDisabledReason: nil,
                activeAlertCount: 1,
                activeAlertBadgeText: "1",
                activeAlertBadgeTooltip: nil
            )
            header.frame = CGRect(x: 0, y: 0, width: mainW, height: header.preferredHeight(forWidth: mainW))
            let drawn = drawnTexts(in: header)
            return (header.shownFigures, drawn)
        }

        let bidAsk = "184.35 \u{00D7} 184.36"
        let range = "180.33\u{2013}185.83"

        // 1440 with 600 x 4,000: company name gives way so BOTH Bid x Ask and Range stand whole.
        let r1440 = renderHeader(windowWidth: 1_440, sizes: "600 \u{00D7} 4,000")
        #expect(r1440.shownFigures.contains(bidAsk), "1440 missing Bid x Ask: \(r1440.shownFigures)")
        #expect(r1440.shownFigures.contains(range), "1440 missing Range: \(r1440.shownFigures)")
        #expect(findDrawn("600 \u{00D7} 4,000", in: r1440.drawn) != nil)

        // 1600 with 600 x 4,000 AND with 7-digit sizes: company name, Bid x Ask, and Range ALL stand whole.
        for sizes in ["600 \u{00D7} 4,000", "1,234,567 \u{00D7} 2,345,678"] {
            let r1600 = renderHeader(windowWidth: 1_600, sizes: sizes)
            #expect(r1600.shownFigures.contains(bidAsk), "1600 (\(sizes)) missing Bid x Ask")
            #expect(r1600.shownFigures.contains(range), "1600 (\(sizes)) missing Range")
            #expect(findDrawn("NVIDIA Corp", in: r1600.drawn) != nil, "1600 (\(sizes)) should keep company name")
            #expect(findDrawn(sizes, in: r1600.drawn) != nil, "1600 (\(sizes)) missing sizes")
        }

        // 1440 with 7-digit sizes: Bid x Ask + sizes stand whole without clipping.
        let r1440Seven = renderHeader(windowWidth: 1_440, sizes: "1,234,567 \u{00D7} 2,345,678")
        #expect(r1440Seven.shownFigures.contains(bidAsk))
        #expect(findDrawn("1,234,567 \u{00D7} 2,345,678", in: r1440Seven.drawn) != nil)

        // 1280 with 600 x 4,000 and 7-digit sizes: Bid x Ask stands whole on 1 row with zero cut-off.
        for sizes in ["600 \u{00D7} 4,000", "1,234,567 \u{00D7} 2,345,678"] {
            let r1280 = renderHeader(windowWidth: 1_280, sizes: sizes)
            #expect(r1280.shownFigures.contains(bidAsk), "1280 (\(sizes)) missing Bid x Ask")
            #expect(header.drawnEnd <= header.trailingControlsStartX)
        }
        await app.close()
    }
}
