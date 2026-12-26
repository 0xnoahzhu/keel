import AppKit
import KeelTestSupport
import Testing
import WebKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Cards of invented trades, as the window Make Card would show them.
@MainActor
enum SampleCard: CaseIterable {
    case gain, longNumbers, shortLoss, brokenShare, amountOnly, wholeStock, live

    private static let today = TradeDate(year: 2026, month: 12, day: 4)
    private static func day(_ month: Int, _ day: Int) -> TradeDate { TradeDate(year: 2026, month: month, day: day) }

    private static func trade(
        _ symbol: String, _ date: TradeDate, _ quantity: String, _ price: String, realized: String? = nil, option: RecordedContract.Option? = nil
    ) -> RecordedTrade {
        let quantity = Decimal(string: quantity)!, price = Decimal(string: price)!
        return RecordedTrade(
            account: "DU0000000", contract: RecordedContract(symbol: symbol, option: option), time: date.easternDate(minuteOfDay: 600), tradeDate: date,
            signedQuantity: quantity, price: price, amount: -quantity * price * Decimal(option?.multiplier ?? 1), commission: -1,
            realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: [realized == nil ? "O" : "C"]
        )
    }

    func page(_ style: CardStyle, _ language: SupportedLanguage, choices: CardChoices = CardChoices(), isPaper: Bool = false, company: String = "NVIDIA Corporation") throws -> CardPage {
        let option = RecordedContract.Option(expiry: Self.day(12, 18), strike: Decimal(string: "182.5")!, right: .call)
        var trades: [RecordedTrade], subject: CardSubject?, account = CardAccount()
        switch self {
        case .gain: trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100"), Self.trade("NVDA", Self.day(9, 21), "-100", "120", realized: "1998")]
        case .longNumbers:
            // More than a thousand percent, and an amount of eight digits.
            trades = [
                Self.trade("NVDA", Self.day(9, 1), "9000", "1.1", option: option),
                Self.trade("NVDA", Self.day(11, 20), "-9000", "26.25", realized: "22634999.12", option: option)
            ]
        case .shortLoss: trades = [Self.trade("BRK B", Self.day(9, 8), "-50", "200"), Self.trade("BRK B", Self.day(9, 10), "50", "210", realized: "-502")]
        case .brokenShare: trades = [Self.trade("SPY", Self.day(9, 8), "12.3456", "600"), Self.trade("SPY", Self.day(9, 8), "-12.3456", "590", realized: "-125.46")]
        case .amountOnly:
            trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100"), Self.trade("NVDA", Self.day(9, 21), "-100", "80", realized: "-2001.75")]
            subject = .allTime
        case .wholeStock:
            trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100"), Self.trade("NVDA", Self.day(9, 21), "-100", "80", realized: "-2001.75")]
            subject = .stock("NVDA")
        case .live:
            trades = []
            subject = .today
            account = CardAccount(positions: [], dayResult: Decimal(string: "-12841.55"), netLiquidation: 1_204_311)
        }
        let book = CardBook(trades: trades, today: Self.today)
        let facts = try book.facts(subject ?? .trade(#require(trades.last).id), account: account).get()
        let words = CardWords(localizer: Localizer(language: language), today: Self.today) { $0 == "NVDA" ? company : "Berkshire Hathaway Inc. Class B" }
        return words.page(
            facts, style: style, choices: choices, isPaper: isPaper, now: Self.today.easternDate(minuteOfDay: 700), candles: nil, isWaiting: false
        )
    }
}

/// The pages of the 30 styles in the web view of the app, in a window that nobody sees (`PLAN.md` `A61`).
@Suite("Pages of the result cards", .serialized)
@MainActor
struct CardPageTests {
    private func withPage(_ body: @MainActor (CardPageView) async throws -> Void) async throws {
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 498, height: 740), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = CardPageView(log: KeelLog(sink: nil))
        page.ground = KeelTheme.default.sunk
        window.contentView = page
        page.layoutSubtreeIfNeeded()
        defer {
            page.end()
            window.contentView = nil
            window.close()
        }
        try await body(page)
    }

    private func say<T>(_ page: CardPageView, _ script: String) async throws -> T {
        try #require(try await page.web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? T)
    }

    @Test(
        "Every style, in both languages, with every kind of number: no text is cut", .timeLimit(.minutes(4)),
        arguments: [SupportedLanguage.english, .simplifiedChinese], [1...10, 11...20, 21...30]
    )
    func nothingIsCut(language: SupportedLanguage, numbers: ClosedRange<Int>) async throws {
        try await withPage { page in
            var faults: [String] = []
            for style in CardStyle.all where numbers.contains(style.number) {
                for sample in SampleCard.allCases {
                    page.show(try sample.page(style, language, isPaper: sample == .gain))
                    try await page.whenDrawn()
                    let text: String = try await say(page, "return keel.text()")
                    if sample == .longNumbers || sample == .amountOnly, text.contains("\u{2026}") { faults.append("\(style.number) \(language) \(sample): a strike or a date is shortened") }
                    // The amount alone says as well as a percentage that it was a loss.
                    if sample == .amountOnly, style.isQuiet {
                        let isLoss: Bool = try await say(page, "return !!document.querySelector('.qc\(style.number)-loss')")
                        if !isLoss { faults.append("\(style.number) \(language): a loss looks like a gain") }
                    }
                    let cut: [String] = try await say(page, "return keel.cut()")
                    faults += cut.map { "\(style.number) \(language) \(sample): \($0)" }
                    let whole: String = try await say(page, "return document.getElementById('stage').outerHTML")
                    if whole.contains("undefined") || whole.contains("NaN") || text.contains("cards.") { faults.append("\(style.number) \(language) \(sample): a hole in the page") }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
            #expect(page.files.refused.isEmpty)
        }
    }

    @Test("A card about several trades names its days once; while the course of the day is on its way no line stands for it (A117)", .timeLimit(.minutes(2)))
    func daysOnceAndNoFalseLine() async throws {
        try await withPage { page in
            for style in CardStyle.all where !style.isQuiet {
                for (sample, span) in [(SampleCard.amountOnly, "Dec 4, 2026"), (.wholeStock, "Sep 21, 2026")] {
                    page.show(try sample.page(style, .english))
                    try await page.whenDrawn()
                    let text: String = try await say(page, "return keel.text()")
                    // On one line; the chart of the sea has the first day at the beginning of its course as well.
                    let once = text.components(separatedBy: "Sep 1 \u{2192} \(span)").count + text.components(separatedBy: "Sep 1, 2026 \u{2192} \(span)").count - 2
                    #expect(once == (style.number == 4 && sample == .wholeStock ? 0 : 1), "\(style.number) \(sample): \(text)")
                    #expect(text.components(separatedBy: "Sep 1").count - 1 == (style.number == 4 && sample == .amountOnly ? 2 : 1), "\(style.number) \(sample): \(text)")
                }
            }
            let chart = try #require(CardStyle.all.first { $0.number == 15 })
            var empty: [Int] = []
            for waits in [false, true] {
                var card = try SampleCard.live.page(chart, .english)
                card.card.wait = waits
                page.show(card)
                try await page.whenDrawn()
                empty.append(try await say(page, "return [...document.querySelectorAll('path')].filter(p => p.getAttribute('d') === 'M0 0').length"))
            }
            #expect(empty[1] > empty[0], "The line is empty while it waits: \(empty)")
        }
    }

    @Test("The figures are those of the approved drawings: as wide as they are, in the font that was seen", .timeLimit(.minutes(4)))
    func figuresAsSeen() async throws {
        try await withPage { page in
            for number in [1, 15] {
                let style = try #require(CardStyle.all.first { $0.number == number })
                page.show(try SampleCard.gain.page(style, .english))
                try await page.whenDrawn()
                let sheet: String = try await say(page, "return document.documentElement.outerHTML")
                #expect(!sheet.contains("tabular-nums"))
            }
            // The font is there on this Mac: a name that macOS does not know would give the width of the second one.
            let widths: [Double] = try await say(page, """
                const c = document.createElement('canvas').getContext('2d');
                return ['"Arial Rounded MT Bold",monospace', 'monospace'].map(f => {c.font = '700 100px ' + f; return c.measureText('+19.9%').width;});
                """)
            #expect(widths[0] != widths[1])
        }
    }

    /// macOS sets the letters of its own font wider apart the smaller they are: measured at another size, a long name ran into the sail.
    @Test("The room of a text is worked out with the width that it is drawn with", .timeLimit(.minutes(2)))
    func widthAsDrawn() async throws {
        try await withPage { page in
            page.show(try SampleCard.gain.page(try #require(CardStyle.all.first { $0.number == 2 }), .english, company: "Advanced Micro Devices"))
            try await page.whenDrawn()
            let width: Double = try await say(page, """
                const e = [...document.querySelectorAll('#stage *')].find(e => !e.children.length && e.textContent.startsWith('Advanced Micro'));
                return e.getBoundingClientRect().width * 480 / document.querySelector('.qc2-win').getBoundingClientRect().width;
                """)
            #expect(width > 100 && width <= 126.5, "\(width) of 126")
        }
    }

    /// A76: `.qc5-sym span` and `.qc1-sym span` also met the span in which `card.js` fills in the text, so a size that was worked out for a long name had no effect.
    @Test("A company's name is drawn in the size that was worked out for it; on the pixel card it ends before the mast", .timeLimit(.minutes(4)))
    func sizeOfTheCompany() async throws {
        try await withPage { page in
            var faults: [String] = []
            for style in CardStyle.all {
                for sample in [SampleCard.gain, .shortLoss] {
                    page.show(try sample.page(style, .english))
                    try await page.whenDrawn()
                    // The spans of card.js that hold a text have no class and no style of their own.
                    faults += try await say(page, """
                        return [...document.querySelectorAll('#stage span:not([class]):not([style])')].filter(e => !e.children.length && /NVIDIA|Berkshire/.test(e.textContent) && e.parentElement.style.fontSize
                            && Math.abs(parseFloat(getComputedStyle(e).fontSize) - parseFloat(e.parentElement.style.fontSize)) > .01).map(e => '\(style.number) \(sample): ' + e.textContent + ' ' + getComputedStyle(e).fontSize + ' for ' + e.parentElement.style.fontSize);
                        """) as [String]
                }
            }
            #expect(faults.isEmpty, "\(faults.joined(separator: "\n"))")
            let pixels = try #require(CardStyle.all.first { $0.number == 5 })
            page.show(try SampleCard.gain.page(pixels, .english))
            try await page.whenDrawn()
            let place = """
                const e = document.querySelector('.qc5-win .qc5-sym > span > span'), card = document.querySelector('.qc5-win').getBoundingClientRect();
                """
            @MainActor func end() async throws -> Double { try await say(page, place + "return (e.getBoundingClientRect().right - card.left) * 480 / card.width;") }
            let name: String = try await say(page, place + "return e.textContent;"), whole = try await end()
            #expect(name == "NVIDIA Corporation" && whole <= 136, "\(name) ends at \(whole), the mast begins at 136")
            page.show(try SampleCard.gain.page(pixels, .english, company: "Advanced Micro Devices"))
            try await page.whenDrawn()
            let cut: String = try await say(page, place + "return e.textContent;"), cutEnd = try await end()
            #expect(cut.hasPrefix("Advanced Micro D") && cut.hasSuffix("\u{2026}") && cutEnd > 120 && cutEnd <= 136, "\(cut) ends at \(cutEnd)")
            // The card of a loss has no mast there: the whole name has room.
            page.show(try SampleCard.shortLoss.page(pixels, .english))
            try await page.whenDrawn()
            let long: String = try await say(page, "return document.querySelector('.qc5-loss .qc5-sym > span').textContent")
            #expect(long.contains("Berkshire Hathaway Inc. Class B"), "\(long)")
        }
    }

    @Test("What is switched off is nowhere on the page, and an account on paper says so", .timeLimit(.minutes(4)))
    func switchedOff() async throws {
        try await withPage { page in
            var faults: [String] = []
            for style in CardStyle.all {
                page.show(try SampleCard.gain.page(style, .english, choices: CardChoices(style: style, showsAmount: false, showsQuantity: false), isPaper: true))
                try await page.whenDrawn()
                let text: String = try await say(page, "return document.documentElement.outerHTML.replace(/<script[\\s\\S]*?<\\/script>/g, '')")
                for hidden in ["1,998", "1998", "100 shares"] where text.contains(hidden) { faults.append("\(style.number): \(hidden)") }
                let seen: String = try await say(page, "return keel.text()")
                if !seen.uppercased().contains("PAPER") { faults.append("\(style.number): does not say PAPER") }
                if !seen.contains("20.0") { faults.append("\(style.number): no percentage") }
            }
            #expect(faults.isEmpty, "\(faults.joined(separator: "\n"))")
        }
    }

    @Test(
        "The picture is exactly the card, with alpha, transparent corners, opaque edges and no trace of the ground (A189)",
        .timeLimit(.minutes(4)),
        arguments: [SupportedLanguage.english, .simplifiedChinese]
    )
    func picture(language: SupportedLanguage) async throws {
        try await withPage { page in
            let vividGround = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
            let otherGround = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
            page.ground = vividGround
            var faults: [String] = []
            for style in CardStyle.all {
                page.show(try SampleCard.gain.page(style, language))
                let data = try await page.picture()
                let picture = try #require(NSBitmapImageRep(data: data))
                let w = picture.pixelsWide, h = picture.pixelsHigh
                if w < 960 || h < 1360 || w * 680 != h * 480 {
                    faults.append("s\(style.number) \(language): bad size \(w)x\(h)")
                    continue
                }
                if !picture.hasAlpha {
                    faults.append("s\(style.number) \(language): missing alpha")
                    continue
                }
                // Four corners must be completely transparent.
                for (cx, cy) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] {
                    let a = picture.colorAt(x: cx, y: cy)?.alphaComponent ?? 1
                    if a > 0.005 { faults.append("s\(style.number) \(language): corner (\(cx),\(cy)) alpha=\(a)") }
                }
                // Middle of each edge must be opaque and belong to the card, not the vivid ground.
                for (ex, ey) in [(w / 2, 2), (w / 2, h - 3), (2, h / 2), (w - 3, h / 2)] {
                    let c = try #require(picture.colorAt(x: ex, y: ey)?.usingColorSpace(.sRGB))
                    if c.alphaComponent < 0.99 {
                        faults.append("s\(style.number) \(language): edge (\(ex),\(ey)) not opaque alpha=\(c.alphaComponent)")
                    } else if c.redComponent > 0.9 && c.greenComponent < 0.1 && c.blueComponent > 0.9 {
                        faults.append("s\(style.number) \(language): edge (\(ex),\(ey)) shows ground")
                    }
                }
                // Style 3 (Boat ticket) has side notches and perforation holes: opaque bounding box touches all four sides, notches and holes stay clear.
                if style.number == 3 {
                    let scale = CGFloat(w) / 480
                    var minX = w, maxX = -1, minY = h, maxY = -1
                    for y in 0..<h {
                        for x in 0..<w {
                            if (picture.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                                if x < minX { minX = x }; if x > maxX { maxX = x }
                                if y < minY { minY = y }; if y > maxY { maxY = y }
                            }
                        }
                    }
                    if minX > 1 || maxX < w - 2 || minY > 1 || maxY < h - 2 {
                        faults.append("s3 \(language): opaque bounds (\(minX)..\(maxX), \(minY)..\(maxY)) do not touch all 4 sides of \(w)x\(h)")
                    }
                    let notchY = Int((462 * scale).rounded())
                    for (nx, ny, name) in [(2, notchY, "left notch"), (w - 3, notchY, "right notch"), (Int((240 * scale).rounded()), notchY, "perforation hole")] {
                        let a = picture.colorAt(x: nx, y: ny)?.alphaComponent ?? 1
                        if a > 0.005 { faults.append("s3 \(language): \(name) not transparent alpha=\(a)") }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")

            // Outline pixels must not mix in the ground, and dark vs light Keel must produce the exact same picture.
            if language == .english {
                for number in [1, 2, 3, 15, 17, 29, 30] {
                    let style = try #require(CardStyle(number))
                    page.ground = vividGround
                    page.show(try SampleCard.gain.page(style, .english))
                    let onMagenta = try #require(NSBitmapImageRep(data: try await page.picture()))

                    page.ground = otherGround
                    let onGreen = try #require(NSBitmapImageRep(data: try await page.picture()))

                    page.ground = KeelTheme.default.sunk
                    page.appearance = NSAppearance(named: .darkAqua)
                    let onDark = try #require(NSBitmapImageRep(data: try await page.picture()))

                    page.appearance = NSAppearance(named: .aqua)
                    let onLight = try #require(NSBitmapImageRep(data: try await page.picture()))
                    page.appearance = nil

                    #expect(onMagenta.pixelsWide == onGreen.pixelsWide && onMagenta.pixelsHigh == onGreen.pixelsHigh)
                    var maxGroundDiff: CGFloat = 0, maxThemeDiff: CGFloat = 0, semiCount = 0
                    let w = onMagenta.pixelsWide, h = onMagenta.pixelsHigh
                    // Scan the corner arcs and edges where anti-aliased outline pixels live.
                    for y in 0..<h where y < 70 || y >= h - 70 || y % 12 == 0 {
                        for x in 0..<w where x < 70 || x >= w - 70 || y < 12 || y >= h - 12 {
                            let m = try #require(onMagenta.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            let g = try #require(onGreen.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            let d = try #require(onDark.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            let l = try #require(onLight.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            if m.alphaComponent > 0.02 && m.alphaComponent < 0.98 { semiCount += 1 }
                            maxGroundDiff = max(maxGroundDiff, abs(m.redComponent - g.redComponent), abs(m.greenComponent - g.greenComponent), abs(m.blueComponent - g.blueComponent), abs(m.alphaComponent - g.alphaComponent))
                            maxThemeDiff = max(maxThemeDiff, abs(d.redComponent - l.redComponent), abs(d.greenComponent - l.greenComponent), abs(d.blueComponent - l.blueComponent), abs(d.alphaComponent - l.alphaComponent))
                        }
                    }
                    #expect(semiCount > 20, "s\(number) should have smooth anti-aliased corner pixels")
                    #expect(maxGroundDiff <= 0.01, "s\(number) outline mixed in ground (diff=\(maxGroundDiff))")
                    #expect(maxThemeDiff <= 0.01, "s\(number) dark vs light differed (diff=\(maxThemeDiff))")
                }
            }
        }
    }

    @Test("Small percentages and trade-date subtitles fit in all 30 styles, and unsigned 0.00% shows neutral color and flat words (A189)", .timeLimit(.minutes(4)))
    func smallPercentFitsAndFlatHasNeutralColor() async throws {
        try await withPage { page in
            let yearEnd = TradeDate(year: 2026, month: 12, day: 31).easternDate(hour: 21, minute: 0)
            let tradeDate = SessionSchedule.usEquities.tradeDate(at: yearEnd)
            let nvda = try Contract.stock("NVDA")
            let bestPos = try Position(id: "pos-1", accountId: "DU0000000", contract: nvda, quantity: 100, averagePrice: 100, marketPrice: 100.03, previousClose: 100, dayPnL: 3, unrealizedPnL: 3)
            let smallLossFacts = try CardBook(trades: [], today: tradeDate)
                .facts(.today, account: CardAccount(positions: [bestPos], dayResult: Decimal(string: "-300"), netLiquidation: 999_700)).get()
            let tinyLossFacts = try CardBook(trades: [], today: tradeDate)
                .facts(.today, account: CardAccount(positions: [], dayResult: Decimal(string: "-40"), netLiquidation: 999_960)).get()

            var faults: [String] = []
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                let words = CardWords(localizer: Localizer(language: language), today: tradeDate) { "\($0) Inc." }
                for style in CardStyle.all {
                    page.show(words.page(smallLossFacts, style: style, choices: CardChoices(style: style), isPaper: false, now: yearEnd))
                    try await page.whenDrawn()
                    let cut: [String] = try await say(page, "return keel.cut()")
                    faults += cut.map { "smallLoss s\(style.number) \(language): \($0)" }
                    let seen: String = try await say(page, "return keel.text()")
                    if !seen.contains("\u{2212}0.03%") && style.number != 5 {
                        faults.append("smallLoss s\(style.number) \(language): missing -0.03%")
                    }
                }
            }

            // Unsigned 0.00% with non-zero amount (-40 USD): never red or green, never loss scene, flat words on illustrated styles.
            let enWords = CardWords(localizer: Localizer(language: .english), today: tradeDate) { "\($0) Inc." }
            for style in CardStyle.all {
                page.show(enWords.page(tinyLossFacts, style: style, choices: CardChoices(style: style), isPaper: false, now: yearEnd))
                try await page.whenDrawn()
                let isLoss: Bool = try await say(page, "return !!document.querySelector('.qc\(style.number)-loss')")
                let isFlat: Bool = try await say(page, "return !!document.querySelector('.is-flat')")
                if isLoss { faults.append("tinyLoss s\(style.number): rendered as loss") }
                if !isFlat { faults.append("tinyLoss s\(style.number): missing is-flat class") }
                if !style.isQuiet {
                    let seen: String = try await say(page, "return keel.text().replace(/\\s+/g, ' ')")
                    if !seen.contains("Flat calm.") { faults.append("tinyLoss s\(style.number): missing flat words") }
                }
                // Check computed color of the displayed figure (or pixel path in style 5) is neither green nor red.
                let colorRGB: [Double] = try await say(page, """
                    if (\(style.number) === 5) {
                      const p = document.querySelector('#stage g[transform] path:nth-child(2)');
                      const c = p ? getComputedStyle(p).fill : '';
                      return (c.match(/[\\d.]+/g) || []).slice(0, 3).map(Number);
                    }
                    const sel = '.qc\(style.number)-pct, .qc2-hero .cd-x, .qc3-card .cd-x[style*="letter-spacing:-1.5px"], .qc14-felt';
                    const el = document.querySelector(sel);
                    if (!el) return [];
                    const s = getComputedStyle(el);
                    const raw = s.webkitTextFillColor && s.webkitTextFillColor !== 'rgba(0, 0, 0, 0)' ? s.webkitTextFillColor : s.color;
                    return (raw.match(/[\\d.]+/g) || []).slice(0, 3).map(Number);
                    """)
                if colorRGB.count == 3 {
                    let r = colorRGB[0], g = colorRGB[1], b = colorRGB[2]
                    let looksGreen = g - max(r, b) > 35
                    let looksRed = r - max(g, b) > 55
                    if looksGreen || looksRed {
                        faults.append("tinyLoss s\(style.number): figure still colored rgb(\(Int(r)),\(Int(g)),\(Int(b)))")
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("The button Make a card of today draws the exact prototype card shape at 1x and 2x (A189)")
    func makeCardButtonIconMatchesPrototype() throws {
        let now = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 50)
        let snapshot = try AccountFigures(
            accountId: AccountNumber(written: "DU0000000"),
            netLiquidation: 100_000, dayPnL: 500, unrealizedPnL: 1_200, realizedPnL: 0,
            excessLiquidity: 80_000, buyingPower: 200_000, initialMargin: 10_000, maintenanceMargin: 8_000,
            cash: 50_000, stockMarketValue: 50_000, optionMarketValue: 0, equityWithLoan: 100_000,
            availableFunds: 80_000, leverage: 0.5, dayTradesRemaining: 3
        )
        let vm = AccountHeaderViewModel.build(
            snapshot: snapshot, positionRows: [], accountState: AccountWorkspaceState(), localizer: .english, now: now
        )
        let summary = AccountSummaryView(viewModel: vm, summaryAccessibilityLabel: "Account", theme: .default)
        let button = summary.makeCardButton
        #expect(button.symbolName == KeelDrawing.cardSymbolName, "button should use Keel's own card icon")
        #expect(button.sizeStyle == .compact20 && button.glass == .regular)
        #expect(KeelDrawing.symbolPointSize(for: button.symbolName, box: 13) == 13)
        let template = try #require(KeelDrawing.templateImage(named: KeelDrawing.cardSymbolName, size: CGSize(width: 20, height: 20)))
        #expect(template.isTemplate)

        // Compare drawn pixels against the exact prototype SVG path in a 20x20 box at 1x and 2x.
        func rasterize(scale: Int, draw: (CGRect) -> Void) throws -> [UInt8] {
            let side = 20 * scale
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            rep.size = NSSize(width: 20, height: 20)
            let baseCtx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            let cg = baseCtx.cgContext
            cg.translateBy(x: 0, y: 20)
            cg.scaleBy(x: 1, y: -1)
            let ctx = NSGraphicsContext(cgContext: cg, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            NSColor.clear.setFill()
            CGRect(x: 0, y: 0, width: 20, height: 20).fill()
            draw(CGRect(x: 0, y: 0, width: 20, height: 20))
            NSGraphicsContext.restoreGraphicsState()
            var alpha: [UInt8] = []
            alpha.reserveCapacity(side * side)
            for y in 0..<side {
                for x in 0..<side {
                    alpha.append(UInt8(((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255).rounded()))
                }
            }
            return alpha
        }

        for scale in [1, 2] {
            let expected = try rasterize(scale: scale) { _ in
                let rect = NSBezierPath(roundedRect: CGRect(x: 4.25, y: 2.75, width: 11.5, height: 14.5), xRadius: 2.25, yRadius: 2.25)
                rect.lineWidth = 1.5
                rect.lineCapStyle = .round
                rect.lineJoinStyle = .round
                NSColor.black.setStroke()
                rect.stroke()

                let path = NSBezierPath()
                path.lineWidth = 1.5
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: CGPoint(x: 6.75, y: 10.5))
                path.line(to: CGPoint(x: 9, y: 8.25))
                path.line(to: CGPoint(x: 10.75, y: 9.75))
                path.line(to: CGPoint(x: 13.25, y: 6.75))
                path.move(to: CGPoint(x: 7, y: 13.75))
                path.line(to: CGPoint(x: 13, y: 13.75))
                path.stroke()
            }
            let actual = try rasterize(scale: scale) { box in
                KeelDrawing.drawSymbol(named: button.symbolName, in: box, pointSize: 20, color: .black)
            }
            let mismatches = zip(expected, actual).count { abs(Int($0) - Int($1)) > 2 }
            #expect(mismatches == 0, "scale \(scale)x had \(mismatches) pixel mismatches against prototype SVG")
            let fromTemplate = try rasterize(scale: scale) { box in
                template.draw(in: box)
            }
            let templateMismatches = zip(expected, fromTemplate).count { abs(Int($0) - Int($1)) > 2 }
            #expect(templateMismatches == 0, "template at \(scale)x had \(templateMismatches) pixel mismatches against prototype SVG")
        }
    }

    @Test("Another style that is chosen while the picture is taken does not come into it", .timeLimit(.minutes(2)))
    func pictureStays() async throws {
        try await withPage { page in
            page.show(try SampleCard.gain.page(.chart, .english))
            let alone = try await page.picture()
            let other = try SampleCard.gain.page(#require(CardStyle(10)), .english)
            let taking = Task { try await page.picture() }
            // After the page was told to stand still, before the picture is there.
            for _ in 0..<50 where try await !(say(page, "return document.body.classList.contains('still')") as Bool) { await Task.yield() }
            page.show(other)
            let taken = try await taking.value
            #expect(taken.count == alone.count)
            try await page.whenDrawn()
            #expect(page.drawn == other)
        }
    }

    /// Every text against what lies behind it, which is seen when the texts are gone. The letters pressed into the cloth of Linen are no text.
    @Test("The quiet styles can be read: 4.5 to 1, large figures 3 to 1", .timeLimit(.minutes(4)))
    func contrast() async throws {
        try await withPage { page in
            var faults: [String] = []
            for style in CardStyle.all where style.isQuiet {
                for sample in [SampleCard.gain, .shortLoss] {
                    page.show(try sample.page(style, .english, isPaper: true))
                    try await page.whenDrawn()
                    let found: String = try await say(page, """
                        const out = [], w = document.createTreeWalker(document.getElementById('stage'), NodeFilter.SHOW_TEXT);
                        for (let n = w.nextNode(); n; n = w.nextNode()) {
                          const e = n.parentElement; if (!n.data.trim() || e.closest('svg, .qc30-big, .qc30-pd')) continue;
                          const r = document.createRange(); r.selectNodeContents(n); const b = r.getBoundingClientRect(), s = getComputedStyle(e);
                          if (!b.width || s.visibility === 'hidden') continue;
                          const c = (s.webkitTextFillColor.match(/[\\d.]+/g) || []).map(Number); let o = 1; for (let p = e; p; p = p.parentElement) o *= +getComputedStyle(p).opacity;
                          out.push({t: n.data, x: b.x, y: b.y, w: b.width, h: b.height, s: parseFloat(s.fontSize), b: +s.fontWeight, c: [c[0], c[1], c[2], (c[3] ?? 1) * o]});
                        }
                        const hide = document.createElement('style'); hide.textContent = '#stage *:not(svg):not(svg *) {color: transparent !important; -webkit-text-fill-color: transparent !important; text-shadow: none !important}';
                        document.head.append(hide);
                        return JSON.stringify(out);
                        """)
                    let configuration = WKSnapshotConfiguration()
                    configuration.rect = CGRect(origin: .zero, size: CardPageView.paneSize)
                    let image = try await page.web.takeSnapshot(configuration: configuration)
                    _ = try await page.web.callAsyncJavaScript("document.head.lastElementChild.remove(); return 1", arguments: [:], in: nil, contentWorld: .page)
                    let ground = try NSBitmapImageRep(cgImage: #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
                    for text in try JSONDecoder().decode([SeenText].self, from: Data(found.utf8)) {
                        guard let ratio = text.contrast(on: ground, scale: CGFloat(ground.pixelsWide) / CardPageView.paneSize.width) else { continue }
                        if ratio < (text.s >= 24 || text.s >= 18.6 && text.b >= 700 ? 3 : 4.5) {
                            faults.append("\(style.number) \(sample): \(text.t) \((ratio * 100).rounded() / 100)")
                        }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    private struct SeenText: Decodable {
        let t: String
        let x, y, w, h, s, b: Double
        let c: [Double]

        /// Against the middle of what is behind the letters. `nil` for a text without a color of its own: foil is a picture.
        func contrast(on ground: NSBitmapImageRep, scale: CGFloat) -> Double? {
            guard c.count == 4, c[3] > 0.05 else { return nil }
            var behind: [[Double]] = []
            for row in 1...4 {
                for column in 1...12 {
                    let place = CGPoint(x: (x + w * Double(column) / 13) * scale, y: (y + h * Double(row) / 5) * scale)
                    guard let color = ground.colorAt(x: Int(place.x), y: Int(place.y))?.usingColorSpace(.sRGB) else { continue }
                    behind.append([color.redComponent, color.greenComponent, color.blueComponent])
                }
            }
            func light(_ color: [Double]) -> Double {
                zip([0.2126, 0.7152, 0.0722], color).reduce(0) { $0 + $1.0 * ($1.1 <= 0.03928 ? $1.1 / 12.92 : pow(($1.1 + 0.055) / 1.055, 2.4)) }
            }
            let ratios = behind.map { under -> Double in
                let seen = zip(c, under).map { $0.0 / 255 * c[3] + $0.1 * (1 - c[3]) }
                let (a, b) = (light(seen), light(under))
                return (max(a, b) + 0.05) / (min(a, b) + 0.05)
            }.sorted()
            return ratios.isEmpty ? nil : ratios[ratios.count / 2]
        }
    }

    @Test("A page cannot ask for anything outside the app", .timeLimit(.minutes(1)))
    func nothingFromOutside() async throws {
        try await withPage { page in
            page.show(try SampleCard.gain.page(.chart, .english))
            try await page.whenDrawn()
            for ask in [
                "return await fetch('https://localhost:9/a').then(() => 'came', () => 'refused')",
                "return await fetch('keel-card://cards/s1.html').then(() => 'came', () => 'refused')",
                "return await new Promise(done => {const i = new Image(); i.onload = () => done('came'); i.onerror = () => done('refused'); i.src = 'http://localhost:9/a.png'; document.body.append(i);})"
            ] {
                let answer: String = try await say(page, ask)
                #expect(answer == "refused")
            }
            _ = try await page.web.callAsyncJavaScript("location.href = 'http://localhost:9/'; return 1", arguments: [:], in: nil, contentWorld: .page)
            let place: String = try await say(page, "return location.href")
            #expect(place == "keel-card://cards/s15.html")
            #expect(page.files.refused.isEmpty)
        }
        // And no page names an address of another place.
        let folder = try #require(CardFiles.folder)
        for style in CardStyle.all {
            let text = try String(contentsOf: folder.appendingPathComponent("s\(style.number).html"), encoding: .utf8)
                .replacing("http://www.w3.org/", with: "")
            #expect(!text.contains("http://") && !text.contains("https://") && !text.contains("@import"))
            #expect(CardFiles.thumbnail(of: style, isChinese: false) != nil && CardFiles.thumbnail(of: style, isChinese: true) != nil)
        }
    }

    @Test("After the end the web view is given back", .timeLimit(.minutes(1)))
    func givenBack() async throws {
        weak var web: WKWebView?
        weak var view: CardPageView?
        try await withPage { page in
            (web, view) = (page.web, page)
            page.show(try SampleCard.gain.page(.chart, .english))
            try await page.whenDrawn()
        }
        // The web view lets go of its answers on later turns of the loop.
        for _ in 0..<200 where web != nil || view != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(web == nil && view == nil)
    }

    /// Whether a picture that is there is to go, the panel of the system asks (A120).
    @Test("The name that is filled in is good for a file, and Saturday uses the calendar day")
    func names() throws {
        let name = MakeCardSheet.fileName(try SampleCard.shortLoss.page(.chart, .english))
        #expect(name.hasPrefix("Keel BRK B ") && !name.contains("/") && !name.contains(":"))

        let saturday = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 11, minute: 20)
        let tradeDate = SessionSchedule.usEquities.tradeDate(at: saturday)
        let facts = try CardBook(trades: [], today: tradeDate)
            .facts(.today, account: CardAccount(positions: [], dayResult: -300, netLiquidation: 999_700)).get()
        let enPage = CardWords(localizer: Localizer(language: .english), today: tradeDate) { "\($0) Inc." }
            .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: saturday)
        #expect(MakeCardSheet.fileName(enPage) == "Keel Today Dec 26, 2026")
        let zhPage = CardWords(localizer: Localizer(language: .simplifiedChinese), today: tradeDate) { "\($0) Inc." }
            .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: saturday)
        // "Keel Today 2026-12-26"
        #expect(MakeCardSheet.fileName(zhPage) == "Keel \u{4ECA}\u{5929} 2026-12-26")
    }

    @Test("A189 report pictures: five styles on black/white/red, card button 2x dark/light, Saturday card", .timeLimit(.minutes(4)))
    func a189Pictures() async throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func composite(_ images: [NSImage], on background: NSColor) throws -> Data {
            let pad = 28, cardW = 360, cardH = 510
            let totalW = pad + images.count * (cardW + pad)
            let totalH = cardH + pad * 2
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                      data: nil, width: totalW, height: totalH, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { throw CardPageView.PictureError.notWritten }
            ctx.setFillColor(background.usingColorSpace(.sRGB)?.cgColor ?? CGColor.black)
            ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
            ctx.interpolationQuality = .high
            for (index, img) in images.enumerated() {
                if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let x = pad + index * (cardW + pad)
                    ctx.draw(cg, in: CGRect(x: x, y: pad, width: cardW, height: cardH))
                }
            }
            guard let whole = ctx.makeImage(),
                  let data = NSBitmapImageRep(cgImage: whole).representation(using: .png, properties: [:])
            else { throw CardPageView.PictureError.notWritten }
            return data
        }

        try await withPage { page in
            page.ground = NSColor(srgbRed: 0.91, green: 0.91, blue: 0.93, alpha: 1)
            let styleNumbers = [1, 2, 3, 15, 17]
            var cards: [NSImage] = []
            for number in styleNumbers {
                let style = try #require(CardStyle(number))
                page.show(try SampleCard.gain.page(style, .english))
                let png = try await page.picture()
                if number == 3 { try png.write(to: dir.appendingPathComponent("a189-style3-transparent.png")) }
                cards.append(try #require(NSImage(data: png)))
            }
            try composite(cards, on: .black).write(to: dir.appendingPathComponent("a189-five-on-black.png"))
            try composite(cards, on: .white).write(to: dir.appendingPathComponent("a189-five-on-white.png"))
            try composite(cards, on: NSColor(srgbRed: 0.85, green: 0.12, blue: 0.12, alpha: 1)).write(to: dir.appendingPathComponent("a189-five-on-red.png"))

            // Saturday 11:20 AM ET card (EN and ZH) with small loss -0.03%, plus flat 0.00% card with non-zero amount.
            let saturday = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 11, minute: 20)
            let satTradeDate = SessionSchedule.usEquities.tradeDate(at: saturday)
            let nvda = try Contract.stock("NVDA")
            let bestPos = try Position(id: "pos-1", accountId: "DU0000000", contract: nvda, quantity: 100, averagePrice: 100, marketPrice: 100.03, previousClose: 100, dayPnL: 3, unrealizedPnL: 3)
            let satFacts = try CardBook(trades: [], today: satTradeDate)
                .facts(.today, account: CardAccount(positions: [bestPos], dayResult: Decimal(string: "-300"), netLiquidation: 999_700)).get()
            let satEN = CardWords(localizer: Localizer(language: .english), today: satTradeDate) { "\($0) Inc." }
                .page(satFacts, style: .chart, choices: CardChoices(style: .chart), isPaper: false, now: saturday)
            page.show(satEN)
            try await page.picture().write(to: dir.appendingPathComponent("a189-saturday-card-en.png"))

            let satZH = CardWords(localizer: Localizer(language: .simplifiedChinese), today: satTradeDate) { "\($0) Inc." }
                .page(satFacts, style: .chart, choices: CardChoices(style: .chart), isPaper: false, now: saturday)
            page.show(satZH)
            try await page.picture().write(to: dir.appendingPathComponent("a189-saturday-card-zh.png"))

            let flatFacts = try CardBook(trades: [], today: satTradeDate)
                .facts(.today, account: CardAccount(positions: [], dayResult: Decimal(string: "-40"), netLiquidation: 999_960)).get()
            let night = try #require(CardStyle(1))
            let flatEN = CardWords(localizer: Localizer(language: .english), today: satTradeDate) { "\($0) Inc." }
                .page(flatFacts, style: night, choices: CardChoices(style: night), isPaper: false, now: saturday)
            page.show(flatEN)
            try await page.picture().write(to: dir.appendingPathComponent("a189-flat-card-en.png"))
        }

        // Button at rest and under pointer, dark and light, 2x.
        try GlassStage.withActiveStage {
            for dark in [true, false] {
                let mode = dark ? "dark" : "light"
                for hovered in [false, true] {
                    let state = hovered ? "hover" : "rest"
                    let cell = NSSize(width: 60, height: 60)
                    let win = GlassHiddenWindow(size: cell, dark: dark)
                    win.fakedScale = 2
                    win.pretendsActive = true
                    defer { win.finish() }

                    let bg = KeelPaintView(frame: CGRect(origin: .zero, size: cell))
                    bg.wantsLayer = true
                    bg.onDraw = { rect in
                        KeelTheme.default.background.setFill()
                        rect.fill()
                    }
                    win.contentView = bg

                    let button = KeelIconButton(
                        symbolName: KeelDrawing.cardSymbolName,
                        accessibilityTitle: Localizer.english.string("cards.day.button"),
                        sizeStyle: .compact20,
                        theme: .default
                    )
                    button.frame = CGRect(x: 20, y: 20, width: 20, height: 20)
                    bg.addSubview(button)
                    bg.layoutSubtreeIfNeeded()
                    GlassStage.pass(0.2)
                    if hovered {
                        button.mouseEntered(with: NSEvent())
                        GlassStage.pass(0.15)
                    }
                    let shot = try #require(GlassCamera.photo(bg, scale: 2))
                    try shot.write(to: dir.appendingPathComponent("a189-button-\(state)-\(mode)-2x.png"))
                }
            }
        }
    }
}
