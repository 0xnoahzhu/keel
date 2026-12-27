import AppKit
import Testing
@testable import KeelDomain
@testable import KeelUI

/// `PLAN.md` `A119`: the chart moves with the fingers, point by point.
@MainActor
@Suite("Moving chart")
struct MovingChartTests {
    static let size = CGSize(width: 900, height: 400)

    static func bars(_ range: Range<Int>, high: Double = 1) -> [Bar] {
        range.map { index in
            let price = 100 + Double(index % 11)
            return Bar(
                timestamp: Date(timeIntervalSince1970: 1_810_000_000 + Double(index * 300)), open: price, high: price + high, low: price - 1,
                close: price + 0.5, volume: 100 + index % 7, interval: .minute5
            )
        }
    }

    /// `count` candles in view, some way back from the newest one.
    func chart(_ count: Double, left: Double = 300.25, of all: Range<Int> = 0..<1_200) -> ChartCanvasView {
        var model = ChartCanvasModel(bars: Self.bars(all), interval: .minute5)
        model.part = ChartPart(left: left, count: count)
        return ChartCanvasView(frame: CGRect(origin: .zero, size: Self.size), model: model, style: .full, theme: .default)
    }

    func mouse(_ type: NSEvent.EventType, _ canvas: ChartCanvasView, _ x: Double, _ y: Double, clicks: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: canvas.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: clicks, pressure: 0
        ))
    }

    func wheel(_ canvas: ChartCanvasView, up: Int32 = 0, right: Int32 = 0) throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: up, wheel2: right, wheel3: 0))
        // The event is born where the real pointer lies on this Mac, which may be over the prices: it belongs over the candles.
        let height = event.location.y + (try #require(NSEvent(cgEvent: event))).locationInWindow.y
        let place = canvas.convert(CGPoint(x: 400, y: 100), to: nil)
        event.location = CGPoint(x: place.x, y: height - place.y)
        let made = try #require(NSEvent(cgEvent: event))
        #expect(abs(made.locationInWindow.x - place.x) < 1 && abs(made.locationInWindow.y - place.y) < 1)
        return made
    }

    @Test("A drag of one point moves a candle by one point, once it has begun after five", arguments: [15.0, 100, 500])
    func dragPointByPoint(count: Double) throws {
        let canvas = chart(count)
        let index = 300 + Int(count / 2)
        func x() -> Double { canvas.currentLayout.frame.x(forBarAt: index) }
        let start = x()
        canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, 400, 100))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, 404, 100))
        #expect(x() == start, "four points are still a click")
        for step in 5...60 {
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, 400 + Double(step), 100 + Double(step % 3)))
            #expect(abs(x() - start - Double(step)) < 1e-6)
        }
        canvas.mouseUp(with: try mouse(.leftMouseUp, canvas, 460, 100))
        #expect(abs(x() - start - 60) < 1e-6)
    }

    @Test("Forty turns of one point are one of forty, sideways and up", arguments: [15.0, 100, 500])
    func fortyAreOne(count: Double) throws {
        let (slow, quick) = (chart(count), chart(count))
        let at = CGPoint(x: 333, y: 120)
        for _ in 0..<40 { slow.simulateScroll(deltaX: 1, deltaY: 0, at: at) }
        quick.simulateScroll(deltaX: 40, deltaY: 0, at: at)
        #expect(abs(slow.shownPart.left - quick.shownPart.left) < 1e-9)
        let step = quick.currentLayout.frame.step
        #expect(abs(quick.shownPart.left - (300.25 - 40 / step)) < 1e-9)
        for _ in 0..<40 { slow.simulateScroll(deltaX: 0, deltaY: 1, at: at) }
        quick.simulateScroll(deltaX: 0, deltaY: 40, at: at)
        #expect(abs(slow.shownPart.left - quick.shownPart.left) < 1e-6 && abs(slow.shownPart.count - quick.shownPart.count) < 1e-6)
        #expect(abs(quick.shownPart.count - count * exp(-0.06)) < 1e-9)
    }

    @Test("A zoom keeps what is under the pointer", arguments: [15.0, 100, 500])
    func zoomAboutThePointer(count: Double) {
        let canvas = chart(count)
        for (at, delta) in [(200.0, 30.0), (640, -45), (77, 12)] {
            let before = canvas.currentLayout.frame.position(atX: at)
            canvas.simulateScroll(deltaX: 0, deltaY: delta, at: CGPoint(x: at, y: 100))
            let frame = canvas.currentLayout.frame
            #expect(abs(frame.plot.x + (before - frame.part.left) * frame.step - at) < 1e-6)
        }
        let before = canvas.currentLayout.frame.position(atX: 500)
        canvas.simulateMagnify(0.1, at: CGPoint(x: 500, y: 100))
        #expect(abs(canvas.currentLayout.frame.position(atX: 500) - before) < 1e-6)
    }

    @Test("At both limits fifty more turns change nothing, and the frame draws what the interaction says")
    func limits() {
        let canvas = chart(100)
        for (delta, limit) in [(600.0, 5.0), (-600, canvas.currentLayout.frame.countLimits.upperBound)] {
            for _ in 0..<40 { canvas.simulateScroll(deltaX: 0, deltaY: delta, at: CGPoint(x: 300, y: 100)) }
            let there = canvas.shownPart
            #expect(abs(there.count - limit) < 1e-9)
            for turn in 0..<50 { canvas.simulateScroll(deltaX: 0, deltaY: delta / 10, at: CGPoint(x: 100 + Double(turn), y: 100)) }
            #expect(canvas.shownPart == there)
        }
        let frame = canvas.currentLayout.frame
        #expect(frame.step >= 1 - 1e-9 && frame.countLimits.upperBound <= frame.plot.width + 1e-9)
        #expect(frame.paths.upBodies.isEmpty && !frame.paths.upWicks.isEmpty, "narrow candles are lines")
        // All that are loaded where they fit.
        let few = chart(50, left: 10, of: 0..<120)
        #expect(few.currentLayout.frame.countLimits == 5...123)
    }

    @Test("Older candles in front and a new one behind leave a moved chart where it is; one at the newest candle goes along")
    func barsJoin() throws {
        let canvas = chart(100, left: 300.4, of: 200..<1_200)
        canvas.keepsUserViewport = true
        canvas.simulateScroll(deltaX: 13, deltaY: 0, at: CGPoint(x: 300, y: 100))
        func moment() -> Double {
            let part = canvas.shownPart
            return canvas.model.bars[Int(part.left)].timestamp.timeIntervalSince1970 / 300 + part.left.truncatingRemainder(dividingBy: 1)
        }
        let there = moment()
        canvas.model = ChartCanvasModel(bars: Self.bars(0..<1_200), interval: .minute5)
        #expect(abs(moment() - there) < 0.01)
        canvas.model = ChartCanvasModel(bars: Self.bars(0..<1_201), interval: .minute5)
        #expect(abs(moment() - there) < 0.01)

        canvas.simulateScroll(deltaX: -1_000_000, deltaY: 0, at: CGPoint(x: 300, y: 100))
        #expect(canvas.shownPart.left == 1_200, "one candle is left at the left edge")
        canvas.model = ChartCanvasModel(bars: Self.bars(0..<1_203), interval: .minute5)
        #expect(canvas.shownPart.left == 1_202)
        canvas.simulateScroll(deltaX: 1_000_000, deltaY: 0, at: CGPoint(x: 300, y: 100))
        #expect(canvas.shownPart.left == 0)
    }

    @Test("Under the fingers nobody hears of it but for older candles; at rest once")
    func eventsOfAGesture() throws {
        let canvas = chart(100, left: 120)
        var events: [ChartViewportEvent] = []
        canvas.onViewportChange = { events.append($0) }
        for _ in 0..<30 { canvas.scrollWheel(with: try wheel(canvas, right: 9)) }
        #expect(events.count == 1 && events.first?.needsOlder == true && events.first?.isAtRest == false)
        canvas.settleViewport()
        canvas.settleViewport()
        #expect(events.count == 2 && events.last?.isAtRest == true)
        #expect(events.last?.part == canvas.shownPart)
    }

    @Test("The axes zoom what stands on them; no candle is cut, and Auto stands there until the prices fit again")
    func axes() throws {
        let canvas = chart(100)
        let layout = canvas.currentLayout
        let fit = layout.frame.fittedPrices
        let (price, time) = (Double(layout.priceAxisRect.midX), Double(layout.timeAxisRect.midY))
        func drag(_ x: Double, _ y: Double, by dx: Double, _ dy: Double) throws {
            canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, x, y))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, x + dx, y + dy))
            canvas.mouseUp(with: try mouse(.leftMouseUp, canvas, x + dx, y + dy))
        }
        func length() -> Double { canvas.currentLayout.frame.maxPrice - canvas.currentLayout.frame.minPrice }
        try drag(price, 100, by: 0, 100)
        #expect(abs(length() / (fit.upperBound - fit.lowerBound) - exp(0.6)) < 1e-9)
        canvas.viewWillDraw()
        let button = try #require(canvas.control(at: CGPoint(x: price, y: time)) as? NSButton)
        #expect(button.title == "Auto")

        // Up and down within the room there is, and never so far that a candle is cut.
        try drag(300, 100, by: 0, 4_000)
        #expect(abs(canvas.currentLayout.frame.minPrice - fit.lowerBound) < 1e-9)
        try drag(300, 100, by: 0, -4_000)
        #expect(abs(canvas.currentLayout.frame.maxPrice - fit.upperBound) < 1e-9)
        // One that began sideways leaves the prices alone.
        let prices = canvas.shownPart.prices
        canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, 300, 100))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, 308, 100))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, canvas, 310, 160))
        #expect(canvas.shownPart.prices == prices)
        canvas.mouseUp(with: try mouse(.leftMouseUp, canvas, 310, 160))

        button.performClick(nil)
        #expect(canvas.shownPart.prices == nil)
        canvas.viewWillDraw()
        #expect(canvas.control(at: CGPoint(x: price, y: time)) == nil)
        try drag(price, 100, by: 0, -300)
        #expect(canvas.shownPart.prices == nil, "never tighter than the fit")

        let (count, right) = (canvas.shownPart.count, canvas.shownPart.right)
        try drag(300, time, by: 50, 0)
        #expect(abs(canvas.shownPart.count - count * exp(-0.3)) < 1e-9 && abs(canvas.shownPart.right - right) < 1e-9)
        canvas.simulateScroll(deltaX: 0, deltaY: -40, at: CGPoint(x: price, y: 100))
        #expect(abs(length() / (canvas.currentLayout.frame.fittedPrices.upperBound - canvas.currentLayout.frame.fittedPrices.lowerBound) - exp(0.24)) < 1e-9)
    }

    @Test("A double click gives the newest candles, the automatic width and the fitted prices back")
    func doubleClick() throws {
        var model = ChartCanvasModel(bars: Self.bars(0..<400), interval: .minute5, visibleRange: 200...399)
        model.automaticCount = 203
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: Self.size), model: model, style: .full, theme: .default)
        canvas.keepsUserViewport = true
        let start = canvas.shownPart
        #expect(start == ChartPart(left: 200, count: 203))
        canvas.simulateScroll(deltaX: 300, deltaY: 0, at: CGPoint(x: 300, y: 100))
        canvas.simulateScroll(deltaX: 0, deltaY: 90, at: CGPoint(x: 300, y: 100))
        #expect(canvas.shownPart != start)
        var pins: [Int?] = []
        canvas.onPinBar = { pins.append($0?.barIndex) }
        for clicks in 1...2 {
            canvas.mouseDown(with: try mouse(.leftMouseDown, canvas, 300, 100, clicks: clicks))
            canvas.mouseUp(with: try mouse(.leftMouseUp, canvas, 300, 100, clicks: clicks))
        }
        #expect(canvas.shownPart == start)
        #expect(pins.count == 2 && pins.last == .some(nil), "the first click pins, the second takes it back")
    }

    @Test("No body changes its width while the chart moves, and every edge stands on a pixel")
    func wholePixels() throws {
        let canvas = chart(60.0)
        var widths: Set<Int> = []
        for _ in 0..<12 {
            canvas.simulateScroll(deltaX: 0.37, deltaY: 0, at: CGPoint(x: 300, y: 100))
            let layout = canvas.currentLayout
            let context = try #require(CGContext(
                data: nil, width: 1_800, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.scaleBy(x: 2, y: 2)
            let grid = CandleGrid(context, frame: layout.frame)
            for index in layout.frame.fromIndex...layout.frame.toIndex {
                let body = grid.body(index, top: 100, height: 20)
                widths.insert(Int((body.width * 2).rounded()))
                #expect((body.minX * 2 - 1).truncatingRemainder(dividingBy: 1) == 0)
                #expect(abs(Double(body.midX) - Double(grid.wick(index))) < 1e-9)
                #expect(abs(Double(body.midX) - layout.frame.x(forBarAt: index)) <= 0.25 + 1e-9)
            }
        }
        #expect(widths.count == 1)
    }

    @Test("A candle that the right edge cuts ends there and does not reach under the prices", arguments: [6.5, 40.4])
    func cutAtTheEdge(count: Double) throws {
        var model = ChartCanvasModel(bars: Self.bars(0..<400), interval: .minute5, showsVolume: true)
        model.part = ChartPart(left: 200, count: count)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: Self.size), model: model, style: .full, theme: .default)
        let picture = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: picture)
        let layout = canvas.currentLayout, scale = Double(picture.pixelsWide) / Self.size.width
        let edge = layout.frame.plot.maxX, step = layout.frame.step
        #expect(layout.frame.x(forBarAt: layout.frame.toIndex) + layout.frame.barWidth / 2 > edge || step * 0.4 > 14, "a body is cut")
        func column(_ x: Double) -> Set<NSColor> {
            let box = layout.frame.volumeBox ?? layout.frame.plot
            return Set(stride(from: box.minY + 4, to: box.maxY - 4, by: 1).compactMap { picture.colorAt(x: Int(x * scale), y: Int($0 * scale)) })
        }
        #expect(column(edge - 1).count > 1 || column(edge - 1) != column(edge + 3), "the cut candle is there")
        #expect(column(edge + 1.5) == column(edge + 4) && column(edge + 1.5).count == 1)
    }

    @Test("What one drawing of a zoom costs, with and without the pointer over the chart", arguments: [(4_000, 4_300, false), (900, 1_300, true)])
    func costOfAFrame(count: Int, width: Int, hasPointer: Bool) throws {
        var model = ChartCanvasModel(bars: Self.bars(0..<6_000), interval: .minute5, lastPrice: 104, averages: [.ma(20)])
        model.part = ChartPart(left: 1_500, count: Double(count))
        let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: width, height: 800), model: model, style: .full, theme: .default)
        let window = NSWindow(contentRect: canvas.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = canvas
        let context = try #require(CGContext(
            data: nil, width: 2 * width, height: 1_600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ))
        context.scaleBy(x: 2, y: 2)
        _ = canvas.currentLayout
        if hasPointer { canvas.simulateHover(at: CGPoint(x: 400, y: 300)) }
        let clock = ContinuousClock()
        var times: [Duration] = []
        let turns = ProcessInfo.processInfo.environment["KEEL_CHART_TURNS"].flatMap(Int.init) ?? 12
        for turn in 0..<turns {
            let event = try wheel(canvas, up: turn.isMultiple(of: 2) ? 2 : -2)
            times.append(clock.measure {
                for _ in 0..<4 { canvas.scrollWheel(with: event) }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                canvas.viewWillDraw()
                canvas.draw(canvas.bounds)
                for view in canvas.subviews where !view.isHidden && !view.wantsUpdateLayer { view.draw(view.bounds) }
                NSGraphicsContext.restoreGraphicsState()
            })
        }
        #expect(canvas.shownPart.count > Double(count) * 0.95)
        let middle = times.sorted()[times.count / 2]
        if let file = ProcessInfo.processInfo.environment["KEEL_CHART_COST"] {
            try "\(times.sorted().prefix(20)) middle \(middle)".write(toFile: "\(file)-\(count)", atomically: true, encoding: .utf8)
        }
        #expect(middle < .milliseconds(200))
    }

    @Test("A162 release benchmark: costOfAFrame NY vs HK, 40 alternating turns of 60 frames, 900 with pointer & 4000 without")
    func costOfAFrameA162Alternating() throws {
        guard let outputFlag = ProcessInfo.processInfo.environment["KEEL_A162_CHART_SPEED"], !outputFlag.isEmpty else {
            return
        }
        let allBars = Self.bars(0..<6_000)
        let turns = 40
        let framesPerTurn = 60

        func runSeries(count: Int, width: Int, hasPointer: Bool) throws -> (nyMs: Double, hkMs: Double) {
            func makeCanvas(clock: ShownClock) -> (ChartCanvasView, NSWindow) {
                var model = ChartCanvasModel(bars: allBars, interval: .minute5, lastPrice: 104, averages: [.ma(20)])
                model.part = ChartPart(left: 1_500, count: Double(count))
                model.clock = clock
                let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: width, height: 800), model: model, style: .full, theme: .default)
                let window = NSWindow(contentRect: canvas.frame, styleMask: .borderless, backing: .buffered, defer: true)
                window.contentView = canvas
                _ = canvas.currentLayout
                if hasPointer { canvas.simulateHover(at: CGPoint(x: 400, y: 300)) }
                return (canvas, window)
            }
            let (nyCanvas, nyWin) = makeCanvas(clock: .default)
            let (hkCanvas, hkWin) = makeCanvas(clock: ShownClock(zone: .hongKong, format: .hour12))
            _ = (nyWin, hkWin)
            let context = try #require(CGContext(
                data: nil, width: 2 * width, height: 1_600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            ))
            context.scaleBy(x: 2, y: 2)

            func measureRun(on canvas: ChartCanvasView) throws -> Double {
                let clock = ContinuousClock()
                let elapsed = try clock.measure {
                    for frame in 0..<framesPerTurn {
                        let event = try wheel(canvas, up: frame.isMultiple(of: 2) ? 2 : -2)
                        for _ in 0..<4 { canvas.scrollWheel(with: event) }
                        NSGraphicsContext.saveGraphicsState()
                        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                        canvas.viewWillDraw()
                        canvas.draw(canvas.bounds)
                        for view in canvas.subviews where !view.isHidden && !view.wantsUpdateLayer { view.draw(view.bounds) }
                        NSGraphicsContext.restoreGraphicsState()
                    }
                }
                let secs = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                return (secs / Double(framesPerTurn)) * 1_000.0
            }

            // Warmup both
            _ = try measureRun(on: nyCanvas)
            _ = try measureRun(on: hkCanvas)

            var nyTimes: [Double] = []
            var hkTimes: [Double] = []
            for turn in 0..<turns {
                if turn.isMultiple(of: 2) {
                    nyTimes.append(try measureRun(on: nyCanvas))
                    hkTimes.append(try measureRun(on: hkCanvas))
                } else {
                    hkTimes.append(try measureRun(on: hkCanvas))
                    nyTimes.append(try measureRun(on: nyCanvas))
                }
            }
            nyTimes.sort()
            hkTimes.sort()
            return (nyTimes[turns / 2], hkTimes[turns / 2])
        }

        let r900 = try runSeries(count: 900, width: 1_300, hasPointer: true)
        let r4000 = try runSeries(count: 4_000, width: 4_300, hasPointer: false)
        let pct900 = ((r900.hkMs - r900.nyMs) / max(0.001, r900.nyMs)) * 100.0
        let pct4000 = ((r4000.hkMs - r4000.nyMs) / max(0.001, r4000.nyMs)) * 100.0
        let report = """
        A162 costOfAFrame (median of \(turns) alternating runs of \(framesPerTurn) frames, ms/frame):
        900 candles + pointer (1300x800): NY=\(String(format: "%.3f", r900.nyMs)) ms | HK=\(String(format: "%.3f", r900.hkMs)) ms (HK vs NY: \(String(format: "%+.2f%%", pct900)))
        4000 candles no pointer (4300x800): NY=\(String(format: "%.3f", r4000.nyMs)) ms | HK=\(String(format: "%.3f", r4000.hkMs)) ms (HK vs NY: \(String(format: "%+.2f%%", pct4000)))
        """
        if outputFlag != "1" {
            try report.write(toFile: outputFlag, atomically: true, encoding: .utf8)
        }
        print(report)
    }

    @Test("What one live tick costs on a full chart")
    func costOfATick() throws {
        var model = ChartCanvasModel(bars: Self.bars(0..<1_200), interval: .minute5, lastPrice: 104.0, countdownText: "2:59", averages: [.ma(20), .ma(50)])
        model.part = ChartPart(left: 1_000, count: 203)
        let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 1_100, height: 500), model: model, style: .full, theme: .default)
        let context = try #require(CGContext(
            data: nil, width: 2_200, height: 1_000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ))
        context.scaleBy(x: 2, y: 2)
        // Prime static layer cache
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        canvas.viewWillDraw()
        canvas.draw(canvas.bounds)
        NSGraphicsContext.restoreGraphicsState()

        let clock = ContinuousClock()
        var times: [Duration] = []
        let ticks = 40
        for step in 0..<ticks {
            let price = 103.5 + Double(step % 15) * 0.05
            let countdown = String(format: "2:%02d", max(0, 59 - step))
            times.append(clock.measure {
                canvas.applyLiveTick(price: price, volume: 120 + step, countdownText: countdown)
                let dirtyRects: [CGRect]
                if case .incrementalTick(let rects) = canvas.lastUpdateMode {
                    dirtyRects = rects
                } else {
                    dirtyRects = [canvas.bounds]
                }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                canvas.viewWillDraw()
                for rect in dirtyRects {
                    context.saveGState()
                    context.clip(to: rect)
                    canvas.draw(rect)
                    context.restoreGState()
                }
                NSGraphicsContext.restoreGraphicsState()
            })
        }
        let middle = times.sorted()[times.count / 2]
        if let file = ProcessInfo.processInfo.environment["KEEL_CHART_COST"] {
            try "\(times.sorted().prefix(20)) middle \(middle)".write(toFile: "\(file)-tick", atomically: true, encoding: .utf8)
        }
        #expect(middle < .milliseconds(50))
    }

    @Test("trade-11: the pointer beside the last price has a small view of its own and covers no line; its price is that of the menu")
    func pointerBesideTheLastPrice() throws {
        var model = ChartCanvasModel(bars: Self.bars(0..<200), interval: .minute5, lastPrice: 104.03, showsVolume: false)
        model.part = ChartPart(left: 100, count: 103)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: Self.size), model: model, style: .full, theme: .default)
        let window = NSWindow(contentRect: canvas.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = canvas
        let layout = canvas.currentLayout
        let at = CGPoint(x: 300, y: layout.frame.y(forPrice: 104.03) + 1)
        canvas.simulateHover(at: at)
        var offered: Double?
        canvas.onRightClick = { offered = $0.alertSnappedPrice }
        canvas.simulateRightClick(at: at)
        let price = try #require(canvas.currentOverlayPlan.placedTags.first { $0.id == "axis-crosshair-price" })
        let last = try #require(canvas.currentOverlayPlan.placedTags.first { $0.id == "axis-last-price" })
        #expect(price.text == offered.map { KeelFormat.price($0, upTo: 2) })
        #expect(!price.frame.intersects(last.frame) && price.frame.maxX <= layout.priceAxisRect.minX + 2)
        // Below everything lies the clear holder of the strips that follow a quote (A138): it draws nothing itself and takes no click.
        let aboveTheStrips = canvas.subviews.drop { $0.wantsUpdateLayer && $0.frame == canvas.bounds && $0.hitTest(at) == nil }
        #expect(canvas.subviews.count - aboveTheStrips.count <= 1)
        #expect(aboveTheStrips.allSatisfy { view in
            view.isHidden || view.frame.width <= 1 || view.frame.height <= 1 || view.frame.minX >= layout.priceAxisRect.minX - 1
                || view.frame.height <= 22
        })
    }
}
