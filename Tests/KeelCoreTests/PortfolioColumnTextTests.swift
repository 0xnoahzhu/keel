import Foundation
@testable import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import Testing

/// A123: the columns of the positions in words, and the search of the chooser.
@Suite("A123: the words of the columns")
@MainActor
struct PortfolioColumnTextTests {
    private static let english = Localizer(choice: .english), chinese = Localizer(choice: .simplifiedChinese)

    private func withStore(_ language: AppLanguageChoice = .english, _ body: @MainActor (KeelStore) async throws -> Void) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock(), initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)
        try await body(store)
        await store.shutdown()
    }

    @Test("Every column has a name and a help in both languages, and the English name is the one of the prototype")
    func names() {
        for column in PortfolioColumnId.allCases {
            #expect(column.localizedLabel(using: Self.english) == column.label)
            for localizer in [Self.english, Self.chinese] {
                #expect(!column.localizedLabel(using: localizer).contains("portfolio."), "\(column)")
                let help = column.helpText(using: localizer)
                #expect(column == .symbol ? help == nil : help?.isEmpty == false && help?.contains("portfolio.") == false, "\(column)")
            }
        }
        for group in PortfolioColumnGroup.allCases {
            #expect(group.localizedTitle(using: Self.english) == group.title)
            #expect(!group.localizedTitle(using: Self.chinese).contains("portfolio."))
        }
        // What Keel works out itself says so in the help of its head, and nowhere else.
        #expect(PortfolioColumnId.beta.helpText(using: Self.english)?.contains("Keel") == true)
    }

    @Test("The cells say what they mean: two decimals, a dash for what is missing, nothing for what has no meaning")
    func cells() async throws {
        try await withStore { store in
            @MainActor func text(_ value: PortfolioColumnValue, isGain: Bool = false) -> String { store.columnText(value, isGain: isGain, isOption: false).0 }
            #expect(text(.meaningless) == "" && text(.missing) == KeelFormat.emDash)
            #expect(text(.price(181.2)) == "181.20" && text(.price(0.4321)) == "0.4321")
            #expect(text(.perShare(0.26)) == "0.26" && text(.perShare(0.525)) == "0.525" && text(.perShare(1.9666)) == "1.97")
            #expect(text(.percent(2, decimals: 2)) == "2.00%" && text(.number(0.031, decimals: 3)) == "0.031")
            #expect(text(.count(12_345)) == "12,345" && text(.count(3_400_000)) == KeelFormat.volume(3_400_000))
            #expect(text(.dayAhead(TradeDate(year: 2027, month: 2, day: 24), days: 82)) == "Feb 24 \u{00B7} 82 d")
            #expect(text(.fullDay(TradeDate(year: 2026, month: 12, day: 18))) == "Dec 18, 2026")
            #expect(text(.lastTrade(TradeDate(year: 2026, month: 12, day: 18), minute: 960)) == "Dec 18, 4:00 PM")
            #expect(text(.hours(from: 570, to: 960)) == "9:30 AM \u{2013} 4:00 PM" && text(.word(.easyToBorrow)) == "Easy")
            #expect(store.columnText(.gain(5), isGain: true, isOption: false).1 == .positive)
            #expect(store.columnText(.imbalanceLike, isGain: false, isOption: false).1 == .neutral)
        }
    }

    @Test("With all 114 columns shown every cell has its text in both languages, and an option stays empty where a stock speaks",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func allColumns(language: AppLanguageChoice) async throws {
        try await withStore(language) { store in
            for column in PortfolioColumnId.allCases { await store.setPortfolioColumnVisible(column, isVisible: true) }
            await store.market.settled()
            let tab = await store.portfolioViewModel().positionsTab
            #expect(tab.headers.count == 114 && !tab.hasDefaultColumns)
            func cell(_ id: String, _ column: PortfolioColumnId) -> String? {
                tab.rows.first { $0.positionId == id }?.cells.first { $0.columnKey == column.rawValue }?.text
            }
            for row in tab.rows where row.kind == .position {
                #expect(row.cells.count == 113)
                #expect(!row.cells.contains { $0.text.contains("portfolio.") }, "\(row.id)")
            }
            #expect(cell("NVDA", .strike) == "" && cell("TSLA-P340", .strike) == "340.00")
            #expect(cell("TSLA-P340", .dividendYield) == "" && cell("SPY", .nav)?.isEmpty == false && cell("NVDA", .nav) == "")
            #expect(cell("NVDA", .trades)?.isEmpty == false && cell("NVDA", .trades) != KeelFormat.emDash)
            #expect(cell("TSLA-P340", .localSymbol) == "TSLA  261218P00340000")
        }
    }

    @Test("The percentage of the unrealized P&L stands once: in its own column while that one is shown, else behind the amount (A248)")
    func percentageStandsOnce() async throws {
        try await withStore { store in
            func cells() async -> [(amount: String, percent: String?)] {
                await store.portfolioViewModel().positionsTab.rows.filter { $0.kind == .position }.compactMap { row in
                    guard let amount = row.cells.first(where: { $0.columnKey == "unr" })?.text else { return nil }
                    return (amount, row.cells.first { $0.columnKey == "unrp" }?.text)
                }
            }
            let before = await cells()
            #expect(before.count == 8 && before.allSatisfy { $0.amount.hasSuffix("%") && $0.percent == nil })

            await store.setPortfolioColumnVisible(.unrealizedPercent, isVisible: true)
            let both = await cells()
            #expect(both.count == before.count)
            // Nothing is lost: the two cells say together what the one said.
            for (old, new) in zip(before, both) { #expect("\(new.amount) \(new.percent ?? "")" == old.amount) }

            await store.setPortfolioColumnVisible(.unrealizedPercent, isVisible: false)
            #expect(await cells().map(\.amount) == before.map(\.amount))
        }
    }

    @Test("Only the figures of the shown columns are worked out")
    func onlyShown() async throws {
        try await withStore { store in
            let tab = await store.portfolioViewModel().positionsTab
            #expect(tab.headers.map(\.columnId) == PortfolioColumnId.defaultVisibleColumns)
            #expect(tab.rows.filter { $0.kind == .position }.allSatisfy { $0.cells.count == 9 })
            let needs = store.market.needsBySurface[.portfolio] ?? []
            #expect(!needs.contains { if case .columns = $0 { true } else { false } } && !needs.contains { if case .borrowFee = $0 { true } else { false } })
            #expect(needs.contains(.earnings("NVDA")) && !needs.contains(.earnings("SPY")))
        }
    }

    @Test("Find a column: by name and by help, and what is said when nothing can be added")
    func search() async throws {
        try await withStore { store in
            var chooser = await store.portfolioViewModel().columnChooser
            @MainActor func ids(_ text: String) -> [PortfolioColumnId] { chooser.found(text, localizer: Self.english).groups.flatMap(\.items).map(\.id) }
            #expect(chooser.found("", localizer: Self.english).groups.count == 9 && ids("").count == 104)
            #expect(ids("  DIV ").contains(.dividendYield) && ids("div").contains(.presentValueOfDividends) && !ids("div").contains(.trades))
            #expect(ids("borrowing").contains(.borrowFee), "The words of the help are found too.")
            #expect(chooser.found("value", localizer: Self.english).message == nil)
            #expect(chooser.found("diluted", localizer: Self.english).message == "Diluted cost is shown already.")
            #expect(chooser.found("zzz", localizer: Self.english).message == "No column with this name.")
            for column in PortfolioColumnId.allCases { await store.setPortfolioColumnVisible(column, isVisible: true) }
            chooser = await store.portfolioViewModel().columnChooser
            #expect(chooser.found("", localizer: Self.english).message == "Every column is shown.")
        }
    }
}

private extension PortfolioColumnValue {
    /// A figure with a sign that is no gain.
    static var imbalanceLike: Self { .signedNumber(-300, decimals: 0) }
}
