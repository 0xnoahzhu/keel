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

    @Test("The picture has its size, and no pixel can be seen through", .timeLimit(.minutes(4)))
    func picture() async throws {
        try await withPage { page in
            for number in [15, 1, 28, 29, 30] {
                page.show(try SampleCard.gain.page(#require(CardStyle(number)), .english))
                let data = try await page.picture()
                let picture = try #require(NSBitmapImageRep(data: data))
                #expect(picture.pixelsWide >= 920 && picture.pixelsWide * 1288 == picture.pixelsHigh * 920)
                var clear = 0, colors = Set<UInt32>()
                for y in stride(from: 0, to: picture.pixelsHigh, by: 7) {
                    for x in stride(from: 0, to: picture.pixelsWide, by: 7) {
                        let color = try #require(picture.colorAt(x: x, y: y))
                        if color.alphaComponent < 1 { clear += 1 }
                        colors.insert(UInt32(color.redComponent * 255) << 16 | UInt32(color.greenComponent * 255) << 8 | UInt32(color.blueComponent * 255))
                    }
                }
                #expect(clear == 0 && !picture.hasAlpha)
                #expect(colors.count > 20, "a picture of style \(number) with \(colors.count) colors shows no card")
                // The ground around the card, in full to the corner.
                let corner = try #require(picture.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB))
                #expect(abs(corner.redComponent - 233 / 255) < 0.03)
            }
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

    @Test("A picture that is there is never written over, and a name is good for a file")
    func names() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-cards-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try MakeCardSheet.write(Data([1]), named: "Keel NVDA", in: folder)
        let second = try MakeCardSheet.write(Data([2]), named: "Keel NVDA", in: folder)
        #expect(first.lastPathComponent == "Keel NVDA.png" && second.lastPathComponent == "Keel NVDA 2.png")
        #expect(try Data(contentsOf: first) == Data([1]) && Data(contentsOf: second) == Data([2]))
        #expect(throws: (any Error).self) { try MakeCardSheet.write(Data([1]), named: "Keel", in: folder.appendingPathComponent("gone")) }
        let name = MakeCardSheet.fileName(try SampleCard.shortLoss.page(.chart, .english))
        #expect(name.hasPrefix("Keel BRK B ") && !name.contains("/") && !name.contains(":"))
    }
}
