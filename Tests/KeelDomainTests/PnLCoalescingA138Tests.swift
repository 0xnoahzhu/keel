import Foundation
import Testing
@testable import KeelDomain

@Suite("A138 — BrokerEventHub PnL Coalescing & Turn Preservation")
struct PnLCoalescingA138Tests {
    private static let account = AccountNumber("DU0000000")

    @Test("Monotonic accountPnLUpdated and positionPnLUpdated bursts coalesce without losing last values")
    func monotonicBurstsCoalesce() async {
        let hub = BrokerEventHub()
        let feed = hub.feed()

        for i in 0..<100 {
            hub.publish(.accountPnLUpdated(
                accountId: Self.account,
                pnl: LiveAccountPnLUpdate(dayPnL: Double(i) * 10, unrealizedPnL: Double(i) * 20, realizedPnL: 50)
            ))
            hub.publish(.positionPnLUpdated(
                accountId: Self.account,
                positionId: "pos-nvda",
                marketPrice: 180 + Double(i) * 0.1,
                dayPnL: Double(i) * 5,
                unrealizedPnL: Double(i) * 15,
                realizedPnL: 0
            ))
        }
        hub.finishAll()

        var acctUpdates: [LiveAccountPnLUpdate] = []
        var posUpdates: [(price: Double?, day: Double?, unreal: Double?, real: Double?)] = []
        for await event in feed.events {
            switch event {
            case .accountPnLUpdated(_, let pnl):
                acctUpdates.append(pnl)
            case .positionPnLUpdated(_, _, let price, let day, let unreal, let real):
                posUpdates.append((price, day, unreal, real))
            default:
                break
            }
        }

        #expect(acctUpdates.count <= 2)
        #expect(acctUpdates.last?.dayPnL == 990)
        #expect(acctUpdates.last?.unrealizedPnL == 1980)
        #expect(acctUpdates.last?.realizedPnL == 50)

        #expect(posUpdates.count <= 2)
        #expect(posUpdates.last?.price == 189.9)
        #expect(posUpdates.last?.day == 495)
        #expect(posUpdates.last?.unreal == 1485)
    }

    @Test("Coalesced PnL events preserve optional fields from replaced earlier updates")
    func preservesOptionalFieldsAcrossPartialUpdates() async {
        let hub = BrokerEventHub()
        let stream = hub.subscribe()

        hub.publish(.accountPnLUpdated(
            accountId: Self.account,
            pnl: LiveAccountPnLUpdate(dayPnL: 1200, unrealizedPnL: 4500, realizedPnL: 300)
        ))
        hub.publish(.accountPnLUpdated(
            accountId: Self.account,
            pnl: LiveAccountPnLUpdate(dayPnL: 1250, unrealizedPnL: nil, realizedPnL: nil)
        ))

        hub.publish(.positionPnLUpdated(
            accountId: Self.account,
            positionId: "pos-1",
            marketPrice: 184.50,
            dayPnL: 500,
            unrealizedPnL: 2400,
            realizedPnL: 100
        ))
        hub.publish(.positionPnLUpdated(
            accountId: Self.account,
            positionId: "pos-1",
            marketPrice: nil,
            dayPnL: nil,
            unrealizedPnL: 2550,
            realizedPnL: nil
        ))
        hub.finishAll()

        var gotAccount: LiveAccountPnLUpdate?
        var gotPos: (Double?, Double?, Double?, Double?)?
        for await event in stream {
            switch event {
            case .accountPnLUpdated(_, let pnl):
                gotAccount = pnl
            case .positionPnLUpdated(_, "pos-1", let p, let d, let u, let r):
                gotPos = (p, d, u, r)
            default:
                break
            }
        }

        #expect(gotAccount == LiveAccountPnLUpdate(dayPnL: 1250, unrealizedPnL: 4500, realizedPnL: 300))
        #expect(gotPos?.0 == 184.50)
        #expect(gotPos?.1 == 500)
        #expect(gotPos?.2 == 2550)
        #expect(gotPos?.3 == 100)
    }

    @Test("Alert feed preserves turning points on account dayPnL and both position dayPnL and unrealizedPnL")
    func alertFeedPreservesPnLTurns() async {
        let hub = BrokerEventHub()
        let feed = hub.feed()

        // Account dayPnL spikes across a threshold (-100 -> -2500 -> -200): trough -2500 must not be lost!
        hub.publish(.accountPnLUpdated(accountId: Self.account, pnl: LiveAccountPnLUpdate(dayPnL: -100)))
        hub.publish(.accountPnLUpdated(accountId: Self.account, pnl: LiveAccountPnLUpdate(dayPnL: -2500)))
        hub.publish(.accountPnLUpdated(accountId: Self.account, pnl: LiveAccountPnLUpdate(dayPnL: -200)))

        // Position dayPnL monotonic (-10, -20, -30), while unrealizedPnL spikes up to +5000 and returns to +1000!
        hub.publish(.positionPnLUpdated(accountId: Self.account, positionId: "pos-a", marketPrice: 100, dayPnL: -10, unrealizedPnL: 1000, realizedPnL: 0))
        hub.publish(.positionPnLUpdated(accountId: Self.account, positionId: "pos-a", marketPrice: 120, dayPnL: -20, unrealizedPnL: 5000, realizedPnL: 0))
        hub.publish(.positionPnLUpdated(accountId: Self.account, positionId: "pos-a", marketPrice: 105, dayPnL: -30, unrealizedPnL: 1000, realizedPnL: 0))
        hub.finishAll()

        var acctDays: [Double] = []
        var posUnreal: [Double] = []
        for await event in feed.events {
            switch event {
            case .accountPnLUpdated(_, let pnl):
                if let d = pnl.dayPnL { acctDays.append(d) }
            case .positionPnLUpdated(_, "pos-a", _, _, let u, _):
                if let u { posUnreal.append(u) }
            default:
                break
            }
        }

        #expect(acctDays.contains(-2500))
        #expect(acctDays.last == -200)
        #expect(posUnreal.contains(5000))
        #expect(posUnreal.last == 1000)
    }
}
