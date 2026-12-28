// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Darwin
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

@Suite("Using the app A159 — Replay Row Order and Two Expiries in a Narrow Pane", .serialized)
@MainActor
struct UsingReplayOrderAndNarrowExpiriesA159Tests {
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

    private func setWindowSize(_ user: AppUser, width: CGFloat, height: CGFloat) async {
        user.window.contentMinSize = NSSize(width: min(700, width), height: min(600, height))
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

    private func replayLabels(in bar: ReplayTimelineBarView) -> (time: PageLabelView?, pnl: PageLabelView?, live: ReplayLiveTagView?) {
        let labels = bar.subviews.compactMap { $0 as? PageLabelView }
        let time = labels.first { $0.text == bar.viewModel.timeLabelET && $0 !== bar.pnlNameLabel }
        let pnl = labels.first { $0.text == bar.viewModel.formattedDayPnL && $0 !== bar.pnlNameLabel && $0 !== time }
        let live = bar.subviews.compactMap { $0 as? ReplayLiveTagView }.first
        return (time, pnl, live)
    }

    private func assertNoOverlapInReplayBar(_ bar: ReplayTimelineBarView, context: String) {
        let shown = bar.subviews.filter { !$0.isHidden && $0.frame.width > 0 && $0 !== bar.dateButton }
        for i in shown.indices {
            let view = shown[i]
            let box: CGRect
            if let track = view as? ReplayTrackView {
                // Track view includes 10 pt outer margin for the playhead knob; check the visible strip itself.
                box = bar.convert(track.trackRect, from: track)
            } else {
                box = view.frame
            }
            #expect(box.minX >= bar.bounds.minX - 0.5, "\(context): \(type(of: view)) minX \(box.minX) < 0")
            #expect(box.maxX <= bar.bounds.maxX + 0.5, "\(context): \(type(of: view)) maxX \(box.maxX) > \(bar.bounds.maxX)")
            for j in (i + 1)..<shown.count {
                let other = shown[j]
                let otherBox: CGRect
                if let track = other as? ReplayTrackView {
                    otherBox = bar.convert(track.trackRect, from: track)
                } else {
                    otherBox = other.frame
                }
                let a = box.insetBy(dx: 0.5, dy: 0.5)
                let b = otherBox.insetBy(dx: 0.5, dy: 0.5)
                if !a.isNull && !b.isNull && a.intersects(b) {
                    Issue.record("\(context): \(type(of: view)) (\(box)) overlaps \(type(of: other)) (\(otherBox))")
                }
            }
        }
    }

    // MARK: - 1. Full replay row sweep: 1440..700 step 10, sidebar on/off, docked on/off (docked >= 1280), today & earlier day, EN & ZH

    @Test("Replay row giving way order across 1440..700 step 10, sidebar/docked/day/language")
    func replayRowGivingWayOrderSweep() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.press("2", .command)
                await user.settle()
                let bar = user.controller.tradePageViewController.replayTimelineBarView
                #expect(await user.waits { !bar.trackView.isHidden && bar.viewModel.isDayPnLKnown })

                for isEarlierDay in [false, true] {
                    if isEarlierDay {
                        _ = user.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
                    } else {
                        _ = user.store.returnToLive()
                    }
                    await user.settle()

                    for showSidebar in [true, false] {
                        await setDockedPeek(user, open: false)
                        await user.store.setSidebarVisible(showSidebar)
                        await user.settle()

                        for isDocked in [false, true] {
                            await setDockedPeek(user, open: isDocked)
                            let minWinW: CGFloat = isDocked ? 1280 : 700
                            let widths = Array(stride(from: CGFloat(1440), through: minWinW, by: -10))

                            // Track monotonic transitions (once hidden while shrinking, never flickers back).
                            var pnlNameHiddenAtBarW: CGFloat?
                            var speedsFoldedAtBarW: CGFloat?
                            var pnlDroppedAtBarW: CGFloat?
                            var timeDroppedAtBarW: CGFloat?
                            var lastBarW: CGFloat = .greatestFiniteMagnitude

                            for winW in widths {
                                await setWindowSize(user, width: winW, height: 800)
                                #expect(abs(user.controller.workspaceRootView.bounds.width - winW) <= 0.5)
                                bar.layoutSubtreeIfNeeded()
                                let rowW = bar.bounds.width
                                let ctx = "\(language) earlier=\(isEarlierDay) side=\(showSidebar) docked=\(isDocked) win=\(Int(winW)) row=\(Int(rowW))"

                                // Nothing cut off in the replay row.
                                let drawn = recordDrawn(in: bar)
                                for entry in drawn {
                                    #expect(
                                        !entry.isCutOff,
                                        "\(ctx): text '\(entry.text)' cut off (needed \(entry.neededSize.width) > avail \(entry.availableSize.width))"
                                    )
                                }

                                // Nothing overlapping.
                                assertNoOverlapInReplayBar(bar, context: ctx)

                                // Chevron always whole with at least 7 pt of air at its right.
                                #expect(!bar.detailsButton.isHidden, "\(ctx): chevron hidden")
                                #expect(bar.detailsButton.frame.width >= 23.5, "\(ctx): chevron squeezed \(bar.detailsButton.frame)")
                                let rightAir = rowW - bar.detailsButton.frame.maxX
                                #expect(rightAir >= 7.0 - 0.1, "\(ctx): chevron right air \(rightAir) < 7")

                                // Arrows, date, play always whole.
                                #expect(!bar.previousDayButton.isHidden && bar.previousDayButton.frame.width >= 23.5, "\(ctx): prev arrow")
                                #expect(!bar.dateButton.isHidden && bar.dateButton.frame.width >= 40, "\(ctx): date button")
                                #expect(!bar.nextDayButton.isHidden && bar.nextDayButton.frame.width >= 23.5, "\(ctx): next arrow")
                                #expect(!bar.playButton.isHidden && bar.playButton.frame.width >= 23.5, "\(ctx): play button")

                                // Track always visible and at least 44 pt wide.
                                #expect(!bar.trackView.isHidden, "\(ctx): track hidden")
                                #expect(bar.trackView.trackRect.width >= 44.0 - 0.1, "\(ctx): track width \(bar.trackView.trackRect.width) < 44")

                                // Speed control never leaves the row; below 720 folds into single speedButton.
                                let showsSegments = !bar.speedSegments.isHidden
                                let showsButton = !bar.speedButton.isHidden
                                #expect(showsSegments != showsButton, "\(ctx): expected exactly one speed control (seg=\(showsSegments) btn=\(showsButton))")
                                if rowW < 720 {
                                    #expect(showsButton, "\(ctx): speeds must fold below 720")
                                }

                                // Order of giving way.
                                let parts = replayLabels(in: bar)
                                let showsPnLName = !bar.pnlNameLabel.isHidden
                                let showsPnL = parts.pnl.map { !$0.isHidden } ?? false
                                let showsTime = parts.time.map { !$0.isHidden } ?? false

                                if rowW < 800 {
                                    #expect(!showsPnLName, "\(ctx): 'Day P&L' words must hide below 800")
                                }
                                if showsPnLName {
                                    #expect(showsPnL && showsTime, "\(ctx): pnlName shown without pnl/time")
                                }
                                if showsSegments {
                                    #expect(showsTime && (!bar.viewModel.isDayPnLKnown || showsPnL), "\(ctx): segments shown after pnl/time dropped")
                                }
                                if bar.viewModel.isDayPnLKnown && showsPnL {
                                    #expect(showsTime, "\(ctx): time left before P&L figure")
                                }

                                // Monotonicity while rowW is non-increasing.
                                if rowW <= lastBarW + 0.5 {
                                    if !showsPnLName && bar.viewModel.isDayPnLKnown && pnlNameHiddenAtBarW == nil {
                                        pnlNameHiddenAtBarW = rowW
                                    } else if let at = pnlNameHiddenAtBarW, rowW < at {
                                        #expect(!showsPnLName, "\(ctx): pnlName flickered back after hiding at \(at)")
                                    }
                                    if showsButton && speedsFoldedAtBarW == nil {
                                        speedsFoldedAtBarW = rowW
                                    } else if let at = speedsFoldedAtBarW, rowW < at {
                                        #expect(showsButton, "\(ctx): speeds flickered back after folding at \(at)")
                                    }
                                    if bar.viewModel.isDayPnLKnown && !showsPnL && pnlDroppedAtBarW == nil {
                                        pnlDroppedAtBarW = rowW
                                    } else if let at = pnlDroppedAtBarW, rowW < at {
                                        #expect(!showsPnL, "\(ctx): pnl flickered back after leaving at \(at)")
                                    }
                                    if !showsTime && timeDroppedAtBarW == nil {
                                        timeDroppedAtBarW = rowW
                                    } else if let at = timeDroppedAtBarW, rowW < at {
                                        #expect(!showsTime, "\(ctx): time flickered back after leaving at \(at)")
                                    }
                                    lastBarW = rowW
                                }
                            }

                            print("A159-MEASURE-REPLAY \(language) earlier=\(isEarlierDay) side=\(showSidebar) docked=\(isDocked): pnlNameOff=\(pnlNameHiddenAtBarW.map { Int($0) } ?? -1) speedFold=\(speedsFoldedAtBarW.map { Int($0) } ?? -1) pnlOff=\(pnlDroppedAtBarW.map { Int($0) } ?? -1) timeOff=\(timeDroppedAtBarW.map { Int($0) } ?? -1)")
                        }
                        await setDockedPeek(user, open: false)
                    }
                }
            }
        }
    }

    // MARK: - 2. Dragging, clicking, keys, marks, hatching on a 50-point track

    @Test("Track of ~50 points: dragging, clicking, keys, marks, playhead head and half-day hatching match the drawn minute")
    func narrowTrackFiftyPointsInteractionAndDrawing() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            let bar = user.controller.tradePageViewController.replayTimelineBarView
            #expect(await user.waits { !bar.trackView.isHidden && !bar.trackView.markPositions.isEmpty })

            // Find a window width that puts trackRect.width right around 50 pt (46..56 pt).
            var chosenWinW: CGFloat?
            for w in stride(from: CGFloat(860), through: 700, by: -2) {
                await setWindowSize(user, width: w, height: 800)
                let tw = bar.trackView.trackRect.width
                if tw >= 46 && tw <= 56 {
                    chosenWinW = w
                    break
                }
            }
            let winW = try #require(chosenWinW, "Could not find a window width producing a ~50 pt track")
            await setWindowSize(user, width: winW, height: 800)
            let track = bar.trackView
            let tr = track.trackRect
            #expect(tr.width >= 44 && tr.width <= 60, "Expected ~50 pt track, got \(tr.width)")

            // Built model coordinates must match actual trackRect.width, NOT 120.
            let expectedLiveX = bar.viewModel.axis.xPosition(forRelativeMinute: bar.viewModel.moment.relativeMinuteET, trackWidth: Double(tr.width))
            #expect(abs(bar.viewModel.playheadX - expectedLiveX) <= 1.0, "playheadX \(bar.viewModel.playheadX) != \(expectedLiveX) for track width \(tr.width)")
            if let futureX = bar.viewModel.futureRegionStartX {
                #expect(futureX <= Double(tr.width) + 0.5, "futureRegionStartX \(futureX) exceeds track width \(tr.width)")
            }
            for band in bar.viewModel.sessionBands {
                #expect(band.x >= -0.5 && band.x + band.width <= Double(tr.width) + 1.0, "band \(band.session) leaves track: x=\(band.x) w=\(band.width) track=\(tr.width)")
            }
            for mark in track.markPositions {
                #expect(mark.x >= tr.minX && mark.x <= tr.maxX, "mark x=\(mark.x) outside track \(tr)")
            }

            // Drag on the ~50 pt track from 70% to 30% of the track; must arrive at the exact minute under the pointer.
            let startTrackX = tr.minX + tr.width * 0.70
            let targetTrackX = tr.minX + tr.width * 0.30
            let expectedMinute = bar.viewModel.axis.relativeMinute(atX: Double(targetTrackX - tr.minX), trackWidth: Double(tr.width))
            let yFrac = tr.midY / track.bounds.height
            let startSpot = Spot.view(track).part(startTrackX / track.bounds.width, yFrac)
            let endSpot = Spot.view(track).part(targetTrackX / track.bounds.width, yFrac)
            try await user.drag(startSpot, to: endSpot)
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            await user.settle()

            let arrivedMinute = user.store.replayEngine.moment.relativeMinuteET
            let minutesPerPoint = Double(bar.viewModel.axis.endMinute - bar.viewModel.axis.startMinute) / Double(tr.width)
            #expect(
                abs(arrivedMinute - expectedMinute) <= Int(ceil(minutesPerPoint)),
                "Drag on \(tr.width) pt track landed at \(arrivedMinute), expected \(expectedMinute) (±\(Int(ceil(minutesPerPoint))))"
            )
            let drawnHeadX = bar.viewModel.playheadX
            let expectedHeadX = bar.viewModel.axis.xPosition(forRelativeMinute: arrivedMinute, trackWidth: Double(tr.width))
            #expect(abs(drawnHeadX - expectedHeadX) <= 1.0, "Drawn playhead \(drawnHeadX) != \(expectedHeadX)")

            // Click on the ~50 pt track at 45% arrives at the clicked minute and aligns playhead head.
            let clickTrackX = tr.minX + tr.width * 0.45
            let clickExpected = bar.viewModel.axis.relativeMinute(atX: Double(clickTrackX - tr.minX), trackWidth: Double(tr.width))
            let clickSpot = Spot.view(track).part(clickTrackX / track.bounds.width, yFrac)
            try await user.click(clickSpot)
            await user.settle()
            let clickedMinute = user.store.replayEngine.moment.relativeMinuteET
            #expect(
                abs(clickedMinute - clickExpected) <= Int(ceil(minutesPerPoint)) + 60,
                "Click on \(tr.width) pt track landed at \(clickedMinute), expected near \(clickExpected)"
            )
            let clickHeadX = bar.viewModel.axis.xPosition(forRelativeMinute: clickedMinute, trackWidth: Double(tr.width))
            #expect(abs(bar.viewModel.playheadX - clickHeadX) <= 1.0)

            // Keyboard Right arrow steps 5 minutes and keeps playhead matching drawn track width.
            user.window.makeFirstResponder(track)
            let beforeKey = user.store.replayEngine.moment.relativeMinuteET
            await user.press(.right)
            await user.settle()
            let afterKey = user.store.replayEngine.moment.relativeMinuteET
            #expect(afterKey == beforeKey + 5, "Right arrow moved from \(beforeKey) to \(afterKey)")
            let keyHeadX = bar.viewModel.axis.xPosition(forRelativeMinute: afterKey, trackWidth: Double(tr.width))
            #expect(abs(bar.viewModel.playheadX - keyHeadX) <= 1.0)

            // Half-day (Thu Dec 24, 2026) hatching & drawing stay strictly inside a ~50 pt track.
            let dec24 = TradeDate(year: 2026, month: 12, day: 24)
            let dec24Offset = dec24.calendarDays(from: user.store.replayEngine.liveTradeDate)
            _ = user.store.enterReplay(dayOffset: dec24Offset, relativeMinuteET: 720)
            await user.settle()
            bar.layoutSubtreeIfNeeded()
            let halfTrack = bar.trackView.trackRect
            #expect(halfTrack.width >= 44)
            if let closed = bar.viewModel.axis.closedFromMinute {
                let closedX = bar.viewModel.axis.xPosition(forRelativeMinute: closed, trackWidth: Double(halfTrack.width))
                #expect(closedX >= 0 && closedX <= Double(halfTrack.width) + 0.5, "Half-day closedX \(closedX) outside track \(halfTrack.width)")
            }
            _ = recordDrawn(in: bar.trackView)
        }
    }

    // MARK: - 3. Reserved room, VoiceOver, tooltip, unknown P&L, collapsed row

    @Test("Replay row keeps track still as time/P&L change, and VoiceOver/tooltip tell hidden parts")
    func replayRowStabilityAndAccessibilityWhenHidden() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            let bar = user.controller.tradePageViewController.replayTimelineBarView
            #expect(await user.waits { !bar.trackView.isHidden && bar.viewModel.isDayPnLKnown })

            // At 1000 wide undocked, track must not shift when scrubbing from live (1:52 PM) to 12:00 PM (wider time, Live hidden).
            await setWindowSize(user, width: 1000, height: 800)
            let liveTrackFrame = bar.trackView.frame
            _ = user.store.enterReplay(dayOffset: 0, relativeMinuteET: 720) // 12:00 PM ET
            await user.settle()
            bar.layoutSubtreeIfNeeded()
            #expect(abs(bar.trackView.frame.minX - liveTrackFrame.minX) <= 0.5, "Track minX shifted on scrub")
            #expect(abs(bar.trackView.frame.width - liveTrackFrame.width) <= 0.5, "Track width shifted on scrub: \(liveTrackFrame.width) -> \(bar.trackView.frame.width)")

            // Return to live, shrink to 700 wide (sidebar shown) where P&L and time have left the row.
            _ = user.store.returnToLive()
            await user.settle()
            await setWindowSize(user, width: 700, height: 800)
            bar.layoutSubtreeIfNeeded()
            let parts = replayLabels(in: bar)
            #expect(parts.pnl?.isHidden == true, "Expected P&L hidden at 700 wide (row=\(bar.bounds.width))")
            #expect(parts.time?.isHidden == true, "Expected time hidden at 700 wide (row=\(bar.bounds.width))")

            // VoiceOver still tells both time and Day P&L.
            let barVO = bar.accessibilityLabel() ?? ""
            let trackVO = (bar.trackView.accessibilityValue() as? String) ?? ""
            #expect(barVO.contains(bar.viewModel.timeLabelET), "Bar VoiceOver '\(barVO)' missing time '\(bar.viewModel.timeLabelET)'")
            #expect(barVO.contains(bar.viewModel.formattedDayPnL) || trackVO.contains(bar.viewModel.formattedDayPnL),
                    "VoiceOver missing hidden P&L '\(bar.viewModel.formattedDayPnL)': bar='\(barVO)', track='\(trackVO)'")

            // Track tooltip keeps the default sentence while pointer is elsewhere, tells time and Day P&L on hover, and resets on exit.
            let defaultTip = try #require(bar.trackView.toolTip)
            let expectedTrackTip = user.store.localizer.string("replayBar.trackTip")
            #expect(defaultTip == expectedTrackTip, "Default track tooltip should be '\(expectedTrackTip)', got '\(defaultTip)'")
            let tr = bar.trackView.trackRect
            // Hover at the top of the track (outside marks' vertical hit zone) right before live playhead.
            let liveX = tr.minX + CGFloat(bar.viewModel.playheadX) - 2
            let tipSpot = Spot.view(bar.trackView).part(max(tr.minX + 2, liveX) / bar.trackView.bounds.width, (tr.minY + 1) / bar.trackView.bounds.height)
            try await user.hover(over: tipSpot)
            let tip = try #require(bar.trackView.toolTip)
            #expect(tip.contains("ET") && tip.contains("Day P&L"), "Track tooltip missing time/P&L: '\(tip)'")
            try await user.hover(over: Spot.view(user.controller.tradePageViewController.chartCanvasView).part(0.5, 0.2))
            #expect(bar.trackView.toolTip == expectedTrackTip, "Track tooltip did not reset on mouseExited")

            // Exact 1-pt transition thresholds on the bar itself (EN & ZH, today & earlier day) for the report.
            await user.store.setReplayTimelineCollapsed(false)
            for lang in [AppLanguageChoice.english, .simplifiedChinese] {
                try await user.store.setLanguage(lang)
                await user.settle()
                for earlier in [false, true] {
                    if earlier {
                        _ = user.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
                    } else {
                        _ = user.store.returnToLive()
                    }
                    await user.settle()
                    var pnlOff = -1, timeOff = -1, gapTight = -1
                    for w in stride(from: 650, through: 360, by: -1) {
                        bar.frame.size.width = CGFloat(w)
                        bar.needsLayout = true
                        bar.layoutSubtreeIfNeeded()
                        let p = replayLabels(in: bar)
                        if bar.viewModel.isDayPnLKnown && p.pnl?.isHidden == true && pnlOff == -1 { pnlOff = w }
                        if p.time?.isHidden == true && timeOff == -1 { timeOff = w }
                        if (bar.bounds.width - bar.detailsButton.frame.maxX) < 11.5 && gapTight == -1 { gapTight = w }
                    }
                    print("A159-EXACT-LIMITS \(lang) earlier=\(earlier) date='\(bar.viewModel.dateLabel)' time='\(bar.viewModel.timeLabelET)' pnl='\(bar.viewModel.formattedDayPnL)': pnlOff=\(pnlOff) timeOff=\(timeOff) gapTight=\(gapTight)")
                }
            }
            try await user.store.setLanguage(.english)
            _ = user.store.returnToLive()
            await user.settle()
            await setWindowSize(user, width: 700, height: 800)

            // Collapsed row at 700 wide keeps chevron >= 7 pt from right and zero cut texts.
            await user.store.setReplayTimelineCollapsed(true)
            await user.settle()
            bar.layoutSubtreeIfNeeded()
            let collapsedAir = bar.bounds.width - bar.detailsButton.frame.maxX
            #expect(collapsedAir >= 7.0 - 0.1, "Collapsed chevron air \(collapsedAir) < 7")
            for entry in recordDrawn(in: bar) {
                #expect(!entry.isCutOff, "Collapsed 700 text '\(entry.text)' cut off")
            }
        }
    }

    // MARK: - 4. Option chain expiries in narrow pane: measure & verify two compact chips

    @Test("Option chain narrow pane shows two chips without days when one with days fits, and keeps 2+ unchanged")
    func narrowOptionChainExpiries() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                let oc = user.controller.tradePageViewController.optionChainViewController
                #expect(await user.waits { oc.viewModel.phase == .chain })
                await user.settle()

                let strip = oc.expiryStripView
                let allChips = oc.viewModel.allExpiryChips()
                let reqFull = OptionExpiryStripView.requiredChipWidth(for: allChips)
                let reqCompact = OptionExpiryStripView.compactChipWidth(for: allChips)
                print("A159-MEASURE-OPT \(language) requiredFullChipW=\(reqFull) compactChipW=\(reqCompact)")

                for showSidebar in [true, false] {
                    await setDockedPeek(user, open: false)
                    await user.store.setSidebarVisible(showSidebar)
                    await user.settle()
                    for isDocked in [false, true] {
                        await setDockedPeek(user, open: isDocked)
                        for winW in [1000, 1280, 1440] as [CGFloat] {
                            await setWindowSize(user, width: winW, height: 800)
                            let chainW = strip.bounds.width
                            let strategyShown = !oc.strategyBuilderView.isHidden
                            let drawn = recordDrawn(in: strip)
                            let chips = strip.strip.chips
                            let visibleFrames = chips.compactMap { chip -> (OptionExpiryChip, CGRect)? in
                                strip.chipFrame(forExpiryId: chip.id).map { (chip, $0) }
                            }
                            let groupDrawn = recordDrawn(in: oc.groupBarView)
                            let daysInBar = oc.viewModel.expiryLine ?? ""
                            print("A159-MEASURE-OPT \(language) win=\(Int(winW)) side=\(showSidebar) docked=\(isDocked) strat=\(strategyShown) chainW=\(Int(chainW)) chips=\(chips.count) chipW=\(visibleFrames.first.map { Int($0.1.width) } ?? 0) drawn=\(drawn.map(\.text).sorted()) group=\(groupDrawn.map(\.text).sorted()) fullLine='\(daysInBar)'")

                            // Nothing cut in strip.
                            for entry in drawn {
                                #expect(!entry.isCutOff, "\(language) win=\(Int(winW)) side=\(showSidebar) docked=\(isDocked): cut '\(entry.text)'")
                            }

                            // Selected expiry always visible.
                            let selId = try #require(oc.viewModel.expiryId)
                            #expect(visibleFrames.contains { $0.0.id == selId }, "\(language) win=\(Int(winW)): selected expiry out of view")

                            // All visible chips equally wide.
                            let ws = visibleFrames.map(\.1.width)
                            if let lo = ws.min(), let hi = ws.max() {
                                #expect(hi - lo <= 1.0, "\(language) win=\(Int(winW)): unequal widths \(ws)")
                            }

                            // Narrow pane where only 1 chip with days fits (e.g. 1000 undocked side=true -> chainW=364, 1280 docked -> chainW=366, 1000 docked ZH -> chainW=426):
                            // must show 2 chips without days!
                            if chainW >= 340 && chainW <= 430 && Int(((chainW - 88) / Double(reqFull)).rounded(.down)) < 2 {
                                #expect(visibleFrames.count == 2, "\(language) chainW=\(Int(chainW)): expected 2 compact chips instead of \(visibleFrames.count)")
                                for (chip, frame) in visibleFrames {
                                    let inside = drawn.filter {
                                        frame.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
                                    }
                                    let titleEntry = try #require(inside.first { $0.text == chip.title }, "\(language) chainW=\(Int(chainW)): missing title '\(chip.title)'")
                                    let moveEntry = try #require(inside.first { $0.text == chip.moveText }, "\(language) chainW=\(Int(chainW)): missing move '\(chip.moveText)'")
                                    #expect(titleEntry.frame.minX - frame.minX >= 7.9, "\(language) left pad \(titleEntry.frame.minX - frame.minX)")
                                    if !chip.hasEarnings {
                                        #expect(frame.maxX - moveEntry.frame.maxX >= 7.9, "\(language) right pad \(frame.maxX - moveEntry.frame.maxX)")
                                    }
                                    #expect(moveEntry.frame.minX - titleEntry.frame.maxX >= 4.9, "\(language) gap \(moveEntry.frame.minX - titleEntry.frame.maxX)")
                                    // Tooltip still carries days.
                                    #expect(!chip.help.isEmpty)
                                }
                                // Days stand in the line below the strip (groupBarView) — verify days token drawn!
                                let daysPart = daysInBar.components(separatedBy: " \u{00B7} ").dropFirst().first ?? ""
                                #expect(
                                    groupDrawn.contains { $0.text.contains(daysPart) && !$0.isCutOff },
                                    "\(language) chainW=\(Int(chainW)): days '\(daysPart)' missing or cut in groupBarView \(groupDrawn.map(\.text))"
                                )
                            }

                            // Wherever 2+ fit with days today, 5 chips of 140 stand beside the 28-pt arrows (`leadingChipInset = 48`).
                            if language == .english && showSidebar && !isDocked && winW == 1440 {
                                #expect(visibleFrames.count == 5)
                                let leadInset = CGFloat(OptionExpiryStripMetrics.leadingChipInset(arrowSize: strip.strip.arrowSize))
                                for (idx, (_, frame)) in visibleFrames.enumerated() {
                                    #expect(abs(frame.width - 140) <= 0.5)
                                    #expect(abs(frame.minX - (leadInset + CGFloat(idx) * 140)) <= 0.5)
                                }
                            }
                        }
                    }
                    await setDockedPeek(user, open: false)
                }

                // Absolute narrowest column (`chainW = 260`): 960 wide with sidebar 360 -> 600 - 340 = 260.
                // Not even two compact chips fit, so 1 chip stays whole with its days.
                await user.store.setSidebarVisible(true)
                user.controller.setSidebarWidth(360)
                await setWindowSize(user, width: 960, height: 700)
                let narrowW = strip.bounds.width
                #expect(abs(narrowW - 260) <= 2.0, "\(language): expected chainW ~260, got \(narrowW)")
                #expect(strip.strip.chips.count == 1, "\(language) chainW=\(Int(narrowW)): expected 1 chip, got \(strip.strip.chips.count)")
                #expect(strip.strip.showsDays, "\(language) chainW=\(Int(narrowW)): single remaining chip should keep days")
                for entry in recordDrawn(in: strip) {
                    #expect(!entry.isCutOff, "\(language) chainW=260 cut '\(entry.text)'")
                }

                // Back to default sidebar at 1000 undocked (`chainW = 364`, 2 compact chips):
                // arrows & keys reach every expiry, chosen expiry always stays in view, and earnings arrival moves nothing.
                user.controller.setSidebarWidth(KeelMetrics.sidebarDefaultWidth)
                await setWindowSize(user, width: 1000, height: 700)
                #expect(strip.strip.chips.count == 2 && !strip.strip.showsDays)
                let allIds = oc.viewModel.environment.expirations.map(\.id)
                var seenByArrows = Set(strip.strip.chips.map(\.id))
                for _ in 0..<allIds.count where strip.nextButton.isEnabled {
                    strip.nextButton.trigger()
                    await user.settle()
                    seenByArrows.formUnion(strip.strip.chips.map(\.id))
                }
                for _ in 0..<allIds.count where strip.prevButton.isEnabled {
                    strip.prevButton.trigger()
                    await user.settle()
                    seenByArrows.formUnion(strip.strip.chips.map(\.id))
                }
                #expect(seenByArrows == Set(allIds), "\(language): arrows did not reach all expiries \(allIds)")

                // Stepping with keys reaches all expiries and keeps chosen expiry visible.
                _ = await oc.selectExpiry(allIds[0])
                await user.settle()
                for expectedId in allIds {
                    #expect(oc.viewModel.expiryId == expectedId)
                    #expect(strip.chipFrame(forExpiryId: expectedId) != nil, "\(language): selected \(expectedId) out of view")
                    _ = await oc.stepExpiry(by: 1)
                    await user.settle()
                }

                // Late earnings arrival moves nothing in compact two-chip mode (`chain-19`).
                let beforeFrames = strip.strip.chips.compactMap { strip.chipFrame(forExpiryId: $0.id) }
                let mutChips = strip.strip.chips.map { chip in
                    OptionExpiryChip(
                        id: chip.id, title: chip.title, daysText: chip.daysText, moveText: chip.moveText,
                        kindText: chip.kindText, hasEarnings: true, isSelected: chip.isSelected,
                        help: chip.help, earningsHelp: user.store.localizer.string("options.expiry.earnings")
                    )
                }
                strip.strip = OptionExpiryStrip(
                    chips: mutChips, canGoBack: strip.strip.canGoBack, canGoOn: strip.strip.canGoOn,
                    showsDays: strip.strip.showsDays, arrowSize: strip.strip.arrowSize
                )
                strip.layoutSubtreeIfNeeded()
                let afterFrames = strip.strip.chips.compactMap { strip.chipFrame(forExpiryId: $0.id) }
                #expect(beforeFrames == afterFrames, "\(language): earnings arrival shifted compact chips: \(beforeFrames) -> \(afterFrames)")
                for entry in recordDrawn(in: strip) {
                    #expect(!entry.isCutOff, "\(language): earnings arrival cut '\(entry.text)'")
                }
            }
        }
    }

    // MARK: - 5. Visual review pictures (`a159-*`, dark & light, EN & ZH)

    @Test("Capture A159 review pictures (dark & light)")
    func captureA159Pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A159_PICTURES"] == "1" else { return }
        try FileManager.default.createDirectory(at: picturesDir, withIntermediateDirectories: true)

        func saveBoth(_ name: String, user: AppUser, size: CGSize) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                let target = user.controller.workspaceRootView
                target.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(view: target, size: size, appearance: appearance)
                try data.write(to: picturesDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        for (language, suffix) in [(AppLanguageChoice.english, ""), (.simplifiedChinese, "-zh")] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.press("2", .command)
                await user.settle()

                // Trade page replay row: 1440, 1280, 1280 docked, 1000, 1000 docked, 700.
                await setDockedPeek(user, open: false)
                await setWindowSize(user, width: 1440, height: 900)
                try await saveBoth("a159-trade-1440\(suffix)", user: user, size: CGSize(width: 1440, height: 900))

                await setWindowSize(user, width: 1280, height: 800)
                try await saveBoth("a159-trade-1280\(suffix)", user: user, size: CGSize(width: 1280, height: 800))

                await setDockedPeek(user, open: true)
                await setWindowSize(user, width: 1280, height: 800)
                try await saveBoth("a159-trade-1280-docked\(suffix)", user: user, size: CGSize(width: 1280, height: 800))

                await setDockedPeek(user, open: false)
                await setWindowSize(user, width: 1000, height: 700)
                try await saveBoth("a159-trade-1000\(suffix)", user: user, size: CGSize(width: 1000, height: 700))

                await setDockedPeek(user, open: true)
                await setWindowSize(user, width: 1000, height: 700)
                try await saveBoth("a159-trade-1000-docked\(suffix)", user: user, size: CGSize(width: 1000, height: 700))

                await setDockedPeek(user, open: false)
                await setWindowSize(user, width: 700, height: 700)
                try await saveBoth("a159-trade-700\(suffix)", user: user, size: CGSize(width: 700, height: 700))

                // Option chain narrowest cases: 1000 undocked (364), 1280 docked (366), and 260 (960 w/ 360 sidebar).
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                let oc = user.controller.tradePageViewController.optionChainViewController
                #expect(await user.waits { oc.viewModel.phase == .chain })
                await user.settle()

                await setDockedPeek(user, open: false)
                await setWindowSize(user, width: 1000, height: 700)
                try await saveBoth("a159-options-1000\(suffix)", user: user, size: CGSize(width: 1000, height: 700))

                await setDockedPeek(user, open: true)
                await setWindowSize(user, width: 1280, height: 800)
                try await saveBoth("a159-options-1280-docked\(suffix)", user: user, size: CGSize(width: 1280, height: 800))

                await setDockedPeek(user, open: false)
                user.controller.setSidebarWidth(360)
                await setWindowSize(user, width: 960, height: 700)
                try await saveBoth("a159-options-260\(suffix)", user: user, size: CGSize(width: 960, height: 700))
            }
        }
    }

    // MARK: - Second Round: Narrow option chain prices, spot row, column alignment, click accuracy

    private func makeSyntheticChain(
        symbol: String,
        expiryId: String,
        strikes: [Double],
        spot: Double,
        bidPrice: Double,
        askPrice: Double
    ) -> OptionChainSnapshot {
        let step = strikes.count >= 2 ? abs(strikes[1] - strikes[0]) : 2.5
        let rows = strikes.map { strike in
            let call = OptionChainQuote(bid: bidPrice, ask: askPrice, last: bidPrice, impliedVolatility: 0.45, delta: 0.5)
            let put = OptionChainQuote(bid: bidPrice, ask: askPrice, last: bidPrice, impliedVolatility: 0.45, delta: -0.5)
            return OptionChainRow(
                strike: strike,
                call: call,
                put: put,
                spot: spot,
                expectedMove: step * 2,
                callContract: try? Contract.option(underlying: symbol, expiry: expiryId, strike: strike, right: .call),
                putContract: try? Contract.option(underlying: symbol, expiry: expiryId, strike: strike, right: .put)
            )
        }
        let chain = OptionChain(
            symbol: symbol,
            expiryId: expiryId,
            expiryDate: TradeDate(yyyymmdd: expiryId),
            expiryLabel: "Dec 11",
            dte: 7,
            spot: spot,
            impliedVolatility: 0.45,
            ivRank: 38,
            expectedMove: step * 2,
            strikeStep: step,
            rows: rows
        )
        return OptionChainSnapshot(chain: chain)
    }

    @Test("Second round: Narrow option chain (260..420 step 5, EN & ZH) never cuts prices or overflows spot row, aligns headers, and clicks hit exact cells")
    func narrowOptionChainPricesAndSpotRowSweep() async throws {
        struct Scenario {
            let name: String
            let strikes: [Double]
            let targetStrike: Double
            let spot: Double
            let bid: Double
            let ask: Double
        }

        let scenarios: [Scenario] = [
            Scenario(name: "0.05/167.5", strikes: [167.5, 175.0, 182.5, 185.0, 192.5], targetStrike: 185.0, spot: 184.35, bid: 0.05, ask: 0.06),
            Scenario(name: "17.27/167.5", strikes: [167.5, 175.0, 182.5, 185.0, 192.5], targetStrike: 185.0, spot: 184.35, bid: 17.27, ask: 17.57),
            Scenario(name: "117.27/167.5", strikes: [167.5, 175.0, 182.5, 185.0, 192.5], targetStrike: 185.0, spot: 184.35, bid: 117.27, ask: 117.57),
            Scenario(name: "1117.27/167.5", strikes: [167.5, 175.0, 182.5, 185.0, 192.5], targetStrike: 185.0, spot: 184.35, bid: 1117.27, ask: 1117.57),
            Scenario(name: "0.05/6150", strikes: [6100, 6125, 6150, 6175, 6200], targetStrike: 6150, spot: 6151.40, bid: 0.05, ask: 0.06),
            Scenario(name: "17.27/6150", strikes: [6100, 6125, 6150, 6175, 6200], targetStrike: 6150, spot: 6151.40, bid: 17.27, ask: 17.57),
            Scenario(name: "117.27/6150", strikes: [6100, 6125, 6150, 6175, 6200], targetStrike: 6150, spot: 6151.40, bid: 117.27, ask: 117.57),
            Scenario(name: "1117.27/6150", strikes: [6100, 6125, 6150, 6175, 6200], targetStrike: 6150, spot: 6151.40, bid: 1117.27, ask: 1117.57),
        ]

        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                let oc = user.controller.tradePageViewController.optionChainViewController
                #expect(await user.waits { oc.viewModel.phase == .chain })
                await user.settle()
                let expId = try #require(oc.viewModel.expiryId)
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let sidebarW = KeelMetrics.sidebarDefaultWidth // 296

                for scenario in scenarios {
                    // Move pointer off the table before replacing the synthetic chain for the next scenario (`A182`).
                    try await user.hover(over: .at(4, 4))
                    let snapshot = makeSyntheticChain(
                        symbol: "NVDA",
                        expiryId: expId,
                        strikes: scenario.strikes,
                        spot: scenario.spot,
                        bidPrice: scenario.bid,
                        askPrice: scenario.ask
                    )
                    let key = MarketHub.OptionChainKey(symbol: "NVDA", expiry: expId)
                    await user.broker.say([.quoteUpdated(
                        contractId: nvda.id,
                        quote: Quote(symbol: "NVDA", last: scenario.spot, bid: scenario.spot - 0.01, ask: scenario.spot + 0.01, previousClose: scenario.spot)
                    )])
                    user.store.market.chainReadings[key] = .ready(snapshot, asOf: user.clock.now)
                    oc.syncFromStore()
                    await user.store.market.settled()
                    await user.settle()
                    // Re-apply after initial option subscription burst so exact synthetic figures are tested cleanly.
                    await user.broker.say([.quoteUpdated(
                        contractId: nvda.id,
                        quote: Quote(symbol: "NVDA", last: scenario.spot, bid: scenario.spot - 0.01, ask: scenario.spot + 0.01, previousClose: scenario.spot)
                    )])
                    await user.store.market.settled()
                    user.store.market.chainReadings[key] = .ready(snapshot, asOf: user.clock.now)
                    oc.chainTableView.rows = OptionChainRows()
                    oc.syncFromStore()
                    oc.view.layoutSubtreeIfNeeded()

                    let table = oc.chainTableView
                    #expect(table.figureTexts.priceText == KeelFormat.decimal(scenario.bid, decimals: 2) || table.figureTexts.priceText == KeelFormat.decimal(scenario.ask, decimals: 2),
                            "\(language) \(scenario.name): unexpected measured price '\(table.figureTexts.priceText)'")
                    let expectedSpot = KeelFormat.decimal(scenario.spot, decimals: 2)
                    #expect(table.figureTexts.spotText.count == expectedSpot.count,
                            "\(language) \(scenario.name): unexpected measured spot '\(table.figureTexts.spotText)' (expected \(expectedSpot.count) chars like '\(expectedSpot)')")
                    let headerView = try #require(table.subviews.first { $0.frame.height == OptionChainTableView.headerHeight })
                    var lentRange: (min: Int, max: Int)?
                    var font12Range: (min: Int, max: Int)?
                    var font11Range: (min: Int, max: Int)?

                    for nominalChainW in stride(from: CGFloat(260), through: 420, by: 5) {
                        let winW = sidebarW + StrategyBuilderView.paneWidth + nominalChainW
                        await setWindowSize(user, width: winW, height: 700)
                        oc.view.layoutSubtreeIfNeeded()
                        let ctx = "\(language) \(scenario.name) nom=\(Int(nominalChainW)) tbl=\(Int(table.bounds.width)) strat=\(Int(oc.strategyBuilderView.bounds.width))"

                        let resolved = OptionChainColumnGeometry.resolveLayout(
                            heads: table.columnHeads,
                            tableWidth: table.bounds.width,
                            figures: table.figureTexts
                        )
                        let nomInt = Int(nominalChainW)
                        if oc.strategyBuilderView.bounds.width < StrategyBuilderView.paneWidth - 0.5 {
                            lentRange = (min(lentRange?.min ?? nomInt, nomInt), max(lentRange?.max ?? nomInt, nomInt))
                        }
                        if resolved.figureFontSize == 12 {
                            font12Range = (min(font12Range?.min ?? nomInt, nomInt), max(font12Range?.max ?? nomInt, nomInt))
                        } else if resolved.figureFontSize == 11 {
                            font11Range = (min(font11Range?.min ?? nomInt, nomInt), max(font11Range?.max ?? nomInt, nomInt))
                        }

                        // 1. No text cut anywhere in the option chain table (headers, prices, strikes, spot pill & buttons).
                        let drawn = recordDrawn(in: table)
                        for entry in drawn {
                            #expect(
                                !entry.isCutOff,
                                "\(ctx): cut text '\(entry.text)' (needed \(entry.neededSize.width) > avail \(entry.availableSize.width))"
                            )
                            #expect(
                                !entry.text.contains("\u{2026}"),
                                "\(ctx): ellipsis in '\(entry.text)'"
                            )
                        }
                        let stratDrawn = recordDrawn(in: oc.strategyBuilderView)
                        for entry in stratDrawn {
                            #expect(
                                !entry.isCutOff,
                                "\(ctx) strategy: cut text '\(entry.text)' (needed \(entry.neededSize.width) > avail \(entry.availableSize.width))"
                            )
                        }

                        // 2. Spot row Buy / pill / Sell stand inside table with >= 4 pt air and never overlap.
                        let buyR = try #require(table.spotBuyButtonFrame(), "\(ctx): missing buy button")
                        let sellR = try #require(table.spotSellButtonFrame(), "\(ctx): missing sell button")
                        let strikeR = try #require(table.strikeCellFrame(strike: scenario.targetStrike), "\(ctx): missing strike frame")
                        #expect(buyR.minX >= 4.0 - 0.1, "\(ctx): buy button left \(buyR.minX) < 4")
                        #expect(buyR.maxX <= strikeR.minX - 1.5, "\(ctx): buy button overlaps pill (\(buyR.maxX) > \(strikeR.minX))")
                        #expect(sellR.minX >= strikeR.maxX + 1.5, "\(ctx): sell button overlaps pill (\(sellR.minX) < \(strikeR.maxX))")
                        #expect(sellR.maxX <= table.bounds.width - 4.0 + 0.1, "\(ctx): sell button right \(sellR.maxX) > \(table.bounds.width - 4)")

                        // 3. Column headers sit directly over their figures.
                        let headDrawn = recordDrawn(in: headerView)
                        let callBidFrame = try #require(table.cellFrame(strike: scenario.targetStrike, right: .call, column: .bid))
                        let callAskFrame = try #require(table.cellFrame(strike: scenario.targetStrike, right: .call, column: .ask))
                        let putBidFrame = try #require(table.cellFrame(strike: scenario.targetStrike, right: .put, column: .bid))
                        let putAskFrame = try #require(table.cellFrame(strike: scenario.targetStrike, right: .put, column: .ask))
                        let bidTitle = user.store.localizer.string("options.column.bid")
                        let askTitle = user.store.localizer.string("options.column.ask")
                        let strikeTitle = user.store.localizer.string("options.column.strike")
                        let bidHeaders = headDrawn.filter { $0.text == bidTitle }.sorted { $0.frame.minX < $1.frame.minX }
                        let askHeaders = headDrawn.filter { $0.text == askTitle }.sorted { $0.frame.minX < $1.frame.minX }
                        let strikeHeader = try #require(headDrawn.first { $0.text == strikeTitle })
                        #expect(bidHeaders.count == 2 && askHeaders.count == 2, "\(ctx): expected 2 Bid and 2 Ask headers")
                        if bidHeaders.count == 2 && askHeaders.count == 2 {
                            #expect(bidHeaders[0].frame.midX >= callBidFrame.minX && bidHeaders[0].frame.midX <= callBidFrame.maxX, "\(ctx): call Bid head misaligned")
                            #expect(askHeaders[0].frame.midX >= callAskFrame.minX && askHeaders[0].frame.midX <= callAskFrame.maxX, "\(ctx): call Ask head misaligned")
                            #expect(bidHeaders[1].frame.midX >= putBidFrame.minX && bidHeaders[1].frame.midX <= putBidFrame.maxX, "\(ctx): put Bid head misaligned")
                            #expect(askHeaders[1].frame.midX >= putAskFrame.minX && askHeaders[1].frame.midX <= putAskFrame.maxX, "\(ctx): put Ask head misaligned")
                        }
                        #expect(abs(strikeHeader.frame.midX - strikeR.midX) <= 3.0, "\(ctx): Strike header \(strikeHeader.frame.midX) != \(strikeR.midX)")
                    }
                    if language == .english {
                        print("A159-R2-CASES \(scenario.name): minFullTbl=\(Int(table.minimumTableWidthForFullFigures)) lent=\(String(describing: lentRange)) font12=\(String(describing: font12Range)) font11=\(String(describing: font11Range))")
                    }

                    // 4. Click on Call Ask (buy) and Put Bid (sell) at narrowest width (nominal 260) hits the exact cells,
                    //    and hovering shortened spot buttons reports the full 100-share help text in the tooltip.
                    await setWindowSize(user, width: sidebarW + StrategyBuilderView.paneWidth + 260, height: 700)
                    oc.view.layoutSubtreeIfNeeded()
                    let buyBtnF = try #require(table.spotBuyButtonFrame())
                    let sellBtnF = try #require(table.spotSellButtonFrame())
                    try await user.hover(over: .view(table).part(buyBtnF.midX / table.bounds.width, buyBtnF.midY / table.bounds.height))
                    let buyTip = try #require(table.keyboardView.toolTip, "\(language) \(scenario.name): missing Buy spot tooltip")
                    #expect(buyTip.contains("100"), "\(language) \(scenario.name): Buy tooltip '\(buyTip)' missing 100")
                    try await user.hover(over: .view(table).part(sellBtnF.midX / table.bounds.width, sellBtnF.midY / table.bounds.height))
                    let sellTip = try #require(table.keyboardView.toolTip, "\(language) \(scenario.name): missing Sell spot tooltip")
                    #expect(sellTip.contains("100"), "\(language) \(scenario.name): Sell tooltip '\(sellTip)' missing 100")
                    _ = await oc.clearStrategy()
                    await user.store.market.settled()
                    await user.settle()
                    let callAskF = try #require(table.cellFrame(strike: scenario.targetStrike, right: .call, column: .ask))
                    let putBidF = try #require(table.cellFrame(strike: scenario.targetStrike, right: .put, column: .bid))
                    try await user.click(.view(table).part(callAskF.midX / table.bounds.width, callAskF.midY / table.bounds.height))
                    await user.settle()
                    try await user.click(.view(table).part(putBidF.midX / table.bounds.width, putBidF.midY / table.bounds.height))
                    await user.settle()

                    let legs = oc.viewModel.builder.legs
                    #expect(
                        legs.contains { $0.kind == .option && $0.right == .call && abs(($0.strike ?? 0) - scenario.targetStrike) < 1e-6 && $0.quantity == 1 },
                        "\(language) \(scenario.name): click on Call Ask did not add +1 call at \(scenario.targetStrike); legs=\(legs)"
                    )
                    #expect(
                        legs.contains { $0.kind == .option && $0.right == .put && abs(($0.strike ?? 0) - scenario.targetStrike) < 1e-6 && $0.quantity == -1 },
                        "\(language) \(scenario.name): click on Put Bid did not add -1 put at \(scenario.targetStrike); legs=\(legs)"
                    )
                    _ = await oc.clearStrategy()
                    await user.store.market.settled()
                    await user.settle()
                }
            }
        }
    }

    @Test("Second round: Columns widen once when price gains a digit and stay still when ticking back or scrolling, and wide widths do not move by a point")
    func optionChainColumnsStickyHighWaterAndUnchangedWhenWide() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            let oc = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { oc.viewModel.phase == .chain })
            await user.settle()
            let expId = try #require(oc.viewModel.expiryId)
            let table = oc.chainTableView

            // Wide widths (1000, 1280, 1440 undocked): strategy stays 340 and columns match default geometry to 0.0 pt.
            for winW in [1000, 1280, 1440] as [CGFloat] {
                await setWindowSize(user, width: winW, height: 800)
                oc.view.layoutSubtreeIfNeeded()
                #expect(abs(oc.strategyBuilderView.frame.width - StrategyBuilderView.paneWidth) <= 0.5, "win=\(Int(winW)): strategy width shifted")
                let expected = OptionChainColumnGeometry.resolve(
                    heads: table.columnHeads,
                    tableWidth: table.bounds.width
                )
                let bidColIdx = try #require(table.columnHeads.calls.firstIndex { $0.id == .bid })
                let callBid = try #require(table.cellFrame(strike: 185.0, right: .call, column: .bid))
                let strikeF = try #require(table.strikeCellFrame(strike: 185.0))
                #expect(abs(callBid.minX - expected.callRects[bidColIdx].minX) <= 0.1 && abs(callBid.width - expected.callRects[bidColIdx].width) <= 0.1)
                #expect(abs(strikeF.minX - expected.strikeRect.minX) <= 0.1 && abs(strikeF.width - expected.strikeRect.width) <= 0.1)
            }

            // Narrow width (nominal 260): price grows 0.99 -> 17.27 (widens Bid/Ask once), ticks back to 0.99 (must NOT bounce back).
            await setWindowSize(user, width: KeelMetrics.sidebarDefaultWidth + StrategyBuilderView.paneWidth + 260, height: 700)
            let stickyStrikes = [180.0, 182.5, 185.0, 187.5, 190.0]
            let key = MarketHub.OptionChainKey(symbol: "NVDA", expiry: expId)
            let snapSmall = makeSyntheticChain(symbol: "NVDA", expiryId: expId, strikes: stickyStrikes, spot: 184.35, bidPrice: 0.99, askPrice: 1.01)
            user.store.market.chainReadings[key] = .ready(snapSmall, asOf: user.clock.now)
            oc.syncFromStore()
            await user.settle()
            user.store.market.chainReadings[key] = .ready(snapSmall, asOf: user.clock.now)
            table.rows = OptionChainRows()
            oc.syncFromStore()
            await user.settle()
            let smallWidth = try #require(table.cellFrame(strike: 185.0, right: .call, column: .bid)).width

            let snapBigger = makeSyntheticChain(symbol: "NVDA", expiryId: expId, strikes: stickyStrikes, spot: 184.35, bidPrice: 17.27, askPrice: 17.57)
            user.store.market.chainReadings[key] = .ready(snapBigger, asOf: user.clock.now)
            oc.syncFromStore()
            await user.settle()
            let biggerWidth = try #require(table.cellFrame(strike: 185.0, right: .call, column: .bid)).width
            #expect(biggerWidth > smallWidth, "Expected Bid column to widen when price grew from 0.99 to 17.27 (\(smallWidth) -> \(biggerWidth))")

            user.store.market.chainReadings[key] = .ready(snapSmall, asOf: user.clock.now)
            oc.syncFromStore()
            await user.settle()
            let afterTickBack = try #require(table.cellFrame(strike: 185.0, right: .call, column: .bid)).width
            #expect(abs(afterTickBack - biggerWidth) <= 0.1, "Bid column bounced back from \(biggerWidth) to \(afterTickBack)")

            // Scrolling across a 30-strike chain where only an off-screen strike has a 6-char price (117.27) moves no column.
            let manyStrikes = (0..<30).map { 150.0 + Double($0) * 2.5 }
            let mixedRows = manyStrikes.enumerated().map { idx, strike in
                let p = idx == 0 ? 117.27 : 17.27
                let call = OptionChainQuote(bid: p, ask: p + 0.30, last: p, impliedVolatility: 0.45, delta: 0.5)
                let put = OptionChainQuote(bid: 17.27, ask: 17.57, last: 17.27, impliedVolatility: 0.45, delta: -0.5)
                return OptionChainRow(
                    strike: strike,
                    call: call,
                    put: put,
                    spot: 184.35,
                    expectedMove: 10,
                    callContract: try? Contract.option(underlying: "NVDA", expiry: expId, strike: strike, right: .call),
                    putContract: try? Contract.option(underlying: "NVDA", expiry: expId, strike: strike, right: .put)
                )
            }
            let mixedChain = OptionChain(
                symbol: "NVDA", expiryId: expId, expiryDate: TradeDate(yyyymmdd: expId),
                expiryLabel: "Dec 11", dte: 7, spot: 184.35, impliedVolatility: 0.45, ivRank: 38,
                expectedMove: 10, strikeStep: 2.5, rows: mixedRows
            )
            user.store.market.chainReadings[key] = .ready(OptionChainSnapshot(chain: mixedChain), asOf: user.clock.now)
            oc.syncFromStore()
            await user.settle()
            user.store.market.chainReadings[key] = .ready(OptionChainSnapshot(chain: mixedChain), asOf: user.clock.now)
            table.rows = OptionChainRows()
            oc.syncFromStore()
            await user.settle()
            let bidBeforeScroll = try #require(table.cellFrame(strike: 185.0, right: .call, column: .bid)).width
            try await user.scroll(over: .view(table), down: -400)
            await user.settle()
            let bidAfterScrollUp = try #require(table.cellFrame(strike: 150.0, right: .call, column: .bid)).width
            #expect(abs(bidAfterScrollUp - bidBeforeScroll) <= 0.1, "Scrolling shifted Bid column \(bidBeforeScroll) -> \(bidAfterScrollUp)")
        }
    }

    // MARK: - Third Round: Lazy row assignment (0 unseen rows built on quotes)

    private final class RowBuildCounter: @unchecked Sendable {
        var indices: [Int] = []
        func reset() { indices.removeAll(keepingCapacity: true) }
    }

    @Test("Third round: Assigning 165-strike rows at 804 and 260 builds zero unseen rows on first load, in-view quote, out-of-view quote, and extra-digit quote")
    func lazyOptionChainRowsMakeNoUnseenRowsOnQuotes() async throws {
        let clock = TestClock()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: SimulatedBroker(clock: clock, longExpiry: .nvidia)
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let contract = try #require(CanonicalMarket.contract(for: "NVDA"))
        let expId = LongExpiry.nvidia.expiryId
        _ = await store.loadOptionExpirations(for: contract)
        _ = await store.loadOptionChain(for: contract, expiryId: expId)
        var vm = OptionChainViewModel(environment: try #require(store.optionChainEnvironment(for: contract)))
        let chose = vm.chooseExpiry(expId)
        #expect(chose)
        let baseChain = try #require(vm.chain)
        #expect(baseChain.rows.count == 165)

        func setQuote(strike: Double, bid: Double, ask: Double) {
            var env = vm.environment
            if let snap = env.chains[expId] {
                env.chains[expId] = snap.mapLegs(strike: strike, right: .call) { q in
                    OptionChainQuote(
                        bid: bid, ask: ask, mid: (bid + ask) * 0.5, last: bid, mark: (bid + ask) * 0.5,
                        impliedVolatility: q.impliedVolatility, delta: q.delta, gamma: q.gamma, theta: q.theta,
                        vega: q.vega, openInterest: q.openInterest, volume: q.volume,
                        heldQuantity: q.heldQuantity, hasWorkingOrder: q.hasWorkingOrder,
                        isAdjustedNonStandard: q.isAdjustedNonStandard
                    )
                }
            }
            vm.receive(env)
        }

        for width in [804.0, 260.0] {
            // Reset base chain quotes for clean run at each width.
            var resetEnv = vm.environment
            if let fresh = store.optionChainEnvironment(for: contract)?.chains[expId] {
                resetEnv.chains[expId] = fresh
            }
            vm.receive(resetEnv)

            let table = OptionChainTableView(columnHeads: vm.columnHeads(width: width), rows: OptionChainRows(), theme: .default)
            table.chainIdentity = "NVDA:\(expId)"
            table.frame = CGRect(x: 0, y: 0, width: width, height: 560)
            // Far from every screen: the row under the real pointer would be read as well.
            let away = CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: table.frame.size)
            let window = NSWindow(contentRect: away, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView?.addSubview(table)
            table.layoutSubtreeIfNeeded()

            let counter = RowBuildCounter()

            // 1. First assignment: zero strikeRow calls during assignment.
            let initialRows = vm.rows(width: width).observingRowBuilds { counter.indices.append($0) }
            table.rows = initialRows
            table.autoScrollToSpotIfNeeded(key: "NVDA:\(expId)")
            let firstAssignCalls = counter.indices.count
            #expect(firstAssignCalls == 0, "w=\(Int(width)): first assignment built \(firstAssignCalls) rows before draw")

            // Draw visible viewport once, then pick one in-view strike and one out-of-view strike.
            table.layoutSubtreeIfNeeded()
            table.displayIfNeeded()
            let visible = Set(table.visibleStrikes)
            #expect(visible.count > 5 && visible.count < 40, "w=\(Int(width)): unexpected visible count \(visible.count)")
            let inViewStrike = try #require(visible.sorted().dropFirst(visible.count / 2).first)
            let outOfViewStrike = try #require(baseChain.rows.first { !visible.contains($0.strike) }?.strike)

            // 2. New quote for a strike IN view (same digit count): zero strikeRow calls on assignment.
            setQuote(strike: inViewStrike, bid: 14.25, ask: 14.45)
            counter.reset()
            table.rows = vm.rows(width: width).observingRowBuilds { counter.indices.append($0) }
            let inViewAssignCalls = counter.indices.count
            #expect(inViewAssignCalls == 0, "w=\(Int(width)): in-view quote assignment built \(inViewAssignCalls) rows")

            counter.reset()
            table.displayIfNeeded()
            let inViewDrawBuilt = Set(counter.indices)
            #expect(inViewDrawBuilt.allSatisfy { visible.contains(baseChain.rows[$0].strike) },
                    "w=\(Int(width)): in-view draw materialized unseen rows \(inViewDrawBuilt)")

            // 3. New quote for a strike OUT of view (same digit count): zero strikeRow calls on assignment and zero on draw.
            setQuote(strike: outOfViewStrike, bid: 15.10, ask: 15.30)
            counter.reset()
            table.rows = vm.rows(width: width).observingRowBuilds { counter.indices.append($0) }
            let outOfViewAssignCalls = counter.indices.count
            #expect(outOfViewAssignCalls == 0, "w=\(Int(width)): out-of-view quote assignment built \(outOfViewAssignCalls) rows")

            counter.reset()
            table.displayIfNeeded()
            #expect(counter.indices.isEmpty, "w=\(Int(width)): out-of-view draw materialized \(counter.indices.count) rows")

            // 4. New quote that brings a digit more (out of view -> 117.27, 6 chars): zero strikeRow calls on assignment,
            //    yet widest figure & minimumTableWidth update immediately.
            let minBefore = table.minimumTableWidthForFullFigures
            setQuote(strike: outOfViewStrike, bid: 117.27, ask: 117.57)
            counter.reset()
            table.rows = vm.rows(width: width).observingRowBuilds { counter.indices.append($0) }
            let extraDigitAssignCalls = counter.indices.count
            let minAfter = table.minimumTableWidthForFullFigures
            let figureCheckCalls = counter.indices.count - extraDigitAssignCalls
            #expect(extraDigitAssignCalls == 0, "w=\(Int(width)): extra-digit quote assignment built \(extraDigitAssignCalls) rows")
            #expect(figureCheckCalls == 0, "w=\(Int(width)): querying minimumTableWidthForFullFigures built \(figureCheckCalls) rows")
            #expect(table.figureTexts.priceText == "117.57" || table.figureTexts.priceText == "117.27",
                    "w=\(Int(width)): widest price did not update to 117.xx (got '\(table.figureTexts.priceText)')")
            if width == 260 {
                #expect(minAfter > minBefore, "w=260: expected minimumTableWidth to widen (\(minBefore) -> \(minAfter))")
            }

            print("A159-R3-CALLS w=\(Int(width)): first=\(firstAssignCalls) inView=\(inViewAssignCalls) outOfView=\(outOfViewAssignCalls) extraDigit=\(extraDigitAssignCalls)")
        }

        await store.shutdown()
    }

    private static func currentInstructions() -> UInt64 {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
        }
        return rc == 0 ? info.ri_instructions : 0
    }

    @Test("Third round: Measure ri_instructions for 165-strike assignment at 804 and 260")
    func measureOptionChainAssignmentInstructions() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A159_BENCH"], !outPath.isEmpty else { return }
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, longExpiry: .nvidia)
        let contract = try #require(CanonicalMarket.contract(for: "NVDA"))
        let expId = LongExpiry.nvidia.expiryId
        let expirations = try await broker.optionExpirations(underlying: "NVDA")
        let chainSnap = try await broker.optionChain(underlying: "NVDA", expiryId: expId)
        let spot = chainSnap.spot
        let env = OptionChainEnvironment(
            underlying: contract,
            quote: Quote(symbol: "NVDA", last: spot, bid: spot - 0.01, ask: spot + 0.01),
            expirations: expirations,
            chains: [expId: chainSnap],
            account: nil,
            now: clock.now
        )
        var vm = OptionChainViewModel(environment: env)
        let chose = vm.chooseExpiry(expId)
        #expect(chose)

        var lines: [String] = []
        for width in [804.0, 260.0] {
            let heads = vm.columnHeads(width: width)
            let table = OptionChainTableView(columnHeads: heads, rows: OptionChainRows(), theme: .default)
            table.frame = CGRect(x: 0, y: 0, width: width, height: 560)
            table.layoutSubtreeIfNeeded()
            table.rows = vm.rows(width: width)
            table.autoScrollToSpotIfNeeded(key: "NVDA:\(expId)")

            // Pre-build fresh tables so `[f0, f1]` measures strictly `fresh.rows = vm.rows(width:)`.
            let firstReps = 10
            let freshTables: [OptionChainTableView] = (0..<firstReps).map { _ in
                let fresh = OptionChainTableView(columnHeads: heads, rows: OptionChainRows(), theme: .default)
                fresh.frame = CGRect(x: 0, y: 0, width: width, height: 560)
                fresh.layoutSubtreeIfNeeded()
                return fresh
            }
            let f0 = Self.currentInstructions()
            for fresh in freshTables {
                fresh.rows = vm.rows(width: width)
            }
            let f1 = Self.currentInstructions()
            let firstPerAssign = (f1 &- f0) / UInt64(firstReps)

            // Pre-build 20 quote environments so the timed loop measures strictly `table.rows = vm.rows(width:)`.
            let quoteReps = 20
            var vms: [OptionChainViewModel] = []
            vms.reserveCapacity(quoteReps)
            for turn in 0..<quoteReps {
                var e = env
                let nextBid = 4.60 + Double(turn) * 0.01
                e.chains[expId] = chainSnap.mapLegs(strike: 184, right: .call) { q in
                    OptionChainQuote(
                        bid: nextBid, ask: nextBid + 0.10, mid: nextBid + 0.05, last: nextBid, mark: nextBid + 0.05,
                        impliedVolatility: q.impliedVolatility, delta: q.delta, gamma: q.gamma, theta: q.theta,
                        vega: q.vega, openInterest: q.openInterest, volume: q.volume,
                        heldQuantity: q.heldQuantity, hasWorkingOrder: q.hasWorkingOrder,
                        isAdjustedNonStandard: q.isAdjustedNonStandard
                    )
                }
                var m = OptionChainViewModel(environment: e)
                _ = m.chooseExpiry(expId)
                vms.append(m)
            }

            let q0 = Self.currentInstructions()
            for m in vms {
                table.rows = m.rows(width: width)
            }
            let q1 = Self.currentInstructions()
            let quotePerAssign = (q1 &- q0) / UInt64(quoteReps)

            lines.append("w=\(Int(width)) first_per_assign=\(firstPerAssign) quote_per_assign=\(quotePerAssign)")
        }
        let report = lines.joined(separator: "\n").appending("\n")
        print(report)
        try report.write(toFile: outPath, atomically: false, encoding: .utf8)
    }

    // MARK: - Fourth Round: Expiry strip arrows (28 -> 24 -> 20) and replay track tooltip zero-minute-walk

    @MainActor
    private final class CountingReplayDataSource: ReplayDataSource {
        private let base: any ReplayDataSource
        var curveCalls = 0
        var minuteWalkCalls = 0

        init(base: any ReplayDataSource) {
            self.base = base
        }

        var replaySchedule: SessionSchedule { base.replaySchedule }
        func replayAccount(at moment: ReplayMoment) -> ReplayAccountPoint? { base.replayAccount(at: moment) }
        func replayPositions(at moment: ReplayMoment) -> [Position]? { base.replayPositions(at: moment) }
        func replayQuote(symbol: String, at moment: ReplayMoment) -> Quote? { base.replayQuote(symbol: symbol, at: moment) }
        func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] {
            curveCalls += 1
            return base.replayDayPnLCurve(on: tradeDate, minutes: minutes)
        }
        func replayDayPnLByMinute(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] {
            minuteWalkCalls += 1
            return base.replayDayPnLByMinute(on: tradeDate, minutes: minutes)
        }
        func replayEvents(on tradeDate: TradeDate) -> [ReplayTimelineEvent] { base.replayEvents(on: tradeDate) }
        func replayInterruptions() -> [DateInterval] { base.replayInterruptions() }
        func replayTradeCount(on tradeDate: TradeDate) -> Int { base.replayTradeCount(on: tradeDate) }
    }

    @Test("Fourth round: Expiry strip arrows give way 28 -> 24 -> 20 without losing any expiry across 260..1200, keeping >= 28x28 hit area")
    func expiryArrowsGiveWayInOrderKeepChipCountAndHitTarget() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                let oc = user.controller.tradePageViewController.optionChainViewController
                #expect(await user.waits { oc.viewModel.phase == .chain })
                await user.settle()

                let strip = oc.expiryStripView
                let allChips = oc.viewModel.allExpiryChips()
                let totalCount = allChips.count
                let reqFull = Double(OptionExpiryStripView.requiredChipWidth(for: allChips))
                let reqCompact = Double(OptionExpiryStripView.compactChipWidth(for: allChips))

                func todayCount(at width: Double) -> Int {
                    let room = width - 88
                    let withDays = Int((room / max(1, reqFull)).rounded(.down))
                    let fitting: Int
                    if withDays >= 2 {
                        fitting = withDays
                    } else if totalCount >= 2, room >= 2 * max(1, reqCompact) {
                        fitting = 2
                    } else {
                        fitting = 1
                    }
                    return min(totalCount, fitting)
                }

                var lostCount = 0
                var gainedCount = 0
                var sameCount = 0
                var saw28 = false
                var saw24 = false
                var saw20 = false
                var saw28At260 = false
                var glyph28: CGFloat?
                var glyph24: CGFloat?
                var glyph20: CGFloat?
                var lastArrowW: CGFloat?
                var transitionWidths: Set<Int> = [260, 364, 366, 804, 1200]

                for w in stride(from: 260, through: 1200, by: 2) {
                    let width = Double(w)
                    let before = todayCount(at: width)
                    strip.frame = CGRect(x: 0, y: 0, width: CGFloat(w), height: OptionExpiryStripView.stripHeight)
                    strip.strip = oc.viewModel.expiryStrip(width: width, chipWidth: reqFull, compactChipWidth: reqCompact)
                    strip.layoutSubtreeIfNeeded()

                    let visibleFrames = strip.strip.chips.compactMap { chip -> (OptionExpiryChip, CGRect)? in
                        strip.chipFrame(forExpiryId: chip.id).map { (chip, $0) }
                    }
                    let after = visibleFrames.count
                    #expect(after == strip.strip.chips.count, "\(language) w=\(w): view dropped chips (\(after) != \(strip.strip.chips.count))")
                    if after < before { lostCount += 1 } else if after > before { gainedCount += 1 } else { sameCount += 1 }
                    #expect(after >= before, "\(language) w=\(w): lost expiry (\(before) -> \(after))")

                    if !strip.prevButton.isHidden {
                        let prevHit = strip.prevButton.frame
                        let nextHit = strip.nextButton.frame
                        #expect(prevHit.width >= 28 - 0.1 && prevHit.height >= 28 - 0.1,
                                "\(language) w=\(w): prevButton hit frame \(prevHit.size) < 28x28")
                        #expect(nextHit.width >= 28 - 0.1 && nextHit.height >= 28 - 0.1,
                                "\(language) w=\(w): nextButton hit frame \(nextHit.size) < 28x28")

                        if let firstChip = visibleFrames.first?.1, let lastChip = visibleFrames.last?.1 {
                            #expect(prevHit.maxX <= firstChip.minX + 0.01,
                                    "\(language) w=\(w): prevButton hit \(prevHit.maxX) overlaps first chip \(firstChip.minX)")
                            #expect(nextHit.minX >= lastChip.maxX - 0.01,
                                    "\(language) w=\(w): nextButton hit \(nextHit.minX) overlaps last chip \(lastChip.maxX)")
                        }

                        // Measure visual arrow diameter from the button's visual circle and verify glyph size invariant.
                        let prevVisual = strip.prevArrowVisualFrame
                        let nextVisual = strip.nextArrowVisualFrame
                        let visualW = prevVisual.width
                        #expect(abs(visualW - CGFloat(strip.strip.arrowSize)) <= 0.5,
                                "\(language) w=\(w): visual arrow width \(visualW) != model arrowSize \(strip.strip.arrowSize)")
                        #expect(abs(nextVisual.width - visualW) <= 0.5,
                                "\(language) w=\(w): next visual width \(nextVisual.width) != prev \(visualW)")
                        if abs(visualW - 28) <= 0.5 {
                            saw28 = true
                            glyph28 = strip.prevButton.iconBox
                        }
                        if abs(visualW - 24) <= 0.5 {
                            saw24 = true
                            glyph24 = strip.prevButton.iconBox
                        }
                        if abs(visualW - 20) <= 0.5 {
                            saw20 = true
                            glyph20 = strip.prevButton.iconBox
                        }
                        if w == 260 && abs(visualW - 28) <= 0.5 && after == 1 && strip.strip.showsDays {
                            saw28At260 = true
                        }
                        if let prev = lastArrowW, abs(prev - visualW) > 0.5 {
                            transitionWidths.insert(w)
                            transitionWidths.insert(max(260, w - 2))
                        }
                        lastArrowW = visualW
                    }
                }

                #expect(lostCount == 0, "\(language): lost expiries at \(lostCount) widths")
                #expect(saw28, "\(language): never showed 28-pt arrows")
                #expect(saw24, "\(language): never showed 24-pt arrows")
                #expect(saw20, "\(language): never showed 20-pt arrows")
                #expect(saw28At260, "\(language): w=260 did not show 1 chip with days and 28-pt arrows")
                let g28 = try #require(glyph28)
                let g24 = try #require(glyph24)
                let g20 = try #require(glyph20)
                #expect(abs(g28 - g24) <= 0.01, "\(language): glyph changed between 28 (\(g28)) and 24 (\(g24))")
                // The icon of 16 had to shrink for a circle of 20; that of the prototype is 13 and stands in every button of 20 (A194).
                #expect(g20 == 13 && g24 == 13, "\(language): glyph is \(g20) at 20 and \(g24) at 24")

                // Verify real clicks (including outer apron of 28x28 hit area at 20-pt arrow), keyboard stepping, and VoiceOver.
                let w20 = Int((2 * reqCompact + OptionExpiryStripMetrics.arrowDeduction(arrowSize: 20)).rounded(.up))
                strip.frame = CGRect(x: 0, y: 0, width: CGFloat(w20), height: OptionExpiryStripView.stripHeight)
                strip.strip = oc.viewModel.expiryStrip(width: Double(w20), chipWidth: reqFull, compactChipWidth: reqCompact)
                strip.layoutSubtreeIfNeeded()
                #expect(strip.strip.arrowSize == 20 && strip.strip.chips.count == 2 && !strip.strip.showsDays)
                #expect(strip.nextButton.frame.width >= 28 && strip.nextButton.frame.height >= 28)
                // Click in the outer 2-pt apron of nextButton (outside its 20-pt visual circle, still inside its 28x28 hit rect).
                let firstChipBefore = strip.strip.chips.first?.id
                let apronSpot = Spot.view(strip.nextButton).part(0.95, 0.5)
                try await user.click(apronSpot)
                await user.settle()
                // Note: live layout restores strip to window width after syncViews; verify scrolling moved first expiry forward.
                #expect(oc.viewModel.expiryStrip(width: Double(w20), chipWidth: reqFull, compactChipWidth: reqCompact).chips.first?.id != firstChipBefore,
                        "\(language): clicking outer apron of 28x28 hit target at 20-pt arrow did not scroll expiries")

                // Keyboard arrow stepping and VoiceOver children still work cleanly.
                let beforeKeyExpiry = oc.viewModel.expiryId
                _ = await oc.handleChainKey(KeyInputEvent(key: .arrowRight))
                #expect(oc.viewModel.expiryId != beforeKeyExpiry, "\(language): Right arrow key did not step expiry")
                let voKids = strip.accessibilityChildren() ?? []
                #expect(voKids.contains { ($0 as AnyObject) === strip.prevButton }, "\(language): prevButton missing from VoiceOver")
                #expect(voKids.contains { ($0 as AnyObject) === strip.nextButton }, "\(language): nextButton missing from VoiceOver")

                // At every transition width: no cut text and re-layout produces identical frames (no jumping at a width).
                for w in transitionWidths.sorted() {
                    let width = Double(w)
                    strip.frame = CGRect(x: 0, y: 0, width: CGFloat(w), height: OptionExpiryStripView.stripHeight)
                    strip.strip = oc.viewModel.expiryStrip(width: width, chipWidth: reqFull, compactChipWidth: reqCompact)
                    strip.layoutSubtreeIfNeeded()
                    let firstPass = strip.strip.chips.compactMap { strip.chipFrame(forExpiryId: $0.id) }
                    let firstPrev = strip.prevButton.frame
                    let firstNext = strip.nextButton.frame
                    for entry in recordDrawn(in: strip) {
                        #expect(!entry.isCutOff, "\(language) transition w=\(w): cut '\(entry.text)'")
                    }
                    strip.needsLayout = true
                    strip.layoutSubtreeIfNeeded()
                    let secondPass = strip.strip.chips.compactMap { strip.chipFrame(forExpiryId: $0.id) }
                    #expect(firstPass == secondPass, "\(language) transition w=\(w): chips jumped on re-layout")
                    #expect(strip.prevButton.frame == firstPrev && strip.nextButton.frame == firstNext,
                            "\(language) transition w=\(w): arrows jumped on re-layout")
                }

                print("A159-R4-SWEEP \(language) fullW=\(Int(reqFull)) compactW=\(Int(reqCompact)) total=\(totalCount) same=\(sameCount) gained=\(gainedCount) lost=\(lostCount) saw28=\(saw28) saw24=\(saw24) saw20=\(saw20) saw28At260=\(saw28At260)")
            }
        }
    }

    @Test("Fourth round: Replay track keeps default sentence and walks zero day minutes across 500 quotes when pointer is elsewhere")
    func replayTrackToolTipWaitsForPointerAndWalksZeroMinutesOver500Quotes() async throws {
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            let bar = user.controller.tradePageViewController.replayTimelineBarView
            #expect(await user.waits { !bar.trackView.isHidden && bar.viewModel.isDayPnLKnown })

            // Move pointer away from the replay track (top of chart canvas).
            let chart = user.controller.tradePageViewController.chartCanvasView
            try await user.hover(over: Spot.view(chart).part(0.5, 0.2))

            let expectedDefaultTip = user.store.localizer.string("replayBar.trackTip")
            #expect(bar.trackView.toolTip == expectedDefaultTip,
                    "Expected default track tooltip '\(expectedDefaultTip)', got '\(bar.trackView.toolTip ?? "nil")'")

            // VoiceOver still reports Day P&L from viewModel.formattedDayPnL.
            let vo = (bar.trackView.accessibilityValue() as? String) ?? ""
            #expect(vo.contains(bar.viewModel.formattedDayPnL),
                    "Track VoiceOver '\(vo)' missing Day P&L '\(bar.viewModel.formattedDayPnL)'")

            // Count every call to trackText and replayDayPnLByMinute across 500 live quotes with pointer elsewhere.
            let origTrackText = bar.trackView.trackText
            var trackTextCalls = 0
            bar.trackView.trackText = { minute in
                trackTextCalls += 1
                return origTrackText(minute)
            }
            let origSource = try #require(user.store.replayEngine.source)
            let spySource = CountingReplayDataSource(base: origSource)
            user.store.replayEngine.source = spySource
            defer {
                bar.trackView.trackText = origTrackText
                user.store.replayEngine.source = origSource
            }

            let broker = try #require(user.store.broker as? SimulatedBroker)
            let startCurves = spySource.curveCalls
            for _ in 0..<500 {
                let beforeCurve = spySource.curveCalls
                await broker.stepTick()
                await user.store.flushBrokerEvents(cycles: 2)
                user.clock.advance(by: .milliseconds(250))
                // A busy Mac may need more than a few turns until the bar has this quote.
                let latest = ContinuousClock.now + .seconds(5)
                while spySource.curveCalls == beforeCurve, ContinuousClock.now < latest {
                    await Task.yield()
                }
                bar.layoutSubtreeIfNeeded()
            }
            let deliveredUpdates = spySource.curveCalls - startCurves
            print("A159-R4-REPLAY-500 deliveredUpdates=\(deliveredUpdates) trackTextCalls=\(trackTextCalls) minuteWalkCalls=\(spySource.minuteWalkCalls)")
            #expect(deliveredUpdates >= 500, "Expected >= 500 replay bar updates from 500 quotes, got \(deliveredUpdates)")
            #expect(trackTextCalls == 0, "Expected 0 trackText calls over 500 quotes with pointer elsewhere, got \(trackTextCalls)")
            #expect(spySource.minuteWalkCalls == 0, "Expected 0 replayDayPnLByMinute calls over 500 quotes with pointer elsewhere, got \(spySource.minuteWalkCalls)")
            #expect(bar.trackView.toolTip == expectedDefaultTip,
                    "Track tooltip changed while pointer elsewhere: '\(bar.trackView.toolTip ?? "nil")'")

            // When pointer enters/moves onto the track, hover tooltip computes trackText; when it leaves, back to the one sentence.
            let tr = bar.trackView.trackRect
            let liveX = tr.minX + CGFloat(bar.viewModel.playheadX) - 2
            let onTrack = Spot.view(bar.trackView).part(
                max(tr.minX + 2, liveX) / bar.trackView.bounds.width,
                (tr.minY + 1) / bar.trackView.bounds.height
            )
            try await user.hover(over: onTrack)
            #expect(trackTextCalls > 0, "Hovering over track did not call trackText")
            let hoverTip = try #require(bar.trackView.toolTip)
            #expect(hoverTip.contains("ET") && hoverTip.contains("Day P&L") && hoverTip.contains(expectedDefaultTip),
                    "Hover tooltip missing minute/P&L/default sentence: '\(hoverTip)'")

            // Resting on track while a quote arrives refreshes hover tooltip cleanly.
            let callsBeforeRestQuote = trackTextCalls
            let curveBeforeRest = spySource.curveCalls
            await broker.stepTick()
            await user.store.flushBrokerEvents(cycles: 2)
            user.clock.advance(by: .milliseconds(250))
            for _ in 0..<20 where spySource.curveCalls == curveBeforeRest {
                await Task.yield()
            }
            bar.layoutSubtreeIfNeeded()
            #expect(trackTextCalls > callsBeforeRestQuote, "Resting pointer on track did not refresh tooltip on quote")

            // Moving pointer off the track restores the single sentence and stops walking minutes on further quotes.
            try await user.hover(over: Spot.view(chart).part(0.5, 0.2))
            #expect(bar.trackView.toolTip == expectedDefaultTip,
                    "Tooltip did not reset on mouseExited: '\(bar.trackView.toolTip ?? "nil")'")
            let callsAfterExit = trackTextCalls
            let walkAfterExit = spySource.minuteWalkCalls
            for _ in 0..<10 {
                let beforeCurve = spySource.curveCalls
                await broker.stepTick()
                await user.store.flushBrokerEvents(cycles: 2)
                user.clock.advance(by: .milliseconds(250))
                for _ in 0..<20 where spySource.curveCalls == beforeCurve {
                    await Task.yield()
                }
                bar.layoutSubtreeIfNeeded()
            }
            #expect(trackTextCalls == callsAfterExit, "trackText called after pointer left track")
            #expect(spySource.minuteWalkCalls == walkAfterExit, "replayDayPnLByMinute called after pointer left track")
        }
    }
}
