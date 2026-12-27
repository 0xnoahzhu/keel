import Foundation
import KeelDomain

/// One end of a Measure or Pattern drawing: a moment and a price, so that it is found again whatever candles are shown (`PLAN.md` `G07`).
public struct ChartToolAnchor: Sendable, Hashable, Codable {
    /// When the candle under it began; for a day or longer, the regular open of its trade date.
    public let moment: Date
    public let price: Double

    public init(moment: Date, price: Double) {
        self.moment = moment
        self.price = price
    }

    /// The end that was put on candle `index` of `bars`, at `price`; `now` is the present or the replayed moment.
    public init?(bar index: Int, of bars: [Bar], price: Double, schedule: SessionSchedule = .usEquities, now: Date) {
        guard bars.indices.contains(index), price.isFinite else { return nil }
        let bar = bars[index]
        var moment = bar.timestamp
        if !bar.interval.isIntraday {
            // The day of a candle that covers several can be a holiday.
            var day = BarStatistics.barTradeDate(of: bar, schedule: schedule)
            if !schedule.isTradingDay(day) { day = schedule.nextTradingDay(after: day) }
            let minute = schedule.regularOpenMinute(on: day) ?? 0
            // The candle of a day that has not opened yet stands at the present.
            let open = min(day.easternDate(minuteOfDay: minute), now)
            if ChartGeometry.indexAtTime(bars: bars, at: open, schedule: schedule) == index { moment = open }
        }
        self.init(moment: moment, price: price)
    }
}

/// Active or completed Measure/Pattern drawing on a chart instance (`chart.js` `draw`). It belongs to one symbol.
public struct ChartToolDragState: Sendable, Hashable, Codable {
    public let symbol: String
    public let tool: ActiveChartTool
    public let start: ChartToolAnchor
    public var end: ChartToolAnchor?
    public var isActivelyDragging: Bool

    public init(
        symbol: String,
        tool: ActiveChartTool,
        start: ChartToolAnchor,
        end: ChartToolAnchor? = nil,
        isActivelyDragging: Bool = false
    ) {
        self.symbol = symbol
        self.tool = tool
        self.start = start
        self.end = end
        self.isActivelyDragging = isActivelyDragging
    }

    /// The candles of `bars` that contain both ends. `nil` when one of them is not there, or lies after `replayed`, the moment
    /// that is replayed: the drawing is not shown then, and comes back with its candles.
    public func place(
        in bars: [Bar],
        of symbol: String,
        extendedHours: Bool? = nil,
        schedule: SessionSchedule = .usEquities,
        replayed: Date? = nil
    ) -> ChartToolPlace? {
        guard self.symbol == symbol, let end else { return nil }
        if let replayed, max(start.moment, end.moment) > replayed { return nil }
        guard let first = ChartGeometry.indexAtTime(bars: bars, at: start.moment, extendedHours: extendedHours, schedule: schedule),
              let last = ChartGeometry.indexAtTime(bars: bars, at: end.moment, extendedHours: extendedHours, schedule: schedule) else { return nil }
        return ChartToolPlace(startBar: first, startPrice: start.price, endBar: last, endPrice: end.price)
    }
}

/// Where a drawing stands among the candles that are shown now.
public struct ChartToolPlace: Sendable, Hashable, Codable {
    public let startBar: Int
    public let startPrice: Double
    public let endBar: Int
    public let endPrice: Double
}

extension KeelStore {
    /// A tool was drawn from one candle of `bars`, those of the chart, to another.
    public func drawOnTradeChart(
        _ tool: ActiveChartTool, from start: (bar: Int, price: Double), to end: (bar: Int, price: Double), of bars: [Bar],
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let act = LoggedAct(log, "draw-on-trade-chart", ["tool": String(describing: tool), "instanceId": instanceId]); defer { act.end() }
        let symbol = navigation.activeSymbol
        guard let first = chartToolAnchor(atBar: start.bar, price: start.price, of: bars, symbol: symbol),
              let last = chartToolAnchor(atBar: end.bar, price: end.price, of: bars, symbol: symbol) else {
            act.no("a candle under both ends")
            return
        }
        var instance = tradeChartState.instance(for: instanceId)
        instance.activeTool = tool
        instance.toolDrawing = ChartToolDragState(symbol: symbol, tool: tool, start: first, end: last)
        tradeChartState.instancesById[instanceId] = instance
        updateChartTransientToolMarker()
        notifyT16StateChanged()
    }

    func chartToolAnchor(atBar index: Int, price: Double, of bars: [Bar], symbol: String) -> ChartToolAnchor? {
        ChartToolAnchor(
            bar: index, of: bars, price: price, schedule: chartSchedule(forSymbol: symbol),
            now: replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        )
    }

    func chartToolPlace(of drawing: ChartToolDragState?, in bars: [Bar], symbol: String) -> ChartToolPlace? {
        drawing?.place(
            in: bars, of: symbol, extendedHours: effectiveChartExtendedHours(forSymbol: symbol), schedule: chartSchedule(forSymbol: symbol),
            replayed: replayEngine.isReplaying ? replayEngine.moment.timestamp : nil
        )
    }
}
