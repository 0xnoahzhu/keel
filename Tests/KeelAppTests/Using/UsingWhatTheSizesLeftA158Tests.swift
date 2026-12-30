// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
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

@Suite("Using the app A158 — What the Joined Sizes Left Over (1-10)", .serialized)
@MainActor
struct UsingWhatTheSizesLeftA158Tests {
    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func recordDrawn(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop()
    }

    private func allViews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var found: [T] = []
        if let match = root as? T { found.append(match) }
        for child in root.subviews { found.append(contentsOf: allViews(of: type, in: child)) }
        return found
    }

    private func setWindowSize(_ user: AppUser, width: CGFloat, height: CGFloat) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func setDockedPeek(_ user: AppUser, open: Bool) async {
        if open {
            if !user.store.overlays.isPeekOpen {
                user.store.openPeek()
                _ = await user.waits { user.store.overlays.isPeekOpen }
            }
        } else if user.store.overlays.isPeekOpen {
            await user.press(.escape)
            _ = await user.waits { !user.store.overlays.isPeekOpen }
        }
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    private func assertNoOverlappingFrames(_ entries: [DrawnText], context: String) {
        let valid = entries.filter { !$0.frame.isEmpty && $0.frame.width > 1 && $0.frame.height > 1 }
        for i in valid.indices {
            for j in (i + 1)..<valid.count {
                let a = valid[i].frame.insetBy(dx: 0.5, dy: 0.5)
                let b = valid[j].frame.insetBy(dx: 0.5, dy: 0.5)
                if !a.isNull && !b.isNull && a.intersects(b) {
                    let inter = a.intersection(b)
                    #expect(
                        inter.width < 1.5 || inter.height < 1.5,
                        "\(context): '\(valid[i].text)' (\(valid[i].frame)) overlaps '\(valid[j].text)' (\(valid[j].frame))"
                    )
                }
            }
        }
    }

    // MARK: - Item 1: Bell filter bar uses KeelSegmentedControl (.small)

    @Test("Item 1: Bell filter bar is KeelSegmentedControl (.small, 24 pt, 12 pt text, gliding lens, keys, VoiceOver, EN & ZH, no relayout)")
    func bellFilterBarUsesSharedSegmentedControl() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))

            let body = user.controller.bellPopoverController.bodyView
            let filterView: NSView = body.filterBar
            let seg = try #require(filterView as? KeelSegmentedControl, "Bell filterBar must be KeelSegmentedControl, got \(type(of: filterView))")
            #expect(seg.controlSize == .small)
            #expect(abs(seg.frame.height - 24) <= 0.5)
            #expect(seg.titleSize == 12)
            #expect(seg.segments.map(\.title) == ["All", "Unread", "Trading", "Connection"])

            // Reserved widths: switching selection must not shift any piece or relayout glassBar.
            let framesAll = seg.pieceRects()
            #expect(framesAll.count == 4)
            seg.glassBar.resetActivityCounters()
            seg.selectSegment(id: NotificationPopoverFilter.unread.rawValue)
            await user.settle()
            #expect(seg.pieceRects() == framesAll, "Segments shifted on selection change")
            #expect(seg.glassBar.layoutCount == 0, "glassBar should not relayout when items did not change")

            // Arrow keys move through the filters when focused.
            user.window.makeFirstResponder(seg)
            await user.press(.right)
            await user.settle()
            #expect(seg.selectedId == NotificationPopoverFilter.trading.rawValue)
            await user.press(.left)
            await user.settle()
            #expect(seg.selectedId == NotificationPopoverFilter.unread.rawValue)

            // VoiceOver radio group children carry localized titles in both EN and ZH.
            let enChildren = (seg.accessibilityChildren() as? [NSAccessibilityElement]) ?? []
            #expect(enChildren.map { $0.accessibilityLabel() ?? "" } == ["All", "Unread", "Trading", "Connection"])

            try await user.store.setLanguage(.simplifiedChinese)
            await user.settle()
            let zhChildren = (seg.accessibilityChildren() as? [NSAccessibilityElement]) ?? []
            #expect(zhChildren.count == 4)
            let zhLoc = Localizer(language: .simplifiedChinese)
            #expect(zhChildren.map { $0.accessibilityLabel() ?? "" } == [
                zhLoc.string("notifications.category.all"),
                zhLoc.string("notifications.category.unread"),
                zhLoc.string("notifications.filter.trading"),
                zhLoc.string("notifications.category.conn")
            ])
        }
    }

    // MARK: - Item 2: Preview choice ground uses theme.choiceGround and does not double up when plain

    @Test("Item 2: PeekHeaderAndTabsView tabBarBody and rangeBarBody use theme.choiceGround and never double up when plain")
    func previewChoiceGroundAndPlainFill() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            try await user.store.setTheme(.light)
            await user.settle()

            user.store.openPeek()
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()

            let header = user.controller.peekContainerController.headerAndTabsView
            let lightChoiceGround = KeelTheme.default.onChoiceSurface.choiceGround
            let lightGlassBar = KeelTheme.default.glassBar

            // In light mode, both tabBarBody and rangeBarBody must use choiceGround (matching New Alert), not glassBar.
            let tabTint = try #require(header.tabBarBody.tint)
            let rangeTint = try #require(header.rangeBarBody.tint)
            let lightAppearance = NSAppearance(named: .aqua)
            var tabRGB = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), a: CGFloat(0))
            var rangeRGB = tabRGB
            var choiceRGB = tabRGB
            var barRGB = tabRGB
            lightAppearance?.performAsCurrentDrawingAppearance {
                tabTint.usingColorSpace(.sRGB)?.getRed(&tabRGB.r, green: &tabRGB.g, blue: &tabRGB.b, alpha: &tabRGB.a)
                rangeTint.usingColorSpace(.sRGB)?.getRed(&rangeRGB.r, green: &rangeRGB.g, blue: &rangeRGB.b, alpha: &rangeRGB.a)
                lightChoiceGround.usingColorSpace(.sRGB)?.getRed(&choiceRGB.r, green: &choiceRGB.g, blue: &choiceRGB.b, alpha: &choiceRGB.a)
                lightGlassBar.usingColorSpace(.sRGB)?.getRed(&barRGB.r, green: &barRGB.g, blue: &barRGB.b, alpha: &barRGB.a)
            }
            #expect(abs(tabRGB.a - choiceRGB.a) < 0.005, "tabBarBody tint alpha \(tabRGB.a) expected choiceGround \(choiceRGB.a) (glassBar is \(barRGB.a))")
            #expect(abs(rangeRGB.a - choiceRGB.a) < 0.005, "rangeBarBody tint alpha \(rangeRGB.a) expected choiceGround \(choiceRGB.a)")

            // When plain (Reduce Transparency & Increase Contrast), tint must not paint on top of plainFill (no doubling up).
            for plainTheme in [KeelTheme(reduceTransparency: true), KeelTheme(increaseContrast: true)] {
                header.theme = plainTheme
                #expect(!header.tabBarBody.tintsPlainFill, "tabBarBody must not tint over plainFill when plain")
                #expect(!header.rangeBarBody.tintsPlainFill, "rangeBarBody must not tint over plainFill when plain")
            }
        }
    }

    // MARK: - Item 3: KeelSegmentedControl weight 600 chosen vs 400 others across Order window, Portfolio, Charts, Replay, Settings

    @Test("Item 3: Chosen segment is weight 600 and others 400 in Order window, Portfolio, Charts, Replay bar, and Settings")
    func chosenSegmentWeightAcrossApp() async throws {
        func verifySegmentWeights(_ seg: KeelSegmentedControl, label: String) throws {
            guard seg.segments.count >= 2, let selId = seg.selectedId,
                  let chosen = seg.segments.first(where: { $0.id == selId }),
                  let other = seg.segments.first(where: { $0.id != selId && !$0.title.isEmpty }),
                  !chosen.title.isEmpty else { return }
            let fontSize = seg.titleSize ?? seg.controlSize.fontSize
            let regFont = KeelTypography.systemFont(ofSize: fontSize, weight: .regular)
            let semiFont = KeelTypography.systemFont(ofSize: fontSize, weight: .semibold)
            let drawn = recordDrawn(in: seg)

            let chosenSemi = (chosen.title as NSString).size(withAttributes: [.font: semiFont]).width
            let chosenReg = (chosen.title as NSString).size(withAttributes: [.font: regFont]).width
            if abs(chosenSemi - chosenReg) >= 0.4, let d = drawn.first(where: { $0.text == chosen.title }) {
                #expect(
                    abs(d.neededSize.width - chosenSemi) < abs(d.neededSize.width - chosenReg),
                    "\(label) chosen '\(chosen.title)': width \(d.neededSize.width) expected 600 (~\(chosenSemi)) not 400 (~\(chosenReg))"
                )
            }
            let otherSemi = (other.title as NSString).size(withAttributes: [.font: semiFont]).width
            let otherReg = (other.title as NSString).size(withAttributes: [.font: regFont]).width
            if abs(otherSemi - otherReg) >= 0.4, let d = drawn.first(where: { $0.text == other.title }) {
                #expect(
                    abs(d.neededSize.width - otherReg) < abs(d.neededSize.width - otherSemi),
                    "\(label) unselected '\(other.title)': width \(d.neededSize.width) expected 400 (~\(otherReg)) not 600 (~\(otherSemi))"
                )
            }
        }

        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false

            // 1. Portfolio (All | Stocks | Options)
            let pfSegs = allViews(of: KeelSegmentedControl.self, in: user.controller.portfolioPageViewController.view)
                .filter { !$0.isHiddenOrHasHiddenAncestor }
            #expect(!pfSegs.isEmpty)
            for (i, seg) in pfSegs.enumerated() { try verifySegmentWeights(seg, label: "Portfolio[\(i)]") }

            // 2. Trade replay bar (1x | 10x | 60x)
            await user.press("2", .command)
            await user.settle()
            _ = user.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
            await user.settle()
            let replaySeg = user.controller.tradePageViewController.replayTimelineBarView.speedSegments
            try verifySegmentWeights(replaySeg, label: "ReplaySpeed")
            _ = user.store.returnToLive()
            await user.settle()

            // 3. Order window (Buy, Shares, DAY)
            user.store.openOrderTicket(symbol: "NVDA", side: .buy)
            #expect(await user.waits { user.store.activeOrderDraft != nil })
            await user.settle()
            let orderSegs = allViews(of: KeelSegmentedControl.self, in: user.controller.orderWindowSheetController.view)
                .filter { !$0.isHiddenOrHasHiddenAncestor }
            #expect(orderSegs.count >= 3)
            for (i, seg) in orderSegs.enumerated() { try verifySegmentWeights(seg, label: "OrderWindow[\(i)]") }
            await user.press(.escape)
            await user.settle()

            // 4. Charts (1m | 5m | 15m | 1h | 1D)
            await user.press("3", .command)
            await user.settle()
            try verifySegmentWeights(user.controller.chartsPageViewController.intervalSegments, label: "ChartsIntervals")

            // 5. Settings
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            if let content = settingsWin.contentView {
                let settingSegs = allViews(of: KeelSegmentedControl.self, in: content).filter { !$0.isHiddenOrHasHiddenAncestor }
                #expect(!settingSegs.isEmpty)
                for (i, seg) in settingSegs.enumerated() { try verifySegmentWeights(seg, label: "Settings[\(i)]") }
            }
        }
    }

    // MARK: - Item 4: "Action" in Notifications list and Bell popover never cut in half

    @Test("Item 4: Notifications list and Bell popover draw Action whole or not at all across sizes, docked/undocked, EN & ZH, and long times")
    func notificationsActionNeverCut() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let loc = Localizer(choice: language)
            let actionWord = loc.string("notifications.action")

            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false

                // Add an extra Action row from yesterday at 11:45 PM to test long time ("Yesterday 11:45 PM").
                let yesterdayLate = BarGenerator.easternTimestamp(dayOffset: -1, minuteET: 1_425)
                let longTimeItem = NotificationItem(
                    id: "a158-long-time-action",
                    timestamp: yesterdayLate,
                    kind: .optionRisk,
                    symbol: "TSLA",
                    title: "TSLA Dec 18 340 P is 2.0% out of the money",
                    body: "Short 2 \u{00B7} 2.0% out of the money.",
                    lead: "Check assignment risk before close.",
                    actionGuidance: "",
                    destination: "chart",
                    actionLabel: "Open TSLA chart",
                    facts: [],
                    needsAction: true,
                    isUnread: true
                )
                try await user.store.notificationStore.append(longTimeItem, of: .everyone, asOf: user.clock.now)
                await user.store.refreshNotificationsAndUndoState()
                await user.store.navigate(to: .notifications)
                await user.settle()

                let page = user.controller.notificationsPageViewController.pageView
                for isDocked in [false, true] {
                    await setDockedPeek(user, open: isDocked)
                    for (w, h) in [(CGFloat(1000), CGFloat(700)), (1280, 800), (1440, 900)] {
                        await setWindowSize(user, width: w, height: h)
                        let rows = allViews(of: NotificationRowView.self, in: page.list).filter { $0.row.needsAction }
                        #expect(!rows.isEmpty, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): expected Action rows")

                        for rowView in rows {
                            let drawn = recordDrawn(in: rowView)
                            let timeText = rowView.row.timeText
                            let secondLineEntries = drawn.filter {
                                $0.text == actionWord || $0.text == rowView.row.kindText || $0.text == timeText
                            }
                            for entry in secondLineEntries {
                                #expect(
                                    !entry.isCutOff,
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) row=\(rowView.row.id): '\(entry.text)' cut off (needed \(entry.neededSize.width) > avail \(entry.availableSize.width))"
                                )
                            }
                            // Compare only entries drawn in rowView's own coordinate system (exclude timeLink subview local frame).
                            let ownEntries = drawn.filter { $0.text != timeText }
                            assertNoOverlappingFrames(Array(ownEntries), context: "NotifPage \(language) docked=\(isDocked) \(Int(w))x\(Int(h)) row=\(rowView.row.id)")
                            // Whenever kind gives way in a narrow list, Action stays if there is room for Action after timeLink.
                            let actionDrawn = drawn.contains { $0.text == actionWord }
                            let kindDrawn = drawn.contains { $0.text == rowView.row.kindText }
                            if kindDrawn {
                                #expect(actionDrawn, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): kind shown while Action omitted")
                            }
                        }
                    }
                }

                // Also check Bell popover rows in both languages (same NotificationRowView).
                await setDockedPeek(user, open: false)
                await setWindowSize(user, width: 1000, height: 700)
                let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
                try await user.click(.at(bell.midX, bell.midY))
                #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
                let popRows = allViews(of: NotificationRowView.self, in: user.controller.bellPopoverController.bodyView.list)
                    .filter { $0.row.needsAction }
                #expect(!popRows.isEmpty)
                for rowView in popRows {
                    let drawn = recordDrawn(in: rowView)
                    let timeText = rowView.row.timeText
                    for entry in drawn where entry.text == actionWord || entry.text == rowView.row.kindText || entry.text == timeText {
                        #expect(!entry.isCutOff, "Bell \(language) row=\(rowView.row.id): '\(entry.text)' cut off")
                    }
                    let ownEntries = drawn.filter { $0.text != timeText }
                    assertNoOverlappingFrames(Array(ownEntries), context: "Bell \(language) row=\(rowView.row.id)")
                }
            }
        }
    }

    // MARK: - Item 5: Charts with lens on, tile AMD in Chinese & English

    @Test("Item 5: Charts with lens on, tile AMD never cuts order tag across sizes, docked/undocked, EN & ZH")
    func chartsLensOrderTagNeverCut() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.press("3", .command)
                await user.settle()

                // Pick Semis set (NVDA, AMD, AVGO, TSM) and turn Lens on focusing NVDA so AMD is in the narrow right column.
                user.store.selectChartsGridSet(id: "semis")
                await user.settle()
                if !user.store.chartsGridState.isLensEnabled {
                    _ = await user.store.toggleChartsLens()
                }
                await user.settle()
                user.controller.chartsPageViewController.gridView.layoutSubtreeIfNeeded()
                user.controller.chartsPageViewController.gridView.pointerMoved(to: CGPoint(x: 200, y: 200))
                user.store.hoverChartsLensTile(at: 0)
                await user.settle()

                for isDocked in [false, true] {
                    await setDockedPeek(user, open: isDocked)
                    for (w, h) in [(CGFloat(1000), CGFloat(700)), (1280, 800), (1440, 900)] {
                        await setWindowSize(user, width: w, height: h)
                        let tiles = user.controller.chartsPageViewController.gridView.tileViews
                            .compactMap { tile -> (String, ChartCanvasView)? in
                                guard !tile.isHiddenOrHasHiddenAncestor, let c = tile.canvas, c.bounds.width > 40, c.bounds.height > 40 else { return nil }
                                return (tile.content.tile.symbol, c)
                            }
                        #expect(!tiles.isEmpty)

                        for (sym, chart) in tiles {
                            let drawn = recordDrawn(in: chart)
                            let lineTags = chart.placedTags.filter { $0.category == .plotLineTag && !$0.text.isEmpty }
                            for tag in lineTags {
                                #expect(!tag.text.contains("\u{2026}"), "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) \(sym): ellipsis in '\(tag.text)'")
                                if let entry = drawn.first(where: { $0.text == tag.text }) {
                                    #expect(
                                        !entry.isCutOff,
                                        "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) \(sym): tag '\(tag.text)' cut off (needed \(entry.neededSize.width) > avail \(entry.availableSize.width))"
                                    )
                                }
                            }
                            if sym == "AMD", let orderLine = chart.model.lines.first(where: { $0.id.hasPrefix("o:") }) {
                                if let tag = lineTags.first(where: { $0.lineId == orderLine.id }) {
                                    #expect(tag.text.contains("134.00"), "\(language) AMD order tag lost price: '\(tag.text)'")
                                    let tip = chart.toolTipText(at: CGPoint(x: tag.frame.midX, y: tag.frame.midY)) ?? ""
                                    #expect(tip.contains(orderLine.label), "\(language) AMD tooltip '\(tip)' missing full '\(orderLine.label)'")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Item 6: Chinese option expiries show days on all non-earnings chips, equal widths

    @Test("Item 6: OptionExpiryStripView shows days on later Chinese expiries, equal chip widths, no cut text, EN unchanged")
    func optionExpiryStripShowsDaysInChineseAndEnglish() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                let page = user.controller.tradePageViewController.optionChainViewController
                #expect(await user.waits { page.viewModel.phase == .chain })
                await user.settle()

                for isDocked in [false, true] {
                    await setDockedPeek(user, open: isDocked)
                    for (w, h) in [(CGFloat(1000), CGFloat(700)), (1280, 800), (1440, 900)] {
                        await setWindowSize(user, width: w, height: h)
                        let strip = page.expiryStripView
                        let drawn = recordDrawn(in: strip)

                        for entry in drawn {
                            #expect(
                                !entry.isCutOff,
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): expiry strip text '\(entry.text)' cut off (needed \(entry.neededSize.width) > avail \(entry.availableSize.width))"
                            )
                        }
                        assertNoOverlappingFrames(Array(drawn), context: "ExpiryStrip \(language) docked=\(isDocked) \(Int(w))x\(Int(h))")

                        let visibleChips = strip.strip.chips.compactMap { chip -> (OptionExpiryChip, CGRect)? in
                            guard let frame = strip.chipFrame(forExpiryId: chip.id) else { return nil }
                            return (chip, frame)
                        }
                        #expect(!visibleChips.isEmpty)

                        // All visible chips stay equally wide.
                        let widths = visibleChips.map(\.1.width)
                        let minW = widths.min() ?? 0
                        let maxW = widths.max() ?? 0
                        #expect(maxW - minW <= 1.0, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): unequal chip widths \(widths)")

                        // Every visible chip without an earnings badge draws its daysText when the strip is in full mode (A158);
                        // in A159 narrow two-chip mode (`!showsDays`), date and move stay whole and days stand in the line below.
                        if strip.strip.showsDays {
                            for (chip, _) in visibleChips where !chip.hasEarnings {
                                #expect(
                                    drawn.contains { $0.text == chip.daysText },
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): chip '\(chip.title)' missing daysText '\(chip.daysText)' in \(drawn.map(\.text))"
                                )
                            }
                        } else {
                            #expect(visibleChips.count == 2, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): compact mode expected 2 chips")
                            for (chip, _) in visibleChips {
                                #expect(drawn.contains { $0.text == chip.title })
                                #expect(drawn.contains { $0.text == chip.moveText })
                            }
                        }

                        // English at 1440 undocked stays 140 wide with all 5 chips.
                        if language == .english && !isDocked && w == 1440 {
                            #expect(visibleChips.count == 5)
                            #expect(abs(minW - 140) <= 0.5, "English 1440 chip width changed from 140 to \(minW)")
                        }

                        // If fewer chips are visible than total expirations, paging arrows must reach the rest.
                        if visibleChips.count < page.viewModel.environment.expirations.count {
                            #expect(strip.strip.canGoOn || strip.strip.canGoBack, "\(language) \(Int(w))x\(Int(h)): hidden expiries unreachable without arrows")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Item 7 (Real window): Chinese price alert in Notifications & Peek has no 'at'

    @Test("Item 7: Price alert in Notifications reader and Peek preview in Chinese has no English 'at'")
    func priceAlertInChineseWindowHasNoAt() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            await user.store.navigate(to: .notifications)
            let notifModel = user.controller.alertsCoordinator.notifications
            notifModel.chooseCategory(.all)
            await notifModel.select("n3")
            await user.settle()

            let readerDrawn = recordDrawn(in: user.controller.notificationsPageViewController.pageView.reader)
            let hasPrice = readerDrawn.contains(where: { $0.text.contains("183.04") })
            #expect(hasPrice, "Expected NVDA price alert n3 in reader, saw \(readerDrawn.map(\.text))")
            let badReader = readerDrawn.filter { $0.text.contains(" at ") }
            #expect(badReader.isEmpty, "Chinese Notifications reader kept ' at ': \(badReader.map(\.text))")

            user.store.openPeek()
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            user.store.selectPeekTab(.details)
            await user.settle()
            let peekDrawn = recordDrawn(in: user.controller.peekContainerController.view)
            let badPeek = peekDrawn.filter { $0.text.contains(" at ") }
            #expect(badPeek.isEmpty, "Chinese Peek Details kept ' at ': \(badPeek.map(\.text))")
        }
    }

    // MARK: - Item 8: Portfolio beside docked preview (1440 wide) — Excess liquidity cushion bar clearance

    @Test("Item 8: Portfolio beside docked preview at 1440 gives Excess liquidity meter wide-window clearance without losing whole table rows")
    func portfolioDockedExcessLiquidityClearance() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let pf = user.controller.portfolioPageViewController
            let summary = pf.accountSummaryView

            // Measure wide window clearance from Excess liquidity baseline to meter top.
            let wideBaseline = try #require(summary.tileFigureBaselines[.excessLiquidity])
            let wideMeter = try #require(summary.tileSubLineFrames[.excessLiquidity])
            let wideGap = wideMeter.minY - wideBaseline
            #expect(wideGap >= 7.0, "Expected wide window baseline-to-meter gap >= 7, got \(wideGap)")

            // Now dock the preview at 1440 x 900.
            await setDockedPeek(user, open: true)
            let dockedBaseline = try #require(summary.tileFigureBaselines[.excessLiquidity])
            let dockedMeter = try #require(summary.tileSubLineFrames[.excessLiquidity])
            let dockedGap = dockedMeter.minY - dockedBaseline
            #expect(
                dockedGap >= wideGap - 0.5,
                "Docked Excess liquidity baseline-to-meter gap \(dockedGap) is tighter than wide window \(wideGap) (comma touches bar)"
            )

            // All 8 canonical positions remain visible whole in the table below at 1440 x 900 docked.
            let table = pf.tableView.activeNSTableView
            let visibleRect = table.visibleRect
            let wholeVisibleRows = (0..<table.numberOfRows).filter { idx in
                let r = table.rect(ofRow: idx)
                return r.minY >= visibleRect.minY - 0.5 && r.maxY <= visibleRect.maxY + 0.5
            }
            #expect(wholeVisibleRows.count == 8, "Expected all 8 positions visible whole beside docked preview at 1440x900, got \(wholeVisibleRows.count)")
        }
    }

    // MARK: - Item 9: Trade 1000x700 docked Chinese — Order book footer notes drop whole from the back at every drag height

    @Test("Item 9: Trade order book notes drop whole from the back and never cut at any drag height across sizes, docked/undocked, EN & ZH")
    func tradeOrderBookNotesNeverCutAcrossHeights() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1000, height: 700, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.press("2", .command)
                await user.settle()
                let trade = user.controller.tradePageViewController

                for isDocked in [true, false] {
                    await setDockedPeek(user, open: isDocked)
                    for (w, h) in [(CGFloat(1000), CGFloat(700)), (1280, 800), (1440, 900)] {
                        await setWindowSize(user, width: w, height: h)
                        let range = trade.detailHeightRange(for: trade.view.bounds.size)
                        let low = Int(range.lowerBound.rounded())
                        let high = Int(range.upperBound.rounded())
                        var heights = Array(stride(from: low, through: high, by: 6))
                        heights.append(high)
                        heights.append(min(high, max(low, KeelStore.defaultTradeDetailHeight)))
                        heights = Array(Set(heights)).sorted()

                        for detailH in heights {
                            user.store.setTradeDetailHeight(detailH)
                            trade.view.layoutSubtreeIfNeeded()
                            await user.settle()

                            let bookPane = trade.detailViewController.bookAndTapeView.bookPane
                            guard bookPane.bounds.width > 10, bookPane.bounds.height > 10 else { continue }
                            let drawn = recordDrawn(in: bookPane)

                            // Every footer placement must stay strictly inside bookPane.bounds and be drawn whole (not cut off).
                            let footers = bookPane.footerPlacements
                            for placed in footers {
                                #expect(
                                    placed.frame.maxY <= bookPane.bounds.height + 0.5,
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) detailH=\(detailH): footer '\(placed.line.text)' extends past bounds \(placed.frame.maxY) > \(bookPane.bounds.height)"
                                )
                                if let entry = drawn.first(where: { $0.text == placed.line.text }) {
                                    #expect(
                                        !entry.isCutOff,
                                        "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) detailH=\(detailH): footer '\(entry.text)' cut off (needed \(entry.neededSize) > avail \(entry.availableSize))"
                                    )
                                }
                            }
                            assertNoOverlappingFrames(Array(drawn), context: "Book \(language) docked=\(isDocked) \(Int(w))x\(Int(h)) detailH=\(detailH)")

                            // Footers must be a prefix of vm.footerLines (give way strictly from the back).
                            if let allLines = bookPane.viewModel?.footerLines {
                                #expect(footers.map(\.line.text) == Array(allLines.prefix(footers.count)).map(\.text))
                            }
                        }
                    }
                }
            }
        }

        // Direct OrderBookPaneView sweep with 3 Chinese footer lines (short, wrapped 2-3 line SMART book, short depth line)
        // across every height 80...260 to prove wrapped notes never clip and always drop strictly from the back.
        let zhLoc = Localizer(language: .simplifiedChinese)
        let book = OrderBookPaneView(localizer: zhLoc, theme: .default)
        let venues = zhLoc.format("tradeDetail.venuesAtBidAsk", "NASDAQ", "NYSE") + zhLoc.format("tradeDetail.venuesLastSuffix", "EDGX")
        let smart = zhLoc.format("tradeDetail.smartBookFrom", zhLoc.list(["IEX", "MEMX", "NYSE", "NASDAQ", "ARCA", "BATS", "EDGX"]))
        let budget = zhLoc.format("tradeDetail.depthLinesShared", 1, 3)
        let bidRow = TradeOrderBookRowViewModel(
            id: "b0", side: .bid, price: 184.35, priceText: "184.35", size: 600, sizeText: "600",
            cumulativeSize: 600, barWidthPercent: 100, venueCode: "NASDAQ", venueName: "NASDAQ",
            isFlashing: false, isInteractive: true, tooltip: ""
        )
        let askRow = TradeOrderBookRowViewModel(
            id: "a0", side: .ask, price: 184.36, priceText: "184.36", size: 4000, sizeText: "4,000",
            cumulativeSize: 4000, barWidthPercent: 100, venueCode: "NYSE", venueName: "NYSE",
            isFlashing: false, isInteractive: true, tooltip: ""
        )
        let vm = TradeOrderBookViewModel(
            isSideBySideWideLayout: true,
            isFullDepthSubscribed: true,
            isDelayed: false,
            isUnavailable: false,
            unavailableMessage: nil,
            bannerNotes: [],
            asksTop: [askRow, askRow, askRow, askRow],
            bids: [bidRow, bidRow, bidRow, bidRow],
            spreadText: zhLoc.format("tradeDetail.spreadLine", "0.01", "0.005"),
            footerLines: [
                .init(id: "venues", text: venues, tooltip: ""),
                .init(id: "source", text: smart, tooltip: ""),
                .init(id: "budget", text: budget, tooltip: "")
            ]
        )
        book.viewModel = vm
        for w in [CGFloat(260), 340, 390, 410] {
            for h in stride(from: CGFloat(80), through: 250, by: 4) {
                book.frame = CGRect(x: 0, y: 0, width: w, height: h)
                let drawn = recordDrawn(in: book)
                let placements = book.footerPlacements
                let expectedPrefix = Array(vm.footerLines.prefix(placements.count)).map(\.text)
                #expect(placements.map(\.line.text) == expectedPrefix, "zh \(Int(w))x\(Int(h)): footers dropped out of order")
                for placed in placements {
                    #expect(
                        placed.frame.maxY <= h,
                        "zh \(Int(w))x\(Int(h)): footer '\(placed.line.text)' maxY \(placed.frame.maxY) > height \(h)"
                    )
                    if let entry = drawn.first(where: { $0.text == placed.line.text }) {
                        #expect(
                            !entry.isCutOff && entry.neededSize.height <= entry.availableSize.height + 0.5,
                            "zh \(Int(w))x\(Int(h)): footer '\(entry.text)' clipped (needed \(entry.neededSize) > avail \(entry.availableSize))"
                        )
                    }
                }
            }
        }
    }

    // MARK: - Item 10 (Real window): Replaying Dec 30, 2025 in Chinese & English names Tuesday in the toolbar

    @Test("Item 10: Replaying Dec 30, 2025 through the real window names Tuesday in Chinese and English")
    func replayLastYearNamesTuesdayInWindow() async throws {
        // Hand-written weekdays: Dec 30, 2025 was Tuesday (Chinese: \u{5468}\u{4E8C}, NEVER Wednesday \u{5468}\u{4E09}).
        for (language, expected, forbidden) in [
            (AppLanguageChoice.simplifiedChinese, "\u{5468}\u{4E8C}", "\u{5468}\u{4E09}"),
            (AppLanguageChoice.english, "Tue", "Wed")
        ] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.press("2", .command)
                await user.settle()

                let dec30 = TradeDate(year: 2025, month: 12, day: 30)
                let offset = dec30.calendarDays(from: user.store.replayEngine.liveTradeDate)
                #expect(user.store.enterReplay(dayOffset: offset, relativeMinuteET: 850))
                await user.settle()

                let toolbarDrawn = recordDrawn(in: user.controller.toolbarController.toolbarView)
                let subtitle = user.store.toolbarStatus.subtitleText
                #expect(subtitle.contains(expected), "\(language): toolbar subtitle '\(subtitle)' expected '\(expected)'")
                #expect(!subtitle.contains(forbidden), "\(language): toolbar subtitle '\(subtitle)' contains wrong weekday '\(forbidden)'")
                #expect(
                    toolbarDrawn.contains { $0.text.contains(expected) && !$0.isCutOff },
                    "\(language): drawn toolbar missing uncut '\(expected)' in \(toolbarDrawn.map(\.text))"
                )
            }
        }
    }

    // MARK: - Second Round R1: Option expiry strip chip padding >= 7, gaps >= 4 (EN) / >= 5 (ZH), selection stays visible, arrow state

    @Test("R1: OptionExpiryStripView keeps >= 7 pt chip edge padding and >= 4 pt (EN) / >= 5 pt (ZH) internal gaps, keeps selection in view, and disables later arrow at end")
    func optionExpiryStripR1SpacingPagingAndSelection() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let minGap: CGFloat = 5.0
            let minEdge: CGFloat = 7.0

            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                let page = user.controller.tradePageViewController.optionChainViewController
                #expect(await user.waits { page.viewModel.phase == .chain })
                await user.settle()

                for isDocked in [false, true] {
                    await setDockedPeek(user, open: isDocked)
                    for (w, h) in [(CGFloat(1000), CGFloat(700)), (1280, 800), (1440, 900)] {
                        await setWindowSize(user, width: w, height: h)
                        let strip = page.expiryStripView
                        let drawn = recordDrawn(in: strip)

                        let visibleChips = strip.strip.chips.compactMap { chip -> (OptionExpiryChip, CGRect)? in
                            guard let frame = strip.chipFrame(forExpiryId: chip.id) else { return nil }
                            return (chip, frame)
                        }
                        #expect(!visibleChips.isEmpty, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): no visible chips")
                        #expect(visibleChips.count == strip.strip.chips.count, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): strip clipped chips")

                        // Selected expiry must always be visible after width / preview change.
                        if let selectedId = page.viewModel.expiryId {
                            let selectedVisible = visibleChips.contains { $0.0.id == selectedId }
                            #expect(selectedVisible, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): selected expiry \(selectedId) out of view")
                        }

                        // All visible chips stay equally wide.
                        let widths = visibleChips.map(\.1.width)
                        let minW = widths.min() ?? 0
                        let maxW = widths.max() ?? 0
                        #expect(maxW - minW <= 1.0, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): unequal chip widths \(widths)")

                        // English at 1440 undocked stays 5 chips of 140 beside the 28-pt arrows (A158, A159).
                        if language == .english && !isDocked && w == 1440 {
                            #expect(visibleChips.count == 5, "EN 1440 undocked expected 5 chips, got \(visibleChips.count)")
                            let leadInset = CGFloat(OptionExpiryStripMetrics.leadingChipInset(arrowSize: strip.strip.arrowSize))
                            for (idx, (_, frame)) in visibleChips.enumerated() {
                                let expectedX = leadInset + CGFloat(idx) * 140
                                #expect(abs(frame.width - 140) <= 0.5, "EN 1440 chip[\(idx)] width \(frame.width) != 140")
                                #expect(abs(frame.minX - expectedX) <= 0.5, "EN 1440 chip[\(idx)] x \(frame.minX) != \(expectedX)")
                            }
                        }

                        // Later arrow visual circle stands at right edge (same relation to capsule) and matches canGoOn.
                        if !strip.nextButton.isHidden {
                            let nextVisual = strip.nextArrowVisualFrame
                            let expectedNextX = strip.bounds.width - CGFloat(OptionExpiryStripMetrics.edgePadding) - nextVisual.width
                            #expect(abs(nextVisual.minX - expectedNextX) <= 0.5, "\(language) nextButton x shifted")
                            #expect(nextVisual.minX >= strip.bar.frame.maxX + 5.0, "\(language) nextButton overlaps capsule")
                            #expect(strip.nextButton.isEnabled == strip.strip.canGoOn)
                        }

                        for (chip, frame) in visibleChips where !chip.hasEarnings {
                            let inside = drawn.filter {
                                frame.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                            }
                            let titleEntry = try #require(
                                inside.first { $0.text == chip.title },
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): missing title '\(chip.title)' in chip"
                            )
                            let moveEntry = try #require(
                                inside.first { $0.text == chip.moveText },
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): missing move '\(chip.moveText)' in chip '\(chip.title)'"
                            )

                            #expect(!titleEntry.isCutOff && !moveEntry.isCutOff)

                            let leftPad = titleEntry.frame.minX - frame.minX
                            let rightPad = frame.maxX - moveEntry.frame.maxX
                            #expect(
                                leftPad >= minEdge - 0.1,
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) '\(chip.title)': left pad \(leftPad) < \(minEdge)"
                            )
                            #expect(
                                rightPad >= minEdge - 0.1,
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) '\(chip.title)': right pad \(rightPad) < \(minEdge)"
                            )

                            if strip.strip.showsDays {
                                let daysEntry = try #require(
                                    inside.first { $0.text == chip.daysText },
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)): missing days '\(chip.daysText)' in chip '\(chip.title)'"
                                )
                                #expect(!daysEntry.isCutOff)
                                let dateToDays = daysEntry.frame.minX - titleEntry.frame.maxX
                                let daysToMoveFrame = moveEntry.frame.minX - daysEntry.frame.maxX
                                let daysToMoveGlyph = moveEntry.frame.minX - (daysEntry.frame.minX + daysEntry.neededSize.width)

                                #expect(
                                    dateToDays >= minGap - 0.1,
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) '\(chip.title)': date-to-days gap \(dateToDays) < \(minGap)"
                                )
                                #expect(
                                    daysToMoveFrame >= minGap - 0.1 && daysToMoveGlyph >= minGap - 0.1,
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) '\(chip.title)': days-to-move gap frame=\(daysToMoveFrame) glyph=\(daysToMoveGlyph) < \(minGap)"
                                )
                            } else {
                                let titleToMove = moveEntry.frame.minX - titleEntry.frame.maxX
                                #expect(
                                    titleToMove >= minGap - 0.1,
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) '\(chip.title)': title-to-move gap \(titleToMove) < \(minGap)"
                                )
                            }
                        }
                    }
                }

                // Page all the way to the last expiry: last expiry becomes visible and later arrow is disabled.
                await setDockedPeek(user, open: false)
                await setWindowSize(user, width: 1440, height: 900)
                let strip = page.expiryStripView
                let lastExpiryId = try #require(page.viewModel.environment.expirations.last?.id)
                for _ in 0..<20 where strip.nextButton.isEnabled {
                    strip.nextButton.trigger()
                    await user.settle()
                }
                let showsLast = strip.strip.chips.contains { $0.id == lastExpiryId }
                #expect(showsLast, "\(language): paging did not reach last expiry \(lastExpiryId)")
                #expect(strip.chipFrame(forExpiryId: lastExpiryId) != nil, "\(language): last expiry chip frame missing")
                #expect(!strip.strip.canGoOn && !strip.nextButton.isEnabled, "\(language): later arrow must be disabled when last expiry is shown")
                if !strip.nextButton.isHidden {
                    let expectedNextX = strip.bounds.width - 12 - strip.nextButton.frame.width
                    #expect(abs(strip.nextButton.frame.minX - expectedNextX) <= 0.5)
                }
            }
        }

        // Switching language with the 5th expiry selected at 1440 undocked keeps the selected expiry in view.
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { page.viewModel.phase == .chain })
            await user.settle()

            let fifthId = page.viewModel.environment.expirations[4].id
            _ = await page.selectExpiry(fifthId)
            await user.settle()
            #expect(page.expiryStripView.chipFrame(forExpiryId: fifthId) != nil)

            try await user.store.setLanguage(.simplifiedChinese)
            await user.settle()
            let zhSelectedVisible = page.expiryStripView.strip.chips.contains { $0.id == fifthId && $0.isSelected }
            #expect(zhSelectedVisible, "Switching EN->ZH hid selected 5th expiry \(fifthId)")
            #expect(page.expiryStripView.chipFrame(forExpiryId: fifthId) != nil, "Selected 5th expiry missing chipFrame in ZH")
        }
    }

    // MARK: - Second Round R2: Narrow Notifications category chooser never cut; Mark All Read yields to round icon button

    @Test("R2: Notifications narrow category chooser never cuts any category name in EN/ZH across 1000/1280/1440 with and without the preview, and Mark All Read becomes a round icon button where tight")
    func notificationsNarrowHeaderChooserNeverCut() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.navigate(to: .notifications)
                await user.settle()

                let page = user.controller.notificationsPageViewController.pageView
                let model = user.controller.alertsCoordinator.notifications
                let categories = model.categories.map(\.id)
                #expect(!categories.isEmpty)

                var sawCompactIcon = false
                var sawFullTextInNarrow = false

                for isDocked in [false, true] {
                    await setDockedPeek(user, open: isDocked)
                    for (w, h) in [(CGFloat(1000), CGFloat(700)), (1280, 800), (1440, 900)] {
                        await setWindowSize(user, width: w, height: h)

                        for category in categories {
                            model.chooseCategory(category)
                            await user.settle()
                            page.layoutSubtreeIfNeeded()

                            guard !page.categoryButton.isHidden else {
                                // Wide 3-column mode: text Mark All Read stays visible.
                                #expect(!page.markAllButton.isHidden, "\(language) wide \(Int(w))x\(Int(h)): markAllButton unexpectedly hidden")
                                continue
                            }

                            let expectedTitle = model.pageTitle
                            let catDrawn = recordDrawn(in: page.categoryButton)
                            let titleEntry = try #require(
                                catDrawn.first { $0.text == expectedTitle },
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): missing drawn title '\(expectedTitle)' in \(catDrawn.map(\.text))"
                            )
                            #expect(
                                !titleEntry.isCutOff,
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): chooser '\(expectedTitle)' cut off (needed \(titleEntry.neededSize.width) > avail \(titleEntry.availableSize.width))"
                            )
                            #expect(!titleEntry.text.contains("\u{2026}"))
                            #expect(
                                page.categoryButton.frame.width >= page.categoryButton.intrinsicContentSize.width - 0.5,
                                "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): chooser squeezed \(page.categoryButton.frame.width) < \(page.categoryButton.intrinsicContentSize.width)"
                            )

                            let listWidth = page.listScroll.frame.width + 1
                            let rowLeft: CGFloat = 12
                            let rowRight: CGFloat = listWidth - 12
                            let textFits = (rowLeft + page.categoryButton.intrinsicContentSize.width + 6 + page.markAllButton.intrinsicContentSize.width) <= rowRight + 0.5
                            let headerIconButtons = page.subviews.compactMap { $0 as? KeelIconButton }.filter { !$0.isHidden && $0.frame.minY < 40 }

                            if textFits {
                                sawFullTextInNarrow = true
                                #expect(!page.markAllButton.isHidden, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): text button hidden even though both fit")
                                #expect(headerIconButtons.isEmpty, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): icon button shown when text fits")
                                #expect(page.categoryButton.frame.maxX + 5.5 <= page.markAllButton.frame.minX)
                            } else {
                                sawCompactIcon = true
                                #expect(page.markAllButton.isHidden, "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): text button stayed visible when tight")
                                let iconButton = try #require(
                                    headerIconButtons.first,
                                    "\(language) docked=\(isDocked) \(Int(w))x\(Int(h)) cat=\(category): missing round icon Mark All Read button"
                                )
                                #expect(abs(iconButton.frame.height - page.categoryButton.frame.height) <= 0.5)
                                #expect(abs(iconButton.frame.width - iconButton.frame.height) <= 0.5)
                                #expect(abs(iconButton.frame.maxX - rowRight) <= 1.5)
                                #expect(page.categoryButton.frame.maxX + 5.5 <= iconButton.frame.minX)
                                #expect(iconButton.accessibilityLabel() == model.markAllReadTitle)
                                #expect(iconButton.toolTip?.contains(model.markAllReadTitle) == true)
                                #expect(iconButton.isEnabled == model.canMarkAllRead)
                            }
                        }
                    }
                }

                #expect(sawFullTextInNarrow, "\(language): expected at least one narrow state where both fit with text button")
                // The preview lies over the page and the list keeps its width beside it (A225): the header is tight only where
                // the window alone makes it so, which may be nowhere in these sizes. Where it is, the round icon must work.
                guard sawCompactIcon else { return }

                // Verify action & disabled state on the round icon button at 1000x700 docked.
                await setDockedPeek(user, open: true)
                await setWindowSize(user, width: 1000, height: 700)
                let tightCat: NotificationPageCategory = language == .english ? .needsAction : .kind(.reject)
                model.chooseCategory(tightCat)
                await user.settle()
                page.layoutSubtreeIfNeeded()
                let iconButton = try #require(page.subviews.compactMap { $0 as? KeelIconButton }.first { !$0.isHidden && $0.frame.minY < 40 })
                #expect(iconButton.isEnabled)
                iconButton.trigger()
                #expect(await user.waits { !model.canMarkAllRead })
                await user.settle()
                #expect(!iconButton.isEnabled, "\(language): icon Mark All Read stayed enabled after marking all read")
                #expect(iconButton.accessibilityLabel() == model.markAllReadTitle)
                #expect(iconButton.toolTip?.contains(model.markAllReadTitle) == true)
            }
        }
    }

    // MARK: - Visual review pictures (written to .build/pictures-of-mine/a158-before or .build/pictures-of-mine)

    @Test("Capture A158 review pictures (dark & light)")
    func captureA158Pictures() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["KEEL_A158_PICTURES"], !mode.isEmpty else { return }
        let outDir = mode == "before"
            ? picturesDir.appendingPathComponent("a158-before", isDirectory: true)
            : picturesDir
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func saveBoth(_ name: String, user: AppUser, view: NSView? = nil, size: CGSize) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                let target = view ?? user.controller.workspaceRootView
                target.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(view: target, size: size, appearance: appearance)
                try data.write(to: outDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        if mode == "r2" {
            // Renew a158-notifications-docked-1000 & add a158-option-chain-en (EN)
            try await AppUser.opensKeel(width: 1440, height: 900) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                #expect(await user.waits { user.controller.tradePageViewController.optionChainViewController.viewModel.phase == .chain })
                await user.settle()
                try await saveBoth("a158-option-chain-en", user: user, size: CGSize(width: 1440, height: 900))

                await user.store.navigate(to: .notifications)
                user.store.setSelection(.notification(id: "n1"))
                await setDockedPeek(user, open: true)
                await setWindowSize(user, width: 1000, height: 700)
                try await saveBoth("a158-notifications-docked-1000", user: user, size: CGSize(width: 1000, height: 700))
            }

            // Renew a158-option-chain-zh & add a158-notifications-docked-1000-zh (ZH)
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                #expect(await user.waits { user.controller.tradePageViewController.optionChainViewController.viewModel.phase == .chain })
                await user.settle()
                try await saveBoth("a158-option-chain-zh", user: user, size: CGSize(width: 1440, height: 900))

                await user.store.navigate(to: .notifications)
                user.controller.alertsCoordinator.notifications.chooseCategory(.kind(.reject))
                user.store.setSelection(.notification(id: "n1"))
                await setDockedPeek(user, open: true)
                await setWindowSize(user, width: 1000, height: 700)
                try await saveBoth("a158-notifications-docked-1000-zh", user: user, size: CGSize(width: 1000, height: 700))
            }
            return
        }

        // 1. Bell with its filter bar + 2. Preview of a stock + 3. Order window + 8. Portfolio with docked preview (EN)
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            // 8. Portfolio with docked preview (1440)
            await setDockedPeek(user, open: true)
            try await saveBoth("a158-portfolio-docked", user: user, size: CGSize(width: 1440, height: 900))
            // 2. Preview of a stock (AMZN symbol)
            user.store.setSelection(.symbol("AMZN"))
            await user.settle()
            try await saveBoth("a158-preview-stock", user: user, size: CGSize(width: 1440, height: 900))
            await setDockedPeek(user, open: false)

            // 1. Bell with its filter bar
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            try await saveBoth("a158-bell-filter", user: user, size: CGSize(width: 1440, height: 900))
            await user.press(.escape)
            await user.settle()

            // 3. Order window
            await user.press("2", .command)
            await user.settle()
            user.store.openOrderTicket(symbol: "NVDA", side: .buy)
            #expect(await user.waits { user.store.activeOrderDraft != nil })
            await user.settle()
            try await saveBoth("a158-order-window", user: user, size: CGSize(width: 1440, height: 900))
            await user.press(.escape)
            await user.settle()

            // 4. Notifications docked at 1000 (EN)
            await user.store.navigate(to: .notifications)
            user.store.setSelection(.notification(id: "n1"))
            await setDockedPeek(user, open: true)
            await setWindowSize(user, width: 1000, height: 700)
            try await saveBoth("a158-notifications-docked-1000", user: user, size: CGSize(width: 1000, height: 700))

            // 10. Replay last year (EN)
            await setDockedPeek(user, open: false)
            await setWindowSize(user, width: 1440, height: 900)
            await user.press("2", .command)
            await user.settle()
            let dec30 = TradeDate(year: 2025, month: 12, day: 30)
            _ = user.store.enterReplay(dayOffset: dec30.calendarDays(from: user.store.replayEngine.liveTradeDate), relativeMinuteET: 850)
            await user.settle()
            user.controller.tradePageViewController.replayTimelineBarView.toggleCalendar()
            await user.settle()
            try await saveBoth("a158-replay-last-year-en", user: user, size: CGSize(width: 1440, height: 900))
        }

        // Chinese screens: 5. Charts lens ZH, 6. Option chain ZH, 7. Price alert reader ZH, 9. Trade docked 1000x700 ZH, 10. Replay last year ZH
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false

            // 5. Charts with lens in Chinese (Semis, NVDA hovered, AMD tile)
            await user.press("3", .command)
            await user.settle()
            user.store.selectChartsGridSet(id: "semis")
            await user.settle()
            if !user.store.chartsGridState.isLensEnabled { _ = await user.store.toggleChartsLens() }
            await user.settle()
            user.controller.chartsPageViewController.gridView.layoutSubtreeIfNeeded()
            user.controller.chartsPageViewController.gridView.pointerMoved(to: CGPoint(x: 200, y: 200))
            user.store.hoverChartsLensTile(at: 0)
            await user.settle()
            try await saveBoth("a158-charts-lens-zh", user: user, size: CGSize(width: 1440, height: 900))

            // 6. Option chain in Chinese
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            #expect(await user.waits { user.controller.tradePageViewController.optionChainViewController.viewModel.phase == .chain })
            await user.settle()
            try await saveBoth("a158-option-chain-zh", user: user, size: CGSize(width: 1440, height: 900))

            // 7. Reader of a price alert in Chinese
            await user.store.navigate(to: .notifications)
            let notifModel = user.controller.alertsCoordinator.notifications
            notifModel.chooseCategory(.all)
            await notifModel.select("n3")
            await user.settle()
            try await saveBoth("a158-price-alert-zh", user: user, size: CGSize(width: 1440, height: 900))

            // 10. Replay last year in Chinese
            await user.press("2", .command)
            await user.settle()
            let dec30 = TradeDate(year: 2025, month: 12, day: 30)
            _ = user.store.enterReplay(dayOffset: dec30.calendarDays(from: user.store.replayEngine.liveTradeDate), relativeMinuteET: 850)
            await user.settle()
            user.controller.tradePageViewController.replayTimelineBarView.toggleCalendar()
            await user.settle()
            try await saveBoth("a158-replay-last-year-zh", user: user, size: CGSize(width: 1440, height: 900))
            user.controller.tradePageViewController.replayTimelineBarView.toggleCalendar()
            _ = user.store.returnToLive()
            await user.settle()

            // 9. Trade docked at 1000 x 700 in Chinese (default detail height)
            await setWindowSize(user, width: 1000, height: 700)
            await setDockedPeek(user, open: true)
            user.store.setTradeDetailHeight(KeelStore.defaultTradeDetailHeight)
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            await user.settle()
            try await saveBoth("a158-trade-docked-1000-zh", user: user, size: CGSize(width: 1000, height: 700))
        }
    }
}
