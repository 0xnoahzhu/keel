import Foundation
import KeelDomain

/// The price of the market that came closest to filling a working order: only since it was placed, and only in the hours it works in.
/// Where neither is known there is none, and the preview says nothing (A87, REH-O4, REH-P12).
struct PeekClosestPrice: Equatable {
    let price: Double
    let moment: Date
    /// It comes from the candle of a whole day.
    let isDaily: Bool

    /// `waitsForLower`: a buy limit and a sell stop wait for a lower price, the others for a higher one.
    static func of(
        _ order: Order,
        placedAt: Date?,
        waitsForLower: Bool,
        fiveMinuteBars: [Bar],
        dailyBars: [Bar],
        last: Double?,
        now: Date,
        schedule: SessionSchedule
    ) -> PeekClosestPrice? {
        guard let placedAt else { return nil }
        let hours = order.fillingHours
        func price(_ bar: Bar) -> Double { waitsForLower ? bar.low : bar.high }
        var candidates = fiveMinuteBars
            .filter { $0.timestamp >= placedAt && worksAt($0.timestamp, hours, schedule) }
            .map { PeekClosestPrice(price: price($0), moment: $0.timestamp, isDaily: false) }
        if let first = fiveMinuteBars.first, placedAt < first.timestamp {
            // Of the day it was placed on nobody knows which part of the candle came after it.
            let placedDay = EasternWallTime(date: placedAt).calendarDate
            candidates += dailyBars
                .filter { PeekStageBuilder.calendarDate(of: $0) > placedDay && $0.timestamp < first.timestamp }
                .map { PeekClosestPrice(price: price($0), moment: $0.timestamp, isDaily: true) }
        }
        // The candle in which the order was placed is left out: nobody knows which part of it came later. Until a whole one has passed
        // the price of now alone says nothing about how close the market was (A111).
        if !candidates.isEmpty, let last, last.isFinite, last > 0, worksAt(now, hours, schedule) {
            candidates.append(PeekClosestPrice(price: last, moment: now, isDaily: false))
        }
        return candidates.filter { $0.price.isFinite && $0.price > 0 }.min {
            $0.price == $1.price ? $0.moment < $1.moment : waitsForLower ? $0.price < $1.price : $0.price > $1.price
        }
    }

    /// Whether an order with these hours can fill at a moment.
    static func worksAt(_ moment: Date, _ hours: TradingHoursChoice, _ schedule: SessionSchedule) -> Bool {
        hours.covers(schedule.session(at: moment))
    }

    /// `0.40 above`: on which side of the order's price it was, by its sign.
    func distance(from orderPrice: Double) -> String {
        let gap = price - orderPrice
        return "\(KeelFormat.priceDistance(abs(gap), near: price)) \(gap < 0 ? "below" : "above")"
    }
}

extension KeelStore {
    /// The option contract that the preview is about, when it is about one.
    func previewedOption(_ target: PeekResolvedTarget) -> Contract? {
        let contract: Contract? = switch target {
        case .optionPosition(let id, _): effectivePositions.first { $0.id == id }?.contract
        case .optionContract(let contract): contract
        case .workingOrder(let id, _): effectiveOpenOrders.first { $0.id == id && !$0.isCombo }?.contract
        case .cancelledOrder(let id, _): effectiveCompletedOrders.first { $0.order.id == id && !$0.order.isCombo }?.order.contract
        case .fill(let id, _): resolvedAllExecutionsForPeek().first { $0.id == id || $0.execId == id }?.contract
        case .alert(let id, _): alertEngineState.rules.first { $0.id == id }?.subject.contract
        case .stockPosition, .severalPositions, .symbol, .index, .notification, .tradingDay, .trade: nil
        }
        return contract?.kind == .option ? contract : nil
    }
}
