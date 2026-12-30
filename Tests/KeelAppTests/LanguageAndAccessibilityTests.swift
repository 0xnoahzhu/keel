// Chinese is taken from the catalog or written as escapes: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

@MainActor
@Suite("A10: every surface in Chinese, for VoiceOver, and in the display modes of macOS", .serialized)
struct LanguageAndAccessibilityTests {
    /// One picture of each kind of surface: pages, panels, windows, popovers, menus and the lock.
    nonisolated private static let surfaces = [
        "shell-portfolio", "shell-trade", "shell-charts", "shell-notifications", "portfolio-orders", "portfolio-filled",
        "portfolio-gallery", "trade-facts-and-hours", "trade-activity", "options-chain", "options-strategy-iron-condor",
        "peek-stock-position", "peek-option-position", "peek-symbol-book", "peek-working-order", "peek-fill", "peek-trading-day",
        "peek-order-details-coverage",
        "ticket-stock-limit-bracket", "ticket-option", "ticket-gtd-popover", "ticket-review-armed", "ticket-conditions-popover",
        "alert-window-price", "alert-window-position", "bell-popover", "settings-general-strip", "settings-trading",
        "settings-connection", "toolbar-search-empty", "lock-screen-stock", "menu-trade", "charts-replay"
    ]

    /// Names, codes, keys and typed commands that read the same in Chinese.
    private static let sameInChinese: Set<String> = [
        "Keel", "macOS", "Mac", "IB", "IBKR", "TWS", "Gateway", "Mobile", "Interactive", "Brokers", "Touch", "Esc", "esc", "Tab",
        "Space", "Delta", "Gamma", "Theta", "Vega", "Rho", "Beta", "Flex", "Query", "Look", "Ahead", "Lock", "Exit", "Google",
        "Yahoo", "Finance", "Dow", "Jones", "Briefing", "com", "SMART", "buy", "sell", "close", "aapl", "nvda", "stp", "Adaptive",
        "English", "Analyst", "Actions", "Return", "Delete", "Shift", "and", "App", "Command"
    ]

    /// Company names of the sample market: IB gives them in English.
    private static let companyWords: Set<String> =
        Set((CanonicalMarket.dataKitUniverseSymbols.compactMap { CanonicalMarket.instrument(for: $0)?.name }
            + LockSymbolList.builtInSymbols.map(\.name)).flatMap { $0.matches(of: #/[A-Za-z]+/#).map { String($0.output) } })

    /// Texts that others wrote: headlines, IB's answers and the names of the user's own things.
    private static func isForeign(_ text: String) -> Bool {
        !text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } && text.split(separator: " ").count > 5
    }

    /// A mark of the timeline that joins several events has a line for each, the time in front ("ET 11:05 AM"): a headline of IB is
    /// judged there as where it stands alone.
    private static func statements(in text: String) -> [String] {
        let lines = text.split(separator: "\n").map(String.init)
        guard lines.count > 1 else { return [text] }
        return lines.map { $0.replacing(#/^\u{7F8E}\u{4E1C} \d{1,2}:\d{2} [AP]M \u{00B7} /#, with: "") }
    }

    private static func englishWords(in text: String) -> [String] {
        text.matches(of: #/[A-Za-z]{3,}/#).map { String($0.output) }
            .filter { $0.contains(where: \.isLowercase) && !sameInChinese.contains($0) && !companyWords.contains($0) }
    }

    private func render(_ name: String, language: AppLanguageChoice) async throws -> SnapshotRunRecord {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a10-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try #require(SnapshotHarness.allCases.first { $0.name == name })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try await SnapshotHarness.renderSingleCase(item, outputDirectory: folder, language: language, scale: 1)
    }

    @Test("In Chinese no surface shows or speaks an English word, no text is cut off, and VoiceOver has a name for every control",
          arguments: surfaces)
    func surfaceInChinese(_ name: String) async throws {
        let record = try await render(name, language: .simplifiedChinese)
        let shown = record.drawnTexts.map(\.text) + record.spokenTexts
        let english = shown.flatMap(Self.statements).filter { !Self.isForeign($0) && !Self.englishWords(in: $0).isEmpty }
        #expect(english.isEmpty, "\(name): \(Set(english).sorted().joined(separator: " | "))")

        // The search is as wide as its field: the name of a company of any length ends there, and its help tag says it in full.
        let names = name.hasPrefix("toolbar-search") ? Set(CanonicalMarket.allInstruments.map(\.name)) : []
        let cut = record.drawnTexts.filter(\.isCutOff).map(\.text).filter { !names.contains($0) }
        #expect(cut.isEmpty, "\(name) cuts off: \(cut.sorted().joined(separator: " | "))")

        #expect(record.accessibility.checkedControlCount > 0)
        #expect(record.accessibility.isClean, "\(name): \(record.accessibility.issues)")
    }

    @Test("A81: in Chinese every line writes Eastern Time before the hour, and no comma of English stands after a Chinese word",
          arguments: ["trade-replay", "timeline-weekend", "trade-news", "mac-import", "charts-replay", "portfolio-orders", "notifications-page-narrow"])
    func easternTimeInChinese(_ name: String) async throws {
        let shown = try await render(name, language: .simplifiedChinese).drawnTexts.map(\.text)
        #expect(shown.contains { $0.contains("\u{7F8E}\u{4E1C}") }, "\(name)")
        let english = shown.filter { $0.contains(#/\bET\b|[\u{4E00}-\u{9FFF}], /#) }
        #expect(english.isEmpty, "\(name): \(english.joined(separator: " | "))")
    }

    @Test("Where text was cut off it is whole, in both languages (A21)",
          arguments: ["notifications-page-narrow", "sidebar-add-symbol", "alert-window-small", "peek-index"])
    func nothingCutOff(_ name: String) async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let record = try await render(name, language: language)
            // Trade lies behind the small window: there the name of the company gives way to the prices, and its help tag says it in full (`A153`).
            let names = name == "alert-window-small" ? Set(CanonicalMarket.allInstruments.map(\.name)) : []
            let cut = record.drawnTexts.filter(\.isCutOff).map(\.text).filter { !names.contains($0) }
            #expect(cut.isEmpty, "\(name) cuts off: \(cut.sorted().joined(separator: " | "))")
            if name == "peek-index", language == .english {
                // The heading says why nothing can be bought. The preview lies over the page and changes nothing under it (A225):
                // the page keeps `Show SPY`, as it has it without the preview.
                let texts = Set(record.drawnTexts.map(\.text))
                #expect(texts.contains { $0.hasPrefix("An index cannot be") } && texts.contains { $0.hasSuffix("ETF.") })
                #expect(texts.contains("Show SPY"))
            }
        }
    }

    @Test("In English every control has a name and a role too, and nothing important hangs at the lower edge",
          arguments: ["shell-portfolio", "shell-trade", "options-chain", "ticket-stock-limit-bracket", "bell-popover", "lock-screen-stock"])
    func surfaceInEnglish(_ name: String) async throws {
        let record = try await render(name, language: .english)
        #expect(record.accessibility.isClean, "\(name): \(record.accessibility.issues)")
    }

    // MARK: Choices

    @Test("VoiceOver reads and presses each segment, tab and chip of a drawn control")
    func choicesForVoiceOver() throws {
        var chosen: [String] = []
        let segments = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "day", title: "DAY"),
                KeelSegmentItem(id: "gtc", title: "GTC"),
                KeelSegmentItem(id: "ioc", title: "IOC", isEnabled: false, disabledReason: "Only in regular hours")
            ],
            selectedId: "day",
            accessibilityLabel: "Time in force"
        )
        segments.frame = CGRect(x: 0, y: 0, width: 150, height: 22)
        segments.onSelect = { chosen.append($0) }
        #expect(segments.accessibilityLabel() == "Time in force")

        let children = try #require(segments.accessibilityChildren() as? [KeelChoiceElement])
        #expect(children.map { $0.accessibilityLabel() } == ["DAY", "GTC", "IOC"])
        #expect(children.map { $0.accessibilityValue() as? Int } == [1, 0, 0])
        #expect(children.allSatisfy { $0.accessibilityRole() == .radioButton })
        #expect(children[2].accessibilityHelp() == "Only in regular hours")
        #expect(children[1].accessibilityPerformPress())
        #expect(!children[2].accessibilityPerformPress())
        #expect(chosen == ["gtc"])
        #expect((segments.accessibilityChildren() as? [KeelChoiceElement])?.map { $0.accessibilityValue() as? Int } == [0, 1, 0])

        let tabs = KeelTabBar(tabs: [KeelTabItem(id: "a", title: "Orders", countText: "4"), KeelTabItem(id: "b", title: "Filled")], selectedTabId: "b")
        tabs.frame = CGRect(x: 0, y: 0, width: 200, height: 28)
        let tabElements = try #require(tabs.accessibilityChildren() as? [KeelChoiceElement])
        #expect(tabElements.map { $0.accessibilityLabel() } == ["Orders 4", "Filled"])
        #expect(tabElements.map { $0.accessibilityValue() as? Int } == [0, 1])
    }

    @Test("A chip follows its title until it is given a name of its own, and a field passes its name to the text inside")
    func namesFollowTheText() throws {
        let chip = KeelChip(title: "NVDA")
        chip.title = "AAPL"
        #expect(chip.accessibilityLabel() == "AAPL")
        chip.setAccessibilityLabel("Only AAPL")
        chip.title = "TSLA"
        #expect(chip.accessibilityLabel() == "Only AAPL")

        let field = KeelTextField(placeholder: "Symbol")
        let input = try #require(field.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(input.accessibilityLabel() == "Symbol")
        field.placeholder = "Name"
        #expect(input.accessibilityLabel() == "Name")
        field.setAccessibilityLabel("Note")
        field.placeholder = "Optional"
        #expect(input.accessibilityLabel() == "Note")
    }

    // MARK: Display Modes

    @Test("The display options of macOS reach the theme of every window, and tell the surfaces only when they change")
    func displayOptions() async throws {
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: TestClock(), effects: .silent(), seedCanonicalData: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let window = MainWindowController(store: store, createLiveWindow: false)
        let before = AppearanceAndAccessibilityApplier.resolveTheme(from: store)
        #expect(!before.reduceTransparency && !before.increaseContrast && !before.showBorders && !before.reduceMotion)

        store.setDisplayOptions(reduceTransparency: true, increaseContrast: true, showBorders: true, reduceMotion: true)
        let version = store.stateVersion
        store.setDisplayOptions(reduceTransparency: true, increaseContrast: true, showBorders: true, reduceMotion: true)
        #expect(store.stateVersion == version)

        let theme = AppearanceAndAccessibilityApplier.resolveTheme(from: store)
        #expect(theme.reduceTransparency && theme.increaseContrast && theme.showBorders && theme.reduceMotion)
        // AppKit itself puts the high-contrast variant in its place; the base name must stay the chosen one.
        let dark = AppearanceAndAccessibilityApplier.resolveAppearance(for: .dark, increaseContrast: true)
        #expect(dark?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        #expect(AppearanceAndAccessibilityApplier.resolveAppearance(for: .light)?.name == .aqua)
        #expect(AppearanceAndAccessibilityApplier.resolveAppearance(for: .auto) == nil)
        await window.shutdown()
        await store.shutdown()
    }

    @Test("Edit > Copy writes contracts and sides in the user's language")
    func copiedRows() async throws {
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let position = try #require(store.effectivePositions.first { $0.contract.symbol == "TSLA" && $0.contract.option != nil })
        let order = try #require(store.effectiveOpenOrders.first)
        func copied() throws -> String {
            store.setSelection(.position(id: position.id))
            let row = try #require(store.copyableSelectionText())
            store.setSelection(.order(id: order.id))
            return row + "\n" + (try #require(store.copyableSelectionText()))
        }
        let english = try copied()
        #expect(english.contains(position.contract.displayLabel))
        #expect(english.contains(order.side == .buy ? "BUY " : "SELL "))
        try await store.changeSetting(.language(.simplifiedChinese))
        let chinese = try copied()
        #expect(chinese.range(of: "Put|Call|Dec|BUY|SELL", options: .regularExpression) == nil, "\(chinese)")
        #expect(chinese.contains("TSLA 12\u{6708}"))
        await store.shutdown()
    }

    @Test("More contrast makes text and lines stand out more, in light and in dark", arguments: [NSAppearance.Name.aqua, .darkAqua])
    func contrast(_ name: NSAppearance.Name) throws {
        func brightness(_ color: NSColor) throws -> CGFloat {
            var value: CGFloat = 0
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                value = color.usingColorSpace(.sRGB).map { $0.brightnessComponent * $0.alphaComponent + (1 - $0.alphaComponent) * (name == .aqua ? 1 : 0) } ?? 0
            }
            return value
        }
        let plain = KeelTheme()
        let strong = KeelTheme(increaseContrast: true)
        let paper = try brightness(plain.panel)
        #expect(abs(try brightness(strong.muted) - paper) >= abs(try brightness(plain.muted) - paper))
        #expect(abs(try brightness(strong.line) - paper) > abs(try brightness(plain.line) - paper))
    }
}
