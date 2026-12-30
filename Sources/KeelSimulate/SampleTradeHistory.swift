import Foundation
import KeelDomain

/// The invented trades of the sample account, as IBKR would state them: an account that has imported its statement through November.
public enum SampleTradeHistory {
    /// The first day of the invented statements.
    static let firstDay = TradeDate(year: 2026, month: 4, day: 1)
    /// The last day of the statement the sample account starts with. The days after it are not imported yet.
    static let lastDay = TradeDate(year: 2026, month: 11, day: 30)

    /// The statement from April 1 through `day`, made early on the next morning.
    public static func statement(through day: TradeDate) -> SampleStatement {
        SampleStatement(
            account: CanonicalMarket.accountId,
            period: firstDay...max(firstDay, day),
            generatedAt: day.addingCalendarDays(1).easternDate(minuteOfDay: 7 * 60),
            trades: trades.filter { $0.tradeDate <= day },
            dividends: dividends.filter { $0.day <= day }
        )
    }

    static let trades: [RecordedTrade] = lines.split(separator: "\n").compactMap { trade(String($0)) }

    /// The invented dividends of the sample account, after withholding tax (`design/mockup-src/app/parts/portfolio.js`, `DIVS`).
    static let dividends: [RecordedDividend] = dividendLines.split(separator: "\n").compactMap { dividend(String($0)) }

    private static func dividend(_ line: String) -> RecordedDividend? {
        let parts = line.split(separator: " ").map(String.init)
        guard parts.count == 3, let days = Int(parts[0]), let amount = Decimal(string: parts[2]) else { return nil }
        return RecordedDividend(
            account: CanonicalMarket.accountId,
            kind: .dividend,
            contract: RecordedContract(symbol: parts[1]),
            day: CanonicalMarket.canonicalTradeDate.addingCalendarDays(days),
            amount: amount
        )
    }

    /// `days before December 4`, `minute`, `quantity`, `price`, `commission`, `profit`, `how an option ended`, `contract`.
    private static func trade(_ line: String) -> RecordedTrade? {
        let parts = line.split(separator: " ", maxSplits: 7).map(String.init)
        guard parts.count == 8, let days = Int(parts[0]), let minute = Int(parts[1]), let quantity = Decimal(string: parts[2]),
              let price = Decimal(string: parts[3]), let commission = Decimal(string: parts[4]) else { return nil }
        let day = CanonicalMarket.canonicalTradeDate.addingCalendarDays(days)
        let time = day.easternDate(minuteOfDay: minute)
        let contract = contract(parts[7])
        let profit = parts[5] == "-" ? nil : Decimal(string: parts[5]), end = parts[6] == "-" ? [] : [parts[6]]
        return RecordedTrade(
            account: CanonicalMarket.accountId,
            contract: contract,
            time: time,
            tradeDate: SessionSchedule.usEquities.tradeDate(at: time),
            signedQuantity: quantity,
            price: price,
            amount: -quantity * price * Decimal(contract.multiplier),
            commission: -commission,
            realizedProfit: profit,
            codes: [profit == nil ? "O" : "C"] + end
        )
    }

    /// `NVDA`, or `NVDA 20260515 210 C`.
    private static func contract(_ name: String) -> RecordedContract {
        let words = name.split(separator: " ").map(String.init)
        guard words.count == 4, let expiry = TradeDate(yyyymmdd: words[1]), let strike = Decimal(string: words[2]) else {
            return RecordedContract(symbol: name)
        }
        return RecordedContract(symbol: words[0], option: .init(expiry: expiry, strike: strike, right: words[3] == "C" ? .call : .put))
    }

    private static let lines = """
        -242 696 50 378.22 0.35 - - TSLA
        -240 613 200 210.98 0.7 - - NVDA
        -238 800 2 7.4 1.3 - - NVDA 20260515 210 C
        -235 668 150 207.18 0.53 - - AAPL
        -232 900 -50 384.68 0.88 321.77 - TSLA
        -228 701 60 426.45 0.35 - - MSFT
        -226 1010 80 189.99 0.35 - - AMZN
        -221 389 200 108.55 0.7 - - AMD
        -219 1070 200 60.2 0.7 - - PLTR
        -214 827 100 171.9 0.35 - - GOOGL
        -211 630 -2 11.85 1.3 887.4 - NVDA 20260515 210 C
        -210 951 50 239.55 0.35 - - JPM
        -207 621 -100 58.18 0.51 -202.86 - PLTR
        -207 872 -100 58.38 0.51 -182.86 - PLTR
        -203 925 40 258.31 0.35 - - COIN
        -200 743 -1 9.1 1 - - TSLA 20260618 330 P
        -200 1137 -40 245.88 0.62 -498.17 - COIN
        -199 939 -80 203.66 0.8 1092.45 - AMZN
        -196 933 200 222.2 0.7 - - NVDA
        -190 909 -100 160.05 0.79 -1186.14 - GOOGL
        -189 655 100 428.2 0.35 - - QQQ
        -179 301 40 188.19 0.35 - - AVGO
        -172 775 3 4.2 1.95 - - AAPL 20260717 240 C
        -172 1150 150 33.25 0.53 - - SMCI
        -171 933 -150 33.8 0.67 81.3 - SMCI
        -169 980 1 0 0 909 Ep TSLA 20260618 330 P
        -165 539 60 415.11 0.35 - - TSLA
        -164 927 -50 252.31 0.7 636.95 - JPM
        -161 923 -60 427.79 1.06 759.39 - TSLA
        -158 707 60 418.54 0.35 - - MSFT
        -155 852 -40 184.26 0.55 -158.1 - AVGO
        -150 818 -400 274.05 4.45 22978.15 - NVDA
        -147 630 120 128.62 0.42 - - MU
        -144 848 0.5 984.75 0.35 - - COST
        -140 834 150 85.52 0.53 - - AMD
        -140 980 -3 0 0 -1261.95 Ep AAPL 20260717 240 C
        -137 661 -2 3.35 1.3 - - AMD 20260821 150 C
        -133 968 150 59.3 0.53 - - PLTR
        -128 921 -120 112.83 0.8 -1896.02 - MU
        -123 711 300 17.47 1.05 - - INTC
        -120 319 -150 197.06 1.35 -1519.88 - AAPL
        -116 955 -150 60.18 0.78 130.69 - PLTR
        -115 860 2 1.2 1.3 427.4 - AMD 20260821 150 C
        -112 640 -100 64.1 0.54 - - PLTR
        -109 748 100 199.76 0.35 - - AMZN
        -108 875 1 8.6 1 - - QQQ 20260918 520 P
        -105 930 100 69.35 0.35 -525.89 - PLTR
        -102 892 -300 19.06 1.21 474.74 - INTC
        -101 690 200 215.55 0.7 - - NVDA
        -100 740 150 212.03 0.53 - - AAPL
        -95 954 50 423.27 0.35 - - COIN
        -94 675 -100 535.9 1.84 10767.81 - QQQ
        -92 405 40 402.33 0.35 - - TSLA
        -87 753 50 434.48 0.35 - - MSFT
        -87 805 -40 416.42 0.81 562.44 - TSLA
        -86 878 60 165.9 0.35 - - TSM
        -84 868 -100 195.07 0.89 -470.24 - AMZN
        -81 910 -1 12.4 1 378 - QQQ 20260918 520 P
        -80 904 -50 401.7 0.91 -1079.76 - COIN
        -79 692 400 14.31 1.4 - - SOFI
        -78 702 -40 384.2 0.78 - - COIN
        -77 783 -1 6.9 1 - - MSFT 20261016 430 P
        -74 973 -350 90.06 2.1 -3020.33 - AMD
        -72 887 -0.5 1021.77 0.36 17.8 - COST
        -70 703 120 174.76 0.42 - - GOOGL
        -66 701 100 205.29 0.35 - - AAPL
        -64 570 20 594.53 0.35 - - META
        -60 845 40 311.6 0.35 2902.87 - COIN
        -60 1138 -60 180.27 0.65 861.2 - TSM
        -58 815 -200 192.88 1.78 -4536.48 - NVDA
        -53 911 100 105.67 0.35 - - MU
        -53 1101 -400 13.22 1.55 -438.95 - SOFI
        -51 848 10 992.57 0.35 - - NFLX
        -49 980 1 0 0 689 Ep MSFT 20261016 430 P
        -46 664 -50 461.05 0.99 1750.2 - MSFT
        -45 817 80 173.77 0.35 - - ARM
        -44 679 2 5.15 1.3 - - NVDA 20261120 200 C
        -39 655 200 175.1 0.7 - - NVDA
        -39 756 100 75.5 0.35 - - UBER
        -39 1096 -120 171.29 0.99 -417.81 - GOOGL
        -37 852 -100 122.95 0.69 1726.96 - MU
        -37 910 150 113.2 0.53 - - AMD
        -36 743 -1 10.2 1 - - META 20261120 600 C
        -30 1005 -10 1040.38 0.64 477.11 - NFLX
        -28 780 100 122.44 0.35 - - AMD
        -25 739 -80 150.38 0.68 -1872.23 - ARM
        -24 659 100 227.41 0.35 - - AAPL
        -21 813 1 6.3 1 388 - META 20261120 600 C
        -18 863 -50 72.89 0.45 -131.12 - UBER
        -17 625 100 175.9 0.35 - - NVDA
        -14 910 -50 75.93 0.46 20.87 - UBER
        -14 980 -2 0 0 -1031.3 Ep NVDA 20261120 200 C
        -11 650 50 364.19 0.35 - - TSLA
        -11 829 -50 354.85 0.84 -468.19 - TSLA
        -10 820 100 174.4 0.35 - - NVDA
        -9 745 50 439.87 0.35 - - MSFT
        -9 795 100 175.48 0.35 - - NVDA
        -4 585 100 571.3 1 - - SPY
        -4 958 -100 131.2 1 1429 - AMD
        -3 662 100 498 1 - - QQQ
        -2 631 20 581.4 1 - - META
        -2 845 -2 9.8 1.3 - - TSLA 20261218 340 P
        -1 80 200 136.4 1 - - AMD
        -1 912 -50 448.2 1 904 - MSFT
        """

    private static let dividendLines = """
        -205 AAPL 34.43
        -178 NVDA 85
        -176 MSFT 92.82
        -165 QQQ 67.15
        -87 NVDA 42.5
        -85 MSFT 131.5
        -22 AAPL 80.33
        """
}

/// Until the person imports a statement, the tab History shows these.
extension SimulatedBroker: BrokerSampleHistory {
    public func sampleStatements() async -> [SampleStatement] {
        [SampleTradeHistory.statement(through: SampleTradeHistory.lastDay)]
    }
}
