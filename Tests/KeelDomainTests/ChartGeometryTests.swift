import Foundation
import Testing
@testable import KeelDomain

@Suite("KeelDomain T04 — Chart Geometry, Peek Rail, Grid Layout, and Patterns")
struct ChartGeometryTests {

    // MARK: - Deterministic Synthetic Bar Generator (`HOURS-SPEC.md` 5-session schedule)

    private static func hashUnit(_ seed: Int, _ step: Int) -> Double {
        var x = UInt32(truncatingIfNeeded: seed &* 0x9E37_79B1)
            ^ UInt32(truncatingIfNeeded: (step &+ 0x632B_E5AB) &* 0x85EB_CA6B)
        x ^= x >> 15
        x &*= 0x2C1B_3C6D
        x ^= x >> 12
        x &*= 0x297A_2D39
        x ^= x >> 15
        return Double(x) / 4_294_967_296.0
    }

    private static func makeSyntheticBars(
        count: Int,
        interval: BarInterval = .minute5,
        basePrice: Double = 180.0,
        seed: Int = 1,
        includeExtendedHours: Bool = true,
        endDayOffset: Int = 0,
        endMinuteET: Int = 832,
        schedule: SessionSchedule = .usEquities
    ) -> [Bar] {
        guard count > 0 else { return [] }

        struct Slot {
            let timestamp: Date
            let session: SessionKind
            let tradeDayOffset: Int
            let durationMinutes: Int
        }

        var slots: [Slot] = []
        if interval.isIntraday {
            let stepMinutes = max(1, (interval.durationSeconds ?? 300) / 60)
            var tradeDayCursor = endDayOffset
            var guardDays = 0
            while slots.count < count && guardDays < 400 {
                let td = TradeDate(mockDayOffset: tradeDayCursor)
                if schedule.isTradingDay(td) {
                    var daySlots: [Slot] = []
                    for seg in schedule.segments(for: td) where seg.kind != .closed {
                        if !includeExtendedHours && seg.kind != .regular {
                            continue
                        }
                        var linearMin = seg.start.linearMinute
                        let segEndLinear = seg.end.linearMinute
                        while linearMin < segEndLinear {
                            // Split at midnight so intraday bars never straddle 00:00 ET, matching `DATA-KIT` & `KC.CUTS`.
                            let dayIndex = linearMin >= 0 ? (linearMin / 1_440) : ((linearMin - 1_439) / 1_440)
                            let nextMidnight = (dayIndex + 1) * 1_440
                            let cutEnd = min(segEndLinear, nextMidnight)
                            let actualEnd = min(linearMin + stepMinutes, cutEnd)

                            let calendarDate = TradeDate(epochDay: dayIndex)
                            let minuteOfDay = linearMin - dayIndex * 1_440
                            let endCalendar = TradeDate(mockDayOffset: endDayOffset)
                            let endLinear = endCalendar.epochDay * 1_440 + endMinuteET

                            if linearMin <= endLinear {
                                let ts = calendarDate.easternDate(minuteOfDay: minuteOfDay)
                                daySlots.append(
                                    Slot(
                                        timestamp: ts,
                                        session: seg.kind,
                                        tradeDayOffset: tradeDayCursor,
                                        durationMinutes: max(1, actualEnd - linearMin)
                                    )
                                )
                            }
                            linearMin = actualEnd
                        }
                    }
                    slots = daySlots + slots
                }
                tradeDayCursor -= 1
                guardDays += 1
            }
            if slots.count > count {
                slots = Array(slots.suffix(count))
            }
        } else {
            var dayCursor = endDayOffset
            while slots.count < count {
                let d = TradeDate(mockDayOffset: dayCursor)
                if schedule.isTradingDay(d) {
                    let include: Bool
                    switch interval {
                    case .day1:
                        include = true
                    case .week1:
                        include = (d.weekday == .monday)
                    case .month1:
                        include = (d.day <= 3 && (d.day == 1 || d.weekday == .monday))
                    default:
                        include = true
                    }
                    if include {
                        slots.append(
                            Slot(
                                timestamp: d.easternDate(minuteOfDay: 570),
                                session: .regular,
                                tradeDayOffset: dayCursor,
                                durationMinutes: 390
                            )
                        )
                    }
                }
                dayCursor -= 1
            }
            slots.reverse()
        }

        let dp = basePrice < 2.0 ? 4 : 2
        let factor = pow(10.0, Double(dp))
        func roundPrice(_ v: Double) -> Double {
            (v * factor).rounded() / factor
        }

        var price = basePrice
        return slots.enumerated().map { idx, slot in
            let quiet = slot.session == .regular ? 1.0 : 0.4
            let scale = 0.0022 * (Double(slot.durationMinutes) / 5.0).squareRoot() * quiet
            let open = roundPrice(idx > 0 ? price : basePrice)
            let drift = (hashUnit(seed, idx) - 0.5 + 0.06 * sin(Double(idx) / 23.0 + Double(seed))) * scale * 2.0
            let close = roundPrice(max(0.0001, open * (1.0 + drift)))
            let high = roundPrice(max(open, close) * (1.0 + hashUnit(seed + 1, idx) * scale * 0.8))
            let low = roundPrice(max(0.0001, min(open, close) * (1.0 - hashUnit(seed + 2, idx) * scale * 0.8)))
            let volWeight = slot.session == .regular ? 1.4 : 0.18
            let volume = Int((4_200.0 * Double(slot.durationMinutes) * volWeight * (0.6 + 0.8 * hashUnit(seed + 4, idx))).rounded())
            price = close
            return Bar(
                timestamp: slot.timestamp,
                open: open,
                high: high,
                low: low,
                close: close,
                volume: volume,
                interval: interval,
                session: slot.session.rawValue,
                tradeDayOffset: slot.tradeDayOffset
            )
        }
    }

    private static func assertFrameIsClean(_ frame: ChartFrame, bars: [Bar], options: ChartFrameOptions) {
        let scalars: [Double] = [
            frame.box.x, frame.box.y, frame.box.width, frame.box.height,
            frame.plot.x, frame.plot.y, frame.plot.width, frame.plot.height,
            frame.step, frame.barWidth, frame.minPrice, frame.maxPrice, frame.baseY,
            frame.highMark.x, frame.highMark.y, frame.highMark.price,
            frame.lowMark.x, frame.lowMark.y, frame.lowMark.price,
            frame.lastMark.x, frame.lastMark.y, frame.lastMark.price
        ]
        #expect(scalars.allSatisfy { $0.isFinite })
        if let vol = frame.volumeBox {
            #expect([vol.x, vol.y, vol.width, vol.height].allSatisfy { $0.isFinite })
        }

        let pathStrings: [String] = [
            frame.paths.upBody, frame.paths.downBody, frame.paths.upWick, frame.paths.downWick,
            frame.paths.volUp, frame.paths.volDown, frame.paths.line, frame.paths.area
        ] + Array(frame.paths.ma.values)
        for path in pathStrings {
            #expect(!path.contains("NaN"))
            #expect(!path.contains("Infinity"))
            #expect(!path.contains("inf"))
            #expect(!path.contains("nil"))
        }

        // Requested MA keys always exist (`KC-10`), even when 0 bars are passed.
        for period in options.movingAverages where period > 0 {
            #expect(frame.paths.ma[period] != nil)
        }

        guard frame.box.width >= 1.0, frame.box.height >= 1.0 else { return }

        #expect(frame.maxPrice > frame.minPrice)
        #expect(frame.y(forPrice: frame.maxPrice) < frame.y(forPrice: frame.minPrice))

        // Scale inverse within 0.01 pt across the plot and outside it.
        for py in [frame.plot.minY, frame.plot.minY + 0.37, frame.plot.minY + frame.plot.height / 3.0, frame.plot.maxY, frame.plot.maxY + 40.0] {
            let roundTripY = frame.y(forPrice: frame.price(atY: py))
            #expect(abs(roundTripY - py) <= 0.01)
        }

        // Y-ticks never closer than 28 pt and at least ~7 pt from top/bottom plot edges.
        for idx in frame.yTicks.indices {
            let tick = frame.yTicks[idx]
            #expect(tick.y.isFinite && tick.price.isFinite)
            #expect(abs(tick.y - frame.y(forPrice: tick.price)) <= 0.06)
            #expect(tick.y >= frame.plot.minY + 6.9)
            #expect(tick.y <= frame.plot.maxY - 6.9)
            if idx > 0 {
                #expect(frame.yTicks[idx - 1].y - tick.y >= ChartGeometry.minPriceTickGap - 1e-6)
            }
        }

        // X-ticks never closer than 64 pt and fitted inside plot margins.
        for idx in frame.xTicks.indices {
            let tick = frame.xTicks[idx]
            let edge = max(ChartGeometry.minTimeEdgeInset, Double(tick.label.count) * 3.3) - 0.06
            #expect(tick.x >= frame.plot.minX + edge)
            #expect(tick.x <= frame.plot.maxX - edge)
            if idx > 0 {
                #expect(tick.x - frame.xTicks[idx - 1].x >= ChartGeometry.minTimeTickGap - 1e-6)
            }
        }

        if bars.isEmpty {
            #expect(frame.visibleCount == 0)
            #expect(frame.fromIndex == 0 && frame.toIndex == -1)
            #expect(frame.barIndex(atX: frame.plot.minX + 10.0) == -1)
            #expect(frame.highMark.index == -1 && frame.lowMark.index == -1 && frame.lastMark.index == -1)
            #expect(pathStrings.allSatisfy { $0.isEmpty })
            return
        }

        // Bar slot mapping, doji >= 1 pt height, wick clipping, and MA clipping above volume strip.
        for i in frame.fromIndex...frame.toIndex {
            let cx = frame.x(forBarAt: i)
            #expect(frame.barIndex(atX: cx) == i)
            #expect(frame.barIndex(atX: cx - frame.step * 0.49) == i)
            #expect(frame.barIndex(atX: cx + frame.step * 0.49) == i)
        }
        #expect(frame.barIndex(atX: frame.plot.minX - 10_000.0) == frame.fromIndex)
        #expect(frame.barIndex(atX: frame.plot.maxX + 10_000.0) == frame.toIndex)

        if options.mode == .candles {
            let bodies = frame.paths.upBodies + frame.paths.downBodies
            // A candle narrower than three points is a line from its low to its high (`A119`).
            #expect(bodies.count == (frame.step < 3 ? 0 : frame.visibleCount))
            if frame.step < 3 { #expect((frame.paths.upWicks + frame.paths.downWicks).count == frame.visibleCount) }
            for body in bodies {
                #expect(body.height >= 1.0 - 1e-6)
                #expect(abs(body.width - ChartGeometry.round1(frame.barWidth)) <= 0.06)
                #expect(body.y >= frame.plot.minY - 0.1 && body.maxY <= frame.plot.maxY + 0.1)
            }
        } else {
            #expect(frame.paths.upBody.isEmpty && frame.paths.downBody.isEmpty)
        }

        for volBar in frame.paths.volumeUpBars + frame.paths.volumeDownBars {
            if let vol = frame.volumeBox {
                #expect(volBar.y >= vol.minY - 0.1 && volBar.maxY <= vol.maxY + 0.1)
                #expect(volBar.y >= frame.plot.maxY - 0.1)
            }
        }

        for segments in frame.paths.maPolylines.values {
            for poly in segments {
                for pt in poly {
                    #expect(pt.y >= frame.plot.minY - 0.1 && pt.y <= frame.plot.maxY + 0.1)
                }
            }
        }
    }

    // MARK: - 1. Frame Invariants Across 0 / 1 / 2 / 30 / 400 Bars

    @Test("0, 1, 2, 30, and 400-bar frames produce finite non-NaN geometry, non-overlapping Y/X ticks, and clipped MAs")
    func frameInvariantsAcrossBarCountsAndBoxes() {
        let boxes = [
            ChartBox(x: 40, y: 60, width: 900, height: 460),
            ChartBox(x: 0, y: 0, width: 320, height: 180),
            ChartBox(x: 12.5, y: 7.25, width: 1403, height: 811),
            ChartBox(x: 5, y: 5, width: 40, height: 22),
            ChartBox(x: 0, y: 0, width: 0, height: 0)
        ]

        for n in [0, 1, 2, 30, 400] {
            let bars = Self.makeSyntheticBars(count: n, interval: .minute5, basePrice: 184.35, seed: 7)
            for box in boxes {
                let candleOpts = ChartFrameOptions(
                    movingAverages: [20, 50],
                    mode: .candles,
                    interval: .minute5
                )
                let candleFrame = ChartGeometry.frame(bars: bars, box: box, options: candleOpts)
                Self.assertFrameIsClean(candleFrame, bars: bars, options: candleOpts)

                let lineOpts = ChartFrameOptions(
                    movingAverages: [20],
                    mode: .line,
                    previousClose: 181.20,
                    interval: .minute5
                )
                let lineFrame = ChartGeometry.frame(bars: bars, box: box, options: lineOpts)
                Self.assertFrameIsClean(lineFrame, bars: bars, options: lineOpts)
            }
        }

        // Flat-price series (dojis at 0, 0.5, 180, 6800) and extreme single-bar spike
        let standardBox = ChartBox(x: 40, y: 60, width: 900, height: 460)
        for flatPrice in [0.0, 0.5, 180.0, 6_800.0] {
            let baseBars = Self.makeSyntheticBars(count: 30, basePrice: max(1.0, flatPrice))
            let flatBars = baseBars.map { b in
                Bar(timestamp: b.timestamp, open: flatPrice, high: flatPrice, low: flatPrice, close: flatPrice, volume: b.volume, interval: b.interval, session: b.session, tradeDayOffset: b.tradeDayOffset)
            }
            let f = ChartGeometry.frame(bars: flatBars, box: standardBox)
            Self.assertFrameIsClean(f, bars: flatBars, options: ChartFrameOptions())
            #expect(f.paths.upBodies.allSatisfy { abs($0.height - 1.0) <= 1e-6 })
            let midY = (f.y(forPrice: f.maxPrice) + f.y(forPrice: f.minPrice)) / 2.0
            #expect(abs(f.y(forPrice: flatPrice) - midY) <= 0.02)
        }

        var spikeBars = Self.makeSyntheticBars(count: 60, basePrice: 180.0, seed: 11)
        let mid = 30
        let spiked = spikeBars[mid]
        spikeBars[mid] = Bar(
            timestamp: spiked.timestamp,
            open: spiked.open,
            high: spiked.high * 3.2,
            low: spiked.low,
            close: spiked.close,
            volume: spiked.volume,
            interval: spiked.interval,
            session: spiked.session,
            tradeDayOffset: spiked.tradeDayOffset
        )
        let spikeFrame = ChartGeometry.frame(
            bars: spikeBars,
            box: standardBox,
            options: ChartFrameOptions(includePrices: [150.0, 620.0])
        )
        Self.assertFrameIsClean(spikeFrame, bars: spikeBars, options: ChartFrameOptions(includePrices: [150.0, 620.0]))
        #expect(spikeFrame.highMark.index == mid)
        #expect(spikeFrame.minPrice < 150.0 && spikeFrame.maxPrice > 620.0)

        // Multi-day 15m bars produce HOURS-SPEC session bands (early, overnight, pre, after) and 8:00 PM ET trade-date separators
        let multiDay15m = Self.makeSyntheticBars(count: 220, interval: .minute15, basePrice: 184.0)
        let f15 = ChartGeometry.frame(
            bars: multiDay15m,
            box: ChartBox(x: 0, y: 0, width: 1_400, height: 420),
            options: ChartFrameOptions(interval: .minute15)
        )
        #expect(!f15.bands.isEmpty)
        #expect(f15.bands.contains { $0.session == .early })
        #expect(f15.bands.contains { $0.session == .overnight })
        #expect(f15.bands.contains { $0.session == .pre })
        #expect(!f15.separators.isEmpty)
        for sep in f15.separators {
            let idx = f15.barIndex(atX: sep.x + f15.step / 2.0)
            let wall = EasternWallTime(date: multiDay15m[idx].timestamp)
            #expect(wall.minuteOfDay == 1_200 || wall.minuteOfDay == 1_080)
        }
    }

    // MARK: - 2. LevelSpreader & Peek 24 pt Leader Rail De-Collision (36 pt Min Pitch)

    @Test("LevelSpreader PAVA de-collides chart lines and Peek 24 pt leader rail entries with >= 36 pt pitch")
    func levelSpreaderAndPeekRailDeCollision() {
        // 1D PAVA centering and perturbation optimality
        let cluster = LevelSpreader.spread([10.0, 11.0, 12.0], minGap: 20.0)
        #expect(cluster.count == 3)
        #expect(abs(cluster[0] - (-9.0)) < 1e-9)
        #expect(abs(cluster[1] - 11.0) < 1e-9)
        #expect(abs(cluster[2] - 31.0) < 1e-9)

        let unsorted = LevelSpreader.spread([50.0, 10.0, 12.0], minGap: 20.0)
        #expect(unsorted[1] < unsorted[2] && unsorted[2] < unsorted[0])
        #expect(abs(unsorted[2] - unsorted[1] - 20.0) < 1e-9)
        #expect(abs(unsorted[0] - 50.0) < 1e-9)

        let bounded = LevelSpreader.spread([2.0, 3.0, 96.0, 99.0], minGap: 10.0, bounds: 0.0...100.0)
        #expect(bounded.min() ?? -1 >= -1e-9)
        #expect(bounded.max() ?? 101 <= 100.0 + 1e-9)
        for i in 1..<bounded.count {
            #expect(bounded[i] - bounded[i - 1] >= 10.0 - 1e-9)
        }

        // Chart horizontal price levels (`20 pt` default gap + above/below pinning)
        let bars = Self.makeSyntheticBars(count: 120, interval: .minute5, basePrice: 184.35, seed: 2)
        let mainBox = ChartBox(x: 0, y: 0, width: 840, height: 360)
        let mainFrame = ChartGeometry.frame(bars: bars, box: mainBox)
        let last = mainFrame.lastMark.price
        let chartLevels = [
            ChartPriceLevel(id: "avg", price: last * 0.999, label: "Avg", kind: .averageCost),
            ChartPriceLevel(id: "o1", price: last * 1.0004, label: "Order 1", kind: .order),
            ChartPriceLevel(id: "o2", price: last * 1.0006, label: "Order 2", kind: .order),
            ChartPriceLevel(id: "alert", price: last * 1.0005, label: "Alert", kind: .alert),
            ChartPriceLevel(id: "below", price: last * 0.5, label: "Far low", kind: .order),
            ChartPriceLevel(id: "above", price: last * 2.0, label: "Far high", kind: .alert)
        ]
        let placedLevels = ChartGeometry.levels(in: mainFrame, items: chartLevels, minGap: 20.0)
        #expect(placedLevels.count == chartLevels.count)
        let sortedLabelYs = placedLevels.map(\.labelY).sorted()
        for i in 1..<sortedLabelYs.count {
            #expect(sortedLabelYs[i] - sortedLabelYs[i - 1] >= 20.0 - 0.11)
        }
        #expect(placedLevels[4].offRange == .below && abs(placedLevels[4].y - mainFrame.plot.maxY) <= 0.1)
        #expect(placedLevels[5].offRange == .above && abs(placedLevels[5].y - mainFrame.plot.minY) <= 0.1)

        // Peek 24 pt leader rail de-collision (`PANEL.md` §2 region 4a & §W.4):
        // Simulate compressed 1Y NVDA scale where all 4 levels cluster in the bottom fifth of the 320×178 plot,
        // plus a duplicate-price pair (two entries at 172.00) including a 3-line stop consequence entry.
        let bars1Y = Self.makeSyntheticBars(count: 252, interval: .day1, basePrice: 180.0, seed: 5).enumerated().map { idx, b -> Bar in
            // Widen 1Y high up to ~380 so 172..190 clusters tightly near the plot bottom.
            let boost = idx == 120 ? 200.0 : 0.0
            return Bar(timestamp: b.timestamp, open: b.open, high: b.high + boost, low: b.low, close: b.close, volume: b.volume, interval: .day1)
        }
        let peekGeom = PeekStageGeometry.standard
        #expect(peekGeom.plot == ChartBox(x: 0, y: 26, width: 320, height: 178))
        #expect(peekGeom.leaderCorridorWidth == 24.0)
        #expect(peekGeom.knotX == 344.0)
        #expect(peekGeom.railWidth == 138.0)

        let peekFrame = ChartGeometry.frame(
            bars: bars1Y,
            box: peekGeom.plot,
            options: ChartFrameOptions(
                showVolume: false,
                padTop: 8,
                padBottom: 8,
                includePrices: [190.00, 184.35, 176.20, 172.00],
                gapRight: 0,
                mode: .line
            )
        )

        let railInputs: [PeekRailLevel] = [
            PeekRailLevel(
                id: "stop",
                price: 172.00,
                priceText: "172.00",
                tone: .down,
                label: "Sell stop \u{00D7} 600",
                line2: "6.7% below \u{00B7} held at IB",
                line3: "\u{2212}2,520.00 against cost",
                line3Tone: .down
            ),
            PeekRailLevel(
                id: "last",
                price: 184.35,
                priceText: "184.35",
                tone: .last,
                label: "Last",
                line2: "Regular \u{00B7} 1:52 PM"
            ),
            PeekRailLevel(
                id: "alert-high",
                price: 190.00,
                priceText: "190.00",
                tone: .warn,
                label: "Alert",
                line2: "3.1% above",
                iconName: "bell"
            ),
            PeekRailLevel(
                id: "avg",
                price: 176.20,
                priceText: "176.20",
                tone: .avg,
                label: "Average cost",
                line2: "600 shares"
            ),
            PeekRailLevel(
                id: "dup-alert",
                price: 172.00,
                priceText: "172.00",
                tone: .warn,
                label: "Alert",
                line2: "6.7% below"
            )
        ]

        let railLayout = LevelSpreader.layoutPeekRail(entries: railInputs, in: peekFrame, geometry: peekGeom)
        #expect(!railLayout.isCapacityExceeded)
        #expect(railLayout.entries.count == 5)
        // Sorted highest price first; ties at 172.00 keep input order ("stop" then "dup-alert") and share lineY.
        #expect(railLayout.entries.map(\.id) == ["alert-high", "last", "avg", "stop", "dup-alert"])
        #expect(railLayout.entries[3].lineY == railLayout.entries[4].lineY)

        for i in 0..<railLayout.entries.count {
            let entry = railLayout.entries[i]
            #expect(entry.leaderWidth == 24.0)
            #expect(entry.knotX == 344.0)
            #expect(entry.leaderPath.hasPrefix("M320 "))
            #expect(entry.leaderPath.contains("C332 "))
            #expect(entry.top >= peekGeom.railMinTop - 0.11)
            #expect(entry.bottom <= peekGeom.railMaxBottom + 0.11)
            #expect(!entry.exceedsCharacterBudget)

            if i > 0 {
                let prev = railLayout.entries[i - 1]
                let pitch = entry.top - prev.top
                let edgeGap = entry.top - prev.bottom
                #expect(pitch >= 36.0 - 0.11)
                #expect(edgeGap >= 5.0 - 0.11)
                if prev.level.hasThirdLine {
                    #expect(pitch >= 51.0 - 0.11)
                }
            }
        }

        // Horizontal marker/vline tag de-collision (4 pt minimum gap + bent stem flag)
        let tags = [
            HorizontalAxisTag(id: "strike", label: "Strike 185", anchorX: 150.0),
            HorizontalAxisTag(id: "be", label: "Breakeven 191.83", anchorX: 162.0),
            HorizontalAxisTag(id: "today", label: "Today 184.35", anchorX: 146.0)
        ]
        let placedTags = LevelSpreader.spreadHorizontalTags(tags, minGap: 4.0, minX: 0.0, maxX: 320.0)
        #expect(placedTags.count == 3)
        let sortedTags = placedTags.sorted { $0.leftX < $1.leftX }
        for i in 0..<sortedTags.count {
            #expect(sortedTags[i].leftX >= -0.11 && sortedTags[i].rightX <= 320.11)
            if i > 0 {
                #expect(sortedTags[i].leftX - sortedTags[i - 1].rightX >= 4.0 - 0.2)
            }
        }
        #expect(placedTags.contains { $0.needsBentStem })
    }

    // MARK: - 3. 1–16 Multi-Chart Grid & Lens Coverage

    @Test("1–16 multi-chart GridLayout and Lens tile boxes without gaps, overlaps, or focus drop")
    func multiChartGridAndLensCoverage() throws {
        let expectedShapes: [Int: (cols: Int, rows: Int)] = [
            1: (1, 1), 2: (2, 1), 3: (3, 1), 4: (2, 2),
            5: (3, 2), 6: (3, 2), 7: (3, 3), 8: (3, 3), 9: (3, 3),
            10: (4, 3), 11: (4, 3), 12: (4, 3),
            13: (4, 4), 14: (4, 4), 15: (4, 4), 16: (4, 4)
        ]

        let boxes = [
            ChartBox(x: 0, y: 0, width: 1_440, height: 900),
            ChartBox(x: 240, y: 60, width: 1_180, height: 820),
            ChartBox(x: 13, y: 7, width: 997, height: 601),
            ChartBox(x: 10.5, y: 20.25, width: 800.5, height: 500.75)
        ]

        func assertExactTiling(_ cells: [CellRect], box: ChartBox, gap: Double) {
            for i in 0..<cells.count {
                for j in (i + 1)..<cells.count {
                    let a = cells[i]
                    let b = cells[j]
                    let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX) > 1e-6
                    let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY) > 1e-6
                    #expect(!(overlapX && overlapY))
                }
            }

            let groupedByRow = Dictionary(grouping: cells, by: \.row)
            let rowCount = groupedByRow.count
            var cellAreaSum = 0.0
            var gapAreaSum = 0.0

            for r in 0..<rowCount {
                let rowCells = (groupedByRow[r] ?? []).sorted { $0.col < $1.col }
                #expect(!rowCells.isEmpty)
                #expect(abs(rowCells[0].minX - box.minX) <= 1e-6)
                #expect(abs(rowCells[rowCells.count - 1].maxX - box.maxX) <= 1e-6)
                let rowY = rowCells[0].y
                let rowH = rowCells[0].height

                for (colIdx, cell) in rowCells.enumerated() {
                    #expect(cell.col == colIdx)
                    #expect(cell.width > 0 && cell.height > 0)
                    #expect(abs(cell.y - rowY) <= 1e-6 && abs(cell.height - rowH) <= 1e-6)
                    if colIdx > 0 {
                        #expect(abs(cell.minX - rowCells[colIdx - 1].maxX - gap) <= 1e-6)
                    }
                    cellAreaSum += cell.width * cell.height
                }
                gapAreaSum += Double(rowCells.count - 1) * gap * rowH

                if r > 0, let prevRow = groupedByRow[r - 1]?.first {
                    #expect(abs(rowY - prevRow.maxY - gap) <= 1e-6)
                }
            }

            if let firstRow = groupedByRow[0]?.first,
               let lastRow = groupedByRow[rowCount - 1]?.first {
                #expect(abs(firstRow.minY - box.minY) <= 1e-6)
                #expect(abs(lastRow.maxY - box.maxY) <= 1e-6)
            }

            gapAreaSum += Double(rowCount - 1) * gap * box.width
            #expect(abs((cellAreaSum + gapAreaSum) - (box.width * box.height)) <= 1e-4)
        }

        for box in boxes {
            let isWholeBox = box.x.rounded() == box.x && box.y.rounded() == box.y
                && box.width.rounded() == box.width && box.height.rounded() == box.height
            for gap in [0.0, 5.0, 8.0, 12.0] {
                for n in 1...16 {
                    let cells = ChartGeometry.grid(count: n, box: box, gap: gap)
                    #expect(cells.count == n)
                    let shape = expectedShapes[n] ?? (0, 0)
                    let maxRow = (cells.map(\.row).max() ?? -1) + 1
                    #expect(maxRow == shape.rows)
                    assertExactTiling(cells, box: box, gap: gap)

                    if isWholeBox {
                        for c in cells {
                            #expect(c.x.rounded() == c.x && c.y.rounded() == c.y)
                            #expect(c.width.rounded() == c.width && c.height.rounded() == c.height)
                        }
                    }

                    let lastRowCells = cells.filter { $0.row == shape.rows - 1 }
                    if lastRowCells.count < shape.cols {
                        #expect(lastRowCells[0].width > cells[0].width + 1.0)
                    }

                    for focus in 0..<n {
                        let lensed = ChartGeometry.grid(count: n, box: box, gap: gap, lensFocus: focus)
                        assertExactTiling(lensed, box: box, gap: gap)
                        let focusedCell = lensed[focus]
                        let plainCell = cells[focus]
                        #expect(focusedCell.isFocused)
                        // Focused cell always contains its plain rectangle.
                        #expect(focusedCell.minX <= plainCell.minX + 1e-6 && focusedCell.maxX >= plainCell.maxX - 1e-6)
                        #expect(focusedCell.minY <= plainCell.minY + 1e-6 && focusedCell.maxY >= plainCell.maxY - 1e-6)

                        let itemsInFocusRow = lensed.filter { $0.row == focusedCell.row }.count
                        if itemsInFocusRow >= 3 {
                            #expect(abs(focusedCell.width / plainCell.width - GridLayout.defaultLensFactor) <= 0.02)
                        } else if itemsInFocusRow == 2 {
                            #expect(focusedCell.width >= plainCell.width * 1.45)
                        }
                    }
                }
            }
        }

        // Tiny box smaller than gaps keeps every cell inside box (`KC-16`)
        let tinyBox = ChartBox(x: 0, y: 0, width: 10, height: 10)
        let tinyCells = ChartGeometry.grid(count: 16, box: tinyBox, gap: 8)
        #expect(tinyCells.count == 16)
        #expect(tinyCells.allSatisfy { $0.minX >= -1e-6 && $0.maxX <= 10.0 + 1e-6 && $0.minY >= -1e-6 && $0.maxY <= 10.0 + 1e-6 })

        // Arrow-key navigation and display arrangement
        let nine = ChartGeometry.grid(count: 9, box: ChartBox(x: 0, y: 0, width: 900, height: 600))
        #expect(GridLayout.neighbor(in: nine, from: 4, direction: .left) == 3)
        #expect(GridLayout.neighbor(in: nine, from: 4, direction: .right) == 5)
        #expect(GridLayout.neighbor(in: nine, from: 4, direction: .up) == 1)
        #expect(GridLayout.neighbor(in: nine, from: 4, direction: .down) == 7)

        let quotes: [String: Quote] = [
            "NVDA": Quote(symbol: "NVDA", last: 184.35, previousClose: 178.39),
            "AAPL": Quote(symbol: "AAPL", last: 221.26, previousClose: 226.10),
            "AMD": Quote(symbol: "AMD", last: 141.12, previousClose: 136.80)
        ]
        #expect(GridLayout.arrange(symbols: ["AAPL", "AMD", "NVDA"], mode: .byChange, quotesBySymbol: quotes) == ["NVDA", "AMD", "AAPL"])
        #expect(GridLayout.arrange(symbols: ["AAPL", "AMD", "NVDA"], mode: .nearestToAlert, quotesBySymbol: quotes, activeAlertLevelsBySymbol: ["NVDA": [190.0], "AMD": [142.0]]) == ["AMD", "NVDA", "AAPL"])
    }

    // MARK: - 4. Cross-Interval `indexAtTime`, Countdown, Volume Profile, Depth & DayAxis

    @Test("Cross-interval indexAtTime synchronizes 1m..1M bars including partial weeks and half-days")
    func crossIntervalTimeSyncAndChartOverlays() {
        let bars1m = Self.makeSyntheticBars(count: 300, interval: .minute1)
        let bars5m = Self.makeSyntheticBars(count: 300, interval: .minute5)
        let bars1h = Self.makeSyntheticBars(count: 160, interval: .hour1)
        let bars4h = Self.makeSyntheticBars(count: 80, interval: .hour4)
        let bars1D = Self.makeSyntheticBars(count: 120, interval: .day1)
        let bars1W = Self.makeSyntheticBars(count: 52, interval: .week1)
        let bars1M = Self.makeSyntheticBars(count: 24, interval: .month1)

        // Every bar finds itself; every 5m bar maps to the containing 1h, 4h, 1D, 1W, and 1M bar!
        for (idx, b5) in bars5m.suffix(80).enumerated() {
            let originalIndex = bars5m.count - 80 + idx
            #expect(ChartGeometry.indexAtTime(bars: bars5m, at: b5.timestamp) == originalIndex)

            let i1h = ChartGeometry.indexAtTime(bars: bars1h, at: b5.timestamp)
            let i4h = ChartGeometry.indexAtTime(bars: bars4h, at: b5.timestamp)
            let i1D = ChartGeometry.indexAtTime(bars: bars1D, at: b5.timestamp)
            let i1W = ChartGeometry.indexAtTime(bars: bars1W, at: b5.timestamp)
            let i1M = ChartGeometry.indexAtTime(bars: bars1M, at: b5.timestamp)
            #expect(i1h != nil && i4h != nil && i1W != nil && i1M != nil)
            let w5 = EasternWallTime(date: b5.timestamp)
            if SessionSchedule.usEquities.isTradingDay(w5.calendarDate) {
                #expect(i1D != nil)
            }
        }
        #expect(ChartGeometry.indexAtTime(bars: bars1m, at: TradeDate.canonicalMockToday.easternDate(minuteOfDay: 832)) != nil)
        // Continuous overnight without a 3:50 AM break: 3:52 AM ET is inside an overnight bar
        #expect(ChartGeometry.indexAtTime(bars: bars5m, at: TradeDate.canonicalMockToday.easternDate(minuteOfDay: 232)) != nil)

        // Partial current week (`KC-01`): even when the current week's bar is stamped Wednesday, Thursday & Friday still map to it
        let wedDec2 = TradeDate(year: 2026, month: 12, day: 2)
        let partialWeekBar = Bar(
            timestamp: wedDec2.easternDate(minuteOfDay: 570),
            open: 180, high: 186, low: 177, close: 184, volume: 10_000_000, interval: .week1
        )
        let friDec4 = TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 600)
        #expect(ChartGeometry.indexAtTime(bars: [partialWeekBar], at: friDec4) == 0)

        // Half-day Black Friday (Nov 27, 2026: regular close 1:00 PM = 780, after-hours 1:00–5:00 PM = 780..1020, `KC-02`)
        let blackFriday = TradeDate(year: 2026, month: 11, day: 27)
        let halfDayAfterBar = Bar(
            timestamp: blackFriday.easternDate(minuteOfDay: 780),
            open: 180, high: 181, low: 179, close: 180.5, volume: 50_000, interval: .hour4, session: "after"
        )
        #expect(ChartGeometry.indexAtTime(bars: [halfDayAfterBar], at: blackFriday.easternDate(minuteOfDay: 990)) == 0)
        #expect(ChartGeometry.indexAtTime(bars: [halfDayAfterBar], at: blackFriday.easternDate(minuteOfDay: 1_030)) == nil)

        // Countdowns (including half-day 1:00 PM close)
        let friday = TradeDate.canonicalMockToday
        #expect(ChartGeometry.countdown(interval: .minute5, at: friday.easternDate(minuteOfDay: 832, second: 46)) == "2:14")
        #expect(ChartGeometry.countdown(interval: .hour1, at: friday.easternDate(minuteOfDay: 832)) == "8:00")
        #expect(ChartGeometry.countdown(interval: .hour4, at: friday.easternDate(minuteOfDay: 832)) == "1:08:00")
        #expect(ChartGeometry.countdown(interval: .day1, at: friday.easternDate(minuteOfDay: 832)) == "2h 08m")
        #expect(ChartGeometry.countdown(interval: .day1, at: blackFriday.easternDate(minuteOfDay: 720)) == "1h 00m")

        // Volume profile, readout (`U+2212`), depth (one-sided `nil` spread), sparkline, mini, and 24h dayAxis
        let f = ChartGeometry.frame(bars: bars5m, box: ChartBox(x: 0, y: 0, width: 900, height: 420))
        let bins = ChartGeometry.buildVolumeProfileBins(from: Array(bars5m.suffix(80)), binCount: 24)
        let profile = ChartGeometry.volumeProfile(bins: bins, in: f, maxWidth: 120.0)
        #expect(!profile.rows.isEmpty)
        #expect(profile.pointOfControl?.width == 120.0)
        #expect(profile.rows.allSatisfy { abs(($0.x + $0.width) - f.plot.maxX) <= 0.1 })

        let downBars = [
            Bar(timestamp: TradeDate.canonicalMockToday.easternDate(minuteOfDay: 570), open: 100, high: 101, low: 98, close: 99.5, volume: 53_200),
            Bar(timestamp: TradeDate.canonicalMockToday.easternDate(minuteOfDay: 575), open: 99.5, high: 99.6, low: 98.8, close: 99.0, volume: 182_400_000)
        ]
        let ro = ChartGeometry.readout(bars: downBars, at: 1)
        #expect(ro.change == "\u{2212}0.50")
        #expect(ro.direction == -1)
        #expect(ro.volume == "182.40M")

        let fullBook = OrderBookSnapshot(
            symbol: "NVDA",
            bids: [DepthLevel(price: 184.33, size: 500, marketMaker: "NSDQ"), DepthLevel(price: 184.34, size: 300, marketMaker: "ARCA")],
            asks: [DepthLevel(price: 184.37, size: 900, marketMaker: "IEX"), DepthLevel(price: 184.36, size: 100, marketMaker: "EDGX")],
            isFullDepthSubscribed: true
        )
        let depth = ChartGeometry.depth(book: fullBook)
        #expect(depth.bids.first?.price == 184.34 && depth.asks.first?.price == 184.36)
        #expect(depth.spread == 0.02 && depth.midpoint == 184.35 && depth.maxCumulativeSize == 1_000)

        let oneSidedBook = OrderBookSnapshot(symbol: "NVDA", bids: fullBook.bids, asks: [], isFullDepthSubscribed: true)
        let oneSidedDepth = ChartGeometry.depth(book: oneSidedBook)
        #expect(oneSidedDepth.spread == nil && oneSidedDepth.midpoint == nil)

        let axis = ChartGeometry.dayAxis(box: ChartBox(x: 100, y: 800, width: 1_200, height: 20))
        #expect(axis.bands.map(\.session) == [.early, .overnight, .pre, .regular, .after])
        for m in stride(from: 0, to: 1_440, by: 7) {
            #expect(axis.minuteOfDay(atX: axis.x(forMinuteOfDay: m)) == m)
        }
    }

    // MARK: - 5. Measure & Pattern Tools

    @Test("Measure and PatternDetector evaluate Ruler, Triangle, Wedge, Channel, Elliott 3/5/8, H&S, and Double Top/Bottom")
    func measureAndPatternTools() {
        let baseDate = TradeDate.canonicalMockToday
        func makeBar(_ index: Int, low: Double, high: Double, close: Double? = nil) -> Bar {
            let c = close ?? ((low + high) / 2.0)
            return Bar(
                timestamp: baseDate.easternDate(minuteOfDay: 570 + index * 5),
                open: c,
                high: high,
                low: low,
                close: c,
                volume: 10_000,
                interval: .minute5
            )
        }

        // Insufficient span (< 6 bar steps)
        let shortBars = (0..<5).map { makeBar($0, low: 100, high: 102) }
        let tooShort = PatternDetector.analyze(kind: .triangle, bars: shortBars, from: 0, to: 4)
        #expect(!tooShort.isSufficientSpan)
        #expect(tooShort.displayRules == ["Drag across more bars to find a pattern."])

        // Measure tools (Ruler, Price Range, Time Range) with U+2212
        let mDown = PatternDetector.measure(
            kind: .ruler,
            bars: (0..<20).map { makeBar($0, low: 100, high: 105) },
            from: 2,
            startPrice: 200.0,
            to: 14,
            endPrice: 195.0,
            interval: .minute5
        )
        #expect(mDown.barSpan == 12)
        #expect(mDown.durationLabel == "1h 00m")
        #expect(mDown.summaryLines == ["\u{2212}5.00 (\u{2212}2.50%)", "12 bars \u{00B7} 1h 00m"])

        // Elliott Wave 5 & 8: construct an ideal 8-wave impulse + ABC retracement across 40 bars
        // Pivots at indices 0 (100), 5 (112), 10 (105), 15 (126), 20 (118), 25 (135), 30 (127), 35 (131), 40 (122)
        let ewAnchors: [(Int, Double)] = [
            (0, 100), (5, 112), (10, 105), (15, 126), (20, 118), (25, 135), (30, 127), (35, 131), (40, 122)
        ]
        var ewBars: [Bar] = []
        for idx in 0...40 {
            var seg = 0
            while seg + 1 < ewAnchors.count - 1 && ewAnchors[seg + 1].0 < idx {
                seg += 1
            }
            let (i0, p0) = ewAnchors[seg]
            let (i1, p1) = ewAnchors[seg + 1]
            let t = Double(idx - i0) / Double(max(1, i1 - i0))
            let mid = p0 + (p1 - p0) * t
            ewBars.append(makeBar(idx, low: mid - 0.2, high: mid + 0.2, close: mid))
        }

        let ew3 = PatternDetector.analyze(kind: .elliottWave3, bars: ewBars, from: 0, to: 15, startPrice: 100, endPrice: 126)
        #expect(ew3.allRulesPassed)
        #expect(ew3.pivots.map(\.label) == ["", "A", "B", "C"])

        let ew5 = PatternDetector.analyze(kind: .elliottWave5, bars: ewBars, from: 0, to: 25, startPrice: 100, endPrice: 135)
        #expect(ew5.allRulesPassed)
        #expect(ew5.displayRules.contains("Wave 3 is not the shortest: yes"))

        let ew8 = PatternDetector.analyze(kind: .elliottWave8, bars: ewBars, from: 0, to: 40, startPrice: 100, endPrice: 122)
        #expect(ew8.allRulesPassed)
        #expect(ew8.ruleChecks.count == 4)

        // Head and Shoulders: 0(95) -> S1 5(110) -> N1 10(100) -> Head 15(120) -> N2 20(100) -> S2 25(111) -> 30(96)
        let hsAnchors: [(Int, Double)] = [
            (0, 95), (5, 110), (10, 100), (15, 120), (20, 100), (25, 111), (30, 96)
        ]
        var hsBars: [Bar] = []
        for idx in 0...30 {
            var seg = 0
            while seg + 1 < hsAnchors.count - 1 && hsAnchors[seg + 1].0 < idx { seg += 1 }
            let (i0, p0) = hsAnchors[seg]
            let (i1, p1) = hsAnchors[seg + 1]
            let mid = p0 + (p1 - p0) * (Double(idx - i0) / Double(max(1, i1 - i0)))
            hsBars.append(makeBar(idx, low: mid - 0.1, high: mid + 0.1, close: mid))
        }
        let hs = PatternDetector.analyze(kind: .headAndShoulders, bars: hsBars, from: 0, to: 30)
        #expect(hs.allRulesPassed)
        #expect(abs((hs.necklinePrice ?? 0) - 100.1) < 0.5)
        #expect(abs((hs.targetPrice ?? 0) - 80.1) < 1.0)

        // Double Top & Double Bottom
        let dt = PatternDetector.analyze(kind: .doubleTop, bars: hsBars, from: 0, to: 20)
        // Peaks 110 and 120 differ by > 3%, so rule reports "no"
        #expect(dt.displayRules == ["The two peaks are within 3% of each other: no"])

        let dbAnchors: [(Int, Double)] = [(0, 115), (5, 95), (10, 108), (15, 95.5), (20, 114)]
        var dbBars: [Bar] = []
        for idx in 0...20 {
            var seg = 0
            while seg + 1 < dbAnchors.count - 1 && dbAnchors[seg + 1].0 < idx { seg += 1 }
            let (i0, p0) = dbAnchors[seg]
            let (i1, p1) = dbAnchors[seg + 1]
            let mid = p0 + (p1 - p0) * (Double(idx - i0) / Double(max(1, i1 - i0)))
            dbBars.append(makeBar(idx, low: mid - 0.1, high: mid + 0.1, close: mid))
        }
        let db = PatternDetector.analyze(kind: .doubleBottom, bars: dbBars, from: 0, to: 20)
        #expect(db.allRulesPassed)
        #expect((db.targetPrice ?? 0) > (db.necklinePrice ?? 0))

        // Converging Triangle, Rising Wedge, and Parallel Channel
        let triBars = (0...20).map { i in
            makeBar(i, low: 100.0 + Double(i) * 0.4, high: 120.0 - Double(i) * 0.4)
        }
        #expect(PatternDetector.analyze(kind: .triangle, bars: triBars, from: 0, to: 20).allRulesPassed)

        let wedgeBars = (0...20).map { i in
            makeBar(i, low: 100.0 + Double(i) * 0.8, high: 112.0 + Double(i) * 0.3)
        }
        #expect(PatternDetector.analyze(kind: .wedge, bars: wedgeBars, from: 0, to: 20).allRulesPassed)

        let channelBars = (0...20).map { i in
            makeBar(i, low: 100.0 + Double(i) * 0.5, high: 108.0 + Double(i) * 0.52)
        }
        #expect(PatternDetector.analyze(kind: .channel, bars: channelBars, from: 0, to: 20).allRulesPassed)

        // Right-to-left drag (`from > to`) preserves chronological Elliott Wave polarity, and 5s Ruler preserves remaining seconds
        let ew5Reversed = PatternDetector.analyze(kind: .elliottWave5, bars: ewBars, from: 25, to: 0)
        #expect(ew5Reversed.allRulesPassed)
        let ew5ReversedWithCursor = PatternDetector.analyze(
            kind: .elliottWave5,
            bars: ewBars,
            from: 25,
            to: 0,
            startPrice: 135.0,
            endPrice: 100.0
        )
        #expect(ew5ReversedWithCursor.allRulesPassed)

        let secBars = (0..<20).map { idx in
            Bar(
                timestamp: baseDate.easternDate(minuteOfDay: 570, second: idx * 5),
                open: 100,
                high: 101,
                low: 99,
                close: 100.5,
                volume: 1_000,
                interval: .second5
            )
        }
        let secMeasure = PatternDetector.measure(kind: .timeRange, bars: secBars, from: 0, to: 15, interval: .second5)
        #expect(secMeasure.durationSeconds == 75)
        #expect(secMeasure.durationLabel == "1m 15s")
    }

    // MARK: - 6. Evening Trade-Date Roll Sync, Sunday 6–9 PM Early Cuts, & Closed-Day Countdowns

    @Test("Evening 8:00 PM / Sunday 6:00 PM trade-date roll syncs 1D/1W/1M crosshairs and Sunday 4h Early bars")
    func eveningTradeDateSyncSundayEarlyCutsAndClosedCountdowns() {
        let schedule = SessionSchedule.usEquities

        // Build daily, weekly, and monthly bars spanning Nov 2026 through Mon Dec 7, 2026 (offset +3)
        let bars1D = Self.makeSyntheticBars(count: 30, interval: .day1, endDayOffset: 3)
        let bars1W = Self.makeSyntheticBars(count: 12, interval: .week1, endDayOffset: 3)
        let bars1M = Self.makeSyntheticBars(count: 6, interval: .month1, endDayOffset: 3)

        // 1. Thursday Dec 3, 2026 at 8:15 PM ET (Early session of Friday Dec 4) -> maps to Friday Dec 4's 1D bar
        let thu815PM = TradeDate(year: 2026, month: 12, day: 3).easternDate(minuteOfDay: 1_215)
        if let idxFri = ChartGeometry.indexAtTime(bars: bars1D, at: thu815PM, schedule: schedule) {
            let matchedDate = EasternWallTime(date: bars1D[idxFri].timestamp).calendarDate
            #expect(matchedDate == TradeDate(year: 2026, month: 12, day: 4))
        } else {
            Issue.record("Expected Thursday 8:15 PM ET to map to Friday Dec 4 daily bar")
        }

        // 2. Sunday Dec 6, 2026 at 6:30 PM ET (Early session of Monday Dec 7) -> maps to Monday Dec 7's 1D, 1W, and 1M bars
        let sun630PM = TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 1_110)
        if let idxMon1D = ChartGeometry.indexAtTime(bars: bars1D, at: sun630PM, schedule: schedule) {
            let matchedDate = EasternWallTime(date: bars1D[idxMon1D].timestamp).calendarDate
            #expect(matchedDate == TradeDate(year: 2026, month: 12, day: 7))
        } else {
            Issue.record("Expected Sunday 6:30 PM ET to map to Monday Dec 7 daily bar")
        }
        if let idxMon1W = ChartGeometry.indexAtTime(bars: bars1W, at: sun630PM, schedule: schedule) {
            let matchedWeekDate = EasternWallTime(date: bars1W[idxMon1W].timestamp).calendarDate
            #expect(matchedWeekDate == TradeDate(year: 2026, month: 12, day: 7))
        } else {
            Issue.record("Expected Sunday 6:30 PM ET to map to week of Mon Dec 7")
        }
        #expect(ChartGeometry.indexAtTime(bars: bars1M, at: sun630PM, schedule: schedule) != nil)

        // 3. Monday Nov 30, 2026 at 8:30 PM ET (Early session of Tuesday Dec 1) -> maps to December 1M bar, not November
        let nov30At830PM = TradeDate(year: 2026, month: 11, day: 30).easternDate(minuteOfDay: 1_230)
        if let idxDec1M = ChartGeometry.indexAtTime(bars: bars1M, at: nov30At830PM, schedule: schedule) {
            let matchedMonth = EasternWallTime(date: bars1M[idxDec1M].timestamp).calendarDate.month
            #expect(matchedMonth == 12)
        } else {
            Issue.record("Expected Nov 30 8:30 PM ET to map to December monthly bar")
        }

        // 4. Closed weekend/holiday instants map to nil on 1D/1W/1M
        let fri9PMClosed = TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 1_260)
        let sat2PMClosed = TradeDate(year: 2026, month: 12, day: 5).easternDate(minuteOfDay: 840)
        let sun10AMClosed = TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 600)
        let thanksgivingNoon = TradeDate(year: 2026, month: 11, day: 26).easternDate(minuteOfDay: 720)
        for closedInstant in [fri9PMClosed, sat2PMClosed, sun10AMClosed, thanksgivingNoon] {
            #expect(ChartGeometry.indexAtTime(bars: bars1D, at: closedInstant, schedule: schedule) == nil)
            #expect(ChartGeometry.indexAtTime(bars: bars1W, at: closedInstant, schedule: schedule) == nil)
            #expect(ChartGeometry.indexAtTime(bars: bars1M, at: closedInstant, schedule: schedule) == nil)
        }

        // 5. Continuous Sunday 6:00–9:00 PM ET Early bar is NOT cut at 8:00 PM ET; standalone 4h aligns to UTC 4h grid (7:00 PM ET, A156).
        let sunEarly4h = Bar(
            timestamp: TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 1_080),
            open: 184.0,
            high: 185.0,
            low: 183.8,
            close: 184.6,
            volume: 25_000,
            interval: .hour4,
            session: "early",
            tradeDayOffset: 3
        )
        let sunOvernight4h = Bar(
            timestamp: TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 1_260),
            open: 184.6,
            high: 185.2,
            low: 184.1,
            close: 184.9,
            volume: 20_000,
            interval: .hour4,
            session: "overnight",
            tradeDayOffset: 3
        )
        let sun815PM = TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 1_215)
        let sun905PM = TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 1_265)
        #expect(ChartGeometry.indexAtTime(bars: [sunEarly4h, sunOvernight4h], at: sun815PM, schedule: schedule) == 0)
        #expect(ChartGeometry.indexAtTime(bars: [sunEarly4h, sunOvernight4h], at: sun905PM, schedule: schedule) == 1)
        // Sunday 6:30 PM EST (23:30 UTC) on the 4h UTC grid ends at 00:00 UTC (7:00 PM EST -> 30:00 left).
        #expect(
            ChartGeometry.countdown(
                interval: .hour4, at: TradeDate(year: 2026, month: 12, day: 6).easternDate(minuteOfDay: 1_110), schedule: schedule
            ) == "30:00"
        )

        // 6. On a holiday and at a weekend the daily candle counts down to the next close, and dayAxis skips 0-length segments
        #expect(
            ChartGeometry.countdown(
                interval: .day1, at: TradeDate(year: 2026, month: 11, day: 26).easternDate(minuteOfDay: 720), schedule: schedule
            ) == "25h 00m"
        )
        #expect(
            ChartGeometry.countdown(
                interval: .day1, at: TradeDate(year: 2026, month: 12, day: 5).easternDate(minuteOfDay: 720), schedule: schedule
            ) == "52h 00m"
        )

        let rthAxis = ChartGeometry.dayAxis(
            box: ChartBox(x: 0, y: 0, width: 720, height: 20),
            sessions: [(.regular, 570, 960), (.after, 960, 960)]
        )
        #expect(rthAxis.bands.count == 1 && rthAxis.bands.first?.session == .regular)
    }

    // MARK: - 7. Tight-Range Volume Profile, Short Boxes, Sub-Cent Ticks, Symmetric Snap, Peek Widths & NaN Resilience

    @Test("Volume profile coalesces duplicate-price bins, short/sub-cent/mini frames stay clean, snap is symmetric, and Peek tags use tabular digits")
    func tightRangeVolumeProfileShortBoxesLowPriceTicksAndNaNResilience() {
        let baseDate = TradeDate.canonicalMockToday
        let tightBars: [Bar] = (0..<30).map { i in
            let px = 184.32 + Double(i % 5) * 0.01
            return Bar(
                timestamp: baseDate.easternDate(minuteOfDay: 570 + i * 5),
                open: px,
                high: px + 0.01,
                low: px - 0.01,
                close: px,
                volume: (i == 12) ? 500_000 : 10_000,
                interval: .minute5
            )
        }
        let tightFrame = ChartGeometry.frame(bars: tightBars, box: ChartBox(x: 0, y: 0, width: 800, height: 400))
        let tightBins = ChartGeometry.buildVolumeProfileBins(from: tightBars, binCount: 24, decimals: 2)
        let profile = ChartGeometry.volumeProfile(bins: tightBins, in: tightFrame, maxWidth: 140.0)
        #expect(profile.pointOfControl != nil)
        #expect(profile.pointOfControl?.width == 140.0)
        let inputTotalVol = tightBins.reduce(0.0) { $0 + $1.size }
        let profileTotalVol = profile.rows.reduce(0.0) { $0 + $1.size }
        #expect(abs(profileTotalVol - inputTotalVol) <= 1e-6)

        // Short 30 pt box retains >= 15 pt usable price height (`KC-04`)
        let shortFrame = ChartGeometry.frame(bars: tightBars, box: ChartBox(x: 0, y: 0, width: 300, height: 30))
        let usableSpan = shortFrame.y(forPrice: shortFrame.minPrice) - shortFrame.y(forPrice: shortFrame.maxPrice)
        #expect(usableSpan > 15.0)

        // Mini candle frame includes previousClose in price range so baseY is not pinned to the top/bottom edge (`KC-06`)
        let miniCandle = ChartGeometry.mini(
            bars: tightBars,
            box: ChartBox(x: 0, y: 0, width: 200, height: 80),
            mode: .candles,
            previousClose: 192.00
        )
        #expect(miniCandle.maxPrice > 192.00)
        #expect(miniCandle.baseY > miniCandle.plot.minY && miniCandle.baseY < miniCandle.plot.maxY)

        // Flat sub-cent / one-cent series emits no negative Y-axis price ticks (`KC-22`)
        for pennyPrice in [0.005, 0.01] {
            let pennyBars = (0..<10).map { i in
                Bar(
                    timestamp: baseDate.easternDate(minuteOfDay: 570 + i * 5),
                    open: pennyPrice,
                    high: pennyPrice,
                    low: pennyPrice,
                    close: pennyPrice,
                    volume: 1_000,
                    interval: .minute5
                )
            }
            let pf = ChartGeometry.frame(
                bars: pennyBars,
                box: ChartBox(x: 0, y: 0, width: 600, height: 400),
                options: ChartFrameOptions(decimals: 3)
            )
            #expect(pf.yTicks.allSatisfy { $0.price >= 0.0 && !$0.label.contains(KeelFormat.minusSign) })
        }

        // Symmetric half-up snapping without floating-point dust
        #expect(ChartGeometry.snap(0.075, to: 0.05) == 0.10)
        #expect(ChartGeometry.snap(-0.075, to: 0.05) == -0.10)
        #expect(ChartGeometry.snap(184.005, to: 0.01) == 184.01)
        #expect(ChartGeometry.snap(-184.005, to: 0.01) == -184.01)
        #expect(String(ChartGeometry.snap(4.12, to: 0.05)) == "4.1")

        // Crossed order book yields nil spread/midpoint
        let crossedBook = OrderBookSnapshot(
            symbol: "NVDA",
            bids: [DepthLevel(price: 184.40, size: 100, marketMaker: "NSDQ")],
            asks: [DepthLevel(price: 184.35, size: 100, marketMaker: "ARCA")],
            isFullDepthSubscribed: true
        )
        let crossedDepth = ChartGeometry.depth(book: crossedBook)
        #expect(crossedDepth.spread == nil && crossedDepth.midpoint == nil)

        // Peek rail 228 pt height budget & tabular digit width parity (`PANEL.md` §2 & §W.4)
        let stdPeek = PeekStageGeometry.standard
        #expect(stdPeek.railMaxBottom - stdPeek.railMinTop == 228.0)
        #expect(HorizontalAxisTag.estimatedWidth(for: "11:11") == HorizontalAxisTag.estimatedWidth(for: "88:88"))
        #expect(abs(HorizontalAxisTag.estimatedWidth(for: "Strike 185") - 66.9) <= 0.2)

        // Corrupted NaN bar and NaN GridLayout.arrange dictionaries never emit NaN/Infinity or trap
        let nanBar = Bar(
            timestamp: baseDate.easternDate(minuteOfDay: 570),
            open: .nan,
            high: .nan,
            low: .nan,
            close: .nan,
            volume: 0,
            interval: .minute5
        )
        let nanFrame = ChartGeometry.frame(
            bars: [nanBar],
            box: ChartBox(x: 0, y: 0, width: 600, height: 300),
            options: ChartFrameOptions(movingAverages: [5])
        )
        #expect(nanFrame.highMark.y.isFinite && nanFrame.lowMark.y.isFinite && nanFrame.lastMark.y.isFinite && nanFrame.baseY.isFinite)
        #expect(!nanFrame.paths.line.contains("NaN") && !(nanFrame.paths.ma[5] ?? "").contains("NaN"))

        let arrangedAlert = GridLayout.arrange(
            symbols: ["AAPL", "NVDA", "AMD"],
            mode: .nearestToAlert,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 184.35), "AMD": Quote(symbol: "AMD", last: 141.12)],
            activeAlertLevelsBySymbol: ["NVDA": [.nan, 190.0], "AAPL": [.nan], "AMD": [142.0]]
        )
        #expect(arrangedAlert == ["AMD", "NVDA", "AAPL"])

        let arrangedSize = GridLayout.arrange(
            symbols: ["AAPL", "NVDA", "AMD"],
            mode: .positionSize,
            positionMarketValueBySymbol: ["AAPL": .nan, "NVDA": 110_610.0, "AMD": 56_448.0]
        )
        #expect(arrangedSize == ["NVDA", "AMD", "AAPL"])
    }
}
