import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate

/// The weekend before a Monday where time is drawn: the replay bar and the day in the preview (A51).
@Suite("KeelCore A51: the weekend is one short block")
@MainActor
struct WeekendDrawnTests {
    private nonisolated static let schedule = SessionSchedule.usEquities.applying(
        weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080)
    )
    private nonisolated static let monday = TradeDate(year: 2026, month: 12, day: 7)

    private func moment(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        TradeDate(year: 2026, month: 12, day: day).easternDate(hour: hour, minute: minute)
    }

    private func axis(_ day: TradeDate, _ schedule: SessionSchedule = Self.schedule) -> ReplayAxis {
        ReplayAxis(dayInfo: TradingCalendar(schedule: schedule, fixedNow: moment(7, 10)).dayInfo(for: day))
    }

    @Test("The weekend is as wide as seven hours, every other hour as wide as on other days")
    func widthOfTheWeekend() {
        let axis = axis(Self.monday)
        #expect(axis.startMinute == -3_120, "Friday 8:00 PM")
        #expect(axis.weekendEndMinute == -180, "Sunday 9:00 PM")
        // Seven hours for the weekend and 23 for the rest: 30 hours on 1200 points.
        func x(_ minute: Int) -> Double { axis.xPosition(forRelativeMinute: minute, trackWidth: 1_200) }
        #expect(x(-3_120) == 0)
        #expect(x(-180) == 280)
        #expect(x(-1_650) == 140, "The middle of the weekend is the middle of its block.")
        #expect(x(570) - x(510) == 40)
        #expect(x(1_200) == 1_200)
    }

    @Test("What is pressed on the bar is the minute that stands there, in the weekend and after it")
    func thereAndBack() {
        for schedule in [Self.schedule, .usEquities] {
            let axis = axis(Self.monday, schedule)
            for minute in stride(from: axis.startMinute, through: axis.endMinute, by: 37) {
                let back = axis.relativeMinute(atX: axis.xPosition(forRelativeMinute: minute, trackWidth: 1_200), trackWidth: 1_200)
                let step = minute < (axis.weekendEndMinute ?? .min) ? 11 : 2
                #expect(abs(back - minute) <= step, "\(minute) came back as \(back)")
            }
        }
    }

    @Test("The curve of a day with a weekend has as many points as its width asks for, and none after its end")
    func pointsOfTheCurve() {
        let axis = axis(Self.monday)
        let whole = axis.sampleMinutes(until: 1_200)
        #expect(whole.first == -3_120 && whole.contains(-180) && whole.last == 1_200)
        #expect(whole == whole.sorted() && Set(whole).count == whole.count)
        #expect(whole.count == 121, "Thirty hours of width, four points an hour.")
        #expect(axis.sampleMinutes(until: -2_160).allSatisfy { $0 <= -2_160 })
        #expect(axis.sampleMinutes(until: -3_120) == [-3_120])
    }

    @Test("A day without a weekend before it is drawn as before")
    func otherDays() {
        let axis = axis(TradeDate(year: 2026, month: 12, day: 8))
        #expect(axis.weekendEndMinute == nil)
        #expect(axis.xPosition(forRelativeMinute: 480, trackWidth: 1_440) == 720)
        #expect(axis.relativeMinute(atX: 720, trackWidth: 1_440) == 480)
    }

    @Test("After a Monday without trading the weekend belongs to Tuesday and is still seven hours wide")
    func holidayOnMonday() throws {
        // Martin Luther King Jr. Day is Monday, January 18 2027.
        let hours = try AroundTheClockHours(tradingHours: "20270115:2000-20270118:2100;20270119:2000-20270119:2100")
        let axis = axis(TradeDate(year: 2027, month: 1, day: 19), SessionSchedule.usEquities.applying(aroundTheClock: hours))
        #expect(axis.startMinute == -4 * 1_440 + 1_200)
        #expect(axis.xPosition(forRelativeMinute: -180, trackWidth: 1_200) == 280)
    }

    @Test("On a Saturday the live moment of the replay bar is that Saturday, inside the block of the weekend")
    func liveAtAWeekend() {
        let engine = ReplayEngine(now: moment(5, 12))
        #expect(engine.liveTradeDate == Self.monday)
        #expect(engine.liveRelativeMinuteET == -2 * 1_440 + 720)
        #expect(engine.moment.timestamp == moment(5, 12))
        let x = axis(Self.monday).xPosition(forRelativeMinute: engine.liveRelativeMinuteET, trackWidth: 1_200)
        #expect(x > 0 && x < 280)
    }

    @Test("A moment of a Friday evening, a Saturday and a Sunday is replayed as that moment of Monday's trade date")
    func replayOfAWeekendMoment() async throws {
        let clock = TestClock(now: moment(7, 10))
        let (store, root) = try await KeelStore.makeIsolated(broker: SimulatedBroker(clock: clock), clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        // The weekends of the market on show come with the facts of a stock.
        await store.loadFacts(for: try #require(CanonicalMarket.contract(for: "NVDA")))
        for time in [moment(4, 21), moment(5, 12), moment(6, 15), moment(6, 22)] {
            #expect(store.enterReplay(at: time))
            #expect(store.replayEngine.moment.tradeDate == Self.monday)
            #expect(store.replayEngine.moment.timestamp == time)
        }
        // A weekend has two noons: the time on the bar says of which day it is.
        for (time, label) in [(moment(5, 12), "Sat 12:00 PM ET"), (moment(6, 12), "Sun 12:00 PM ET"), (moment(6, 22), "10:00 PM ET")] {
            #expect(store.enterReplay(at: time))
            #expect(store.replayTimelineViewModel(trackWidth: 600, trackHeight: 28).timeLabelET == label)
        }
        await store.shutdown()
    }

    @Test("In the day of the preview the weekend takes seven of thirty hours")
    func dayCurve() {
        let sessions = TradingCalendar(schedule: Self.schedule, fixedNow: moment(7, 10)).sessions(of: Self.monday)
        let curve = PeekDayCurve(sessions: sessions, start: moment(4, 20), end: moment(7, 20), points: [], closePnL: nil, statusText: nil)
        #expect(curve.fraction(at: moment(4, 20)) == 0)
        #expect(abs(curve.fraction(at: moment(6, 21)) - 7.0 / 30) < 1e-9)
        #expect(abs(curve.fraction(at: moment(7, 8)) - 18.0 / 30) < 1e-9)
        #expect(curve.fraction(at: moment(7, 20)) == 1)
    }

    @Test("In a chart the weekend is one band with its own dates Dec 5-6, Monday Dec 7 begins after it, and time without trades takes no room")
    func chartOfAWeekend() throws {
        func bar(_ time: Date) -> Bar {
            Bar(timestamp: time, open: 184, high: 184.2, low: 183.8, close: 184.1, volume: 100, interval: .minute5)
        }
        func run(_ start: Date, _ count: Int) -> [Bar] { (0..<count).map { bar(start.addingTimeInterval(Double($0) * 300)) } }
        // Friday from 7:00 PM, a pause, Saturday from noon to 2:00 PM, and on Sunday nothing before 2:00 PM.
        let bars = run(moment(4, 19), 24) + run(moment(5, 12), 25) + run(moment(6, 14), 96)
        var options = ChartFrameOptions()
        options.schedule = Self.schedule
        let frame = ChartGeometry.frame(bars: bars, box: ChartBox(x: 0, y: 0, width: 1_450, height: 400), options: options)
        #expect(frame.bands.map(\.session) == [.after, .weekend, .overnight])
        #expect(frame.separators.map(\.label) == ["Dec 5\u{2013}6", "Dec 7"])
        let weekend = try #require(frame.bands.first { $0.session == .weekend })
        #expect(abs(weekend.x - (frame.separators.first?.x ?? 0)) < 0.2)
        let sunday = 49
        #expect(bars[sunday].timestamp == moment(6, 14) && bars[sunday - 1].timestamp == moment(5, 14))
        let (step, pause) = (frame.x(forBarAt: 1) - frame.x(forBarAt: 0), frame.x(forBarAt: sunday) - frame.x(forBarAt: sunday - 1))
        #expect(abs(step - pause) < 1e-6)
        #expect(frame.xTicks.contains { $0.barIndex == sunday }, "Sunday 2 PM has a label although the candle before it was at 2 PM too.")
    }

    @Test("Where no time falls on a full hour, the first one and the one after each noon and midnight name their half of the day")
    func halvesOfTheDay() throws {
        func labels(_ start: Date, minutes: Int, count: Int, interval: BarInterval) -> [String] {
            let bars = (0..<count).map { index in
                Bar(
                    timestamp: start.addingTimeInterval(Double(index * minutes) * 60), open: 184, high: 184.2, low: 183.8, close: 184.1, volume: 100,
                    interval: interval
                )
            }
            var options = ChartFrameOptions()
            options.schedule = Self.schedule
            return ChartGeometry.frame(bars: bars, box: ChartBox(x: 0, y: 0, width: 1_450, height: 400), options: options).xTicks.map(\.label)
        }
        // Hours that begin at ten to the full hour, from Saturday 3:50 AM: no candle stands on a full hour.
        let odd = labels(moment(5, 3, 50), minutes: 60, count: 30, interval: .hour1).filter { $0.contains(":") }
        #expect(odd.count > 6 && odd.allSatisfy { $0.contains(":50") }, "\(odd)")
        let named = odd.filter { $0.hasSuffix("M") }
        #expect(odd.first == named.first && named.map { String($0.suffix(2)) } == ["AM", "PM", "AM"], "\(odd)")
        // On full hours the words stand there, and nowhere else.
        let even = labels(moment(5, 12), minutes: 5, count: 264, interval: .minute5)
        #expect(even.contains { $0 == "2 PM" } && even.allSatisfy { !$0.contains(":") || !$0.hasSuffix("M") }, "\(even)")
    }
}
