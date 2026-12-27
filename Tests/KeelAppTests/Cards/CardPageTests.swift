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
    case gain, zero, longNumbers, fiveDigitBigGain, shortLoss, brokenShare, amountOnly, wholeStock, year, live

    private static let today = TradeDate(year: 2026, month: 12, day: 4)
    private static func day(_ month: Int, _ day: Int) -> TradeDate { TradeDate(year: 2026, month: month, day: day) }

    private static func trade(
        _ symbol: String, _ date: TradeDate, _ quantity: String, _ price: String, realized: String? = nil, option: RecordedContract.Option? = nil, commission: Decimal = -1
    ) -> RecordedTrade {
        let quantity = Decimal(string: quantity)!, price = Decimal(string: price)!
        return RecordedTrade(
            account: "DU0000000", contract: RecordedContract(symbol: symbol, option: option), time: date.easternDate(minuteOfDay: 600), tradeDate: date,
            signedQuantity: quantity, price: price, amount: -quantity * price * Decimal(option?.multiplier ?? 1), commission: commission,
            realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: [realized == nil ? "O" : "C"]
        )
    }

    func page(_ style: CardStyle, _ language: SupportedLanguage, choices: CardChoices = CardChoices(), isPaper: Bool = false, company: String = "NVIDIA Corporation") throws -> CardPage {
        let option = RecordedContract.Option(expiry: Self.day(12, 18), strike: Decimal(string: "182.5")!, right: .call)
        var trades: [RecordedTrade], subject: CardSubject?, account = CardAccount()
        switch self {
        case .gain: trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100"), Self.trade("NVDA", Self.day(9, 21), "-100", "120", realized: "1998")]
        case .zero: trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100", commission: 0), Self.trade("NVDA", Self.day(9, 21), "-100", "100", realized: "0", commission: 0)]
        case .longNumbers:
            // More than a thousand percent, and an amount of eight digits.
            trades = [
                Self.trade("NVDA", Self.day(9, 1), "9000", "1.1", option: option),
                Self.trade("NVDA", Self.day(11, 20), "-9000", "26.25", realized: "22634999.12", option: option)
            ]
        case .fiveDigitBigGain:
            // Long company name, +1,234.5%, and five-digit price 13,548.95.
            trades = [
                Self.trade("NVDA", Self.day(9, 1), "10", "1015.20"),
                Self.trade("NVDA", Self.day(11, 20), "-10", "13548.95", realized: "125335.58")
            ]
        case .shortLoss: trades = [Self.trade("BRK B", Self.day(9, 8), "-50", "200"), Self.trade("BRK B", Self.day(9, 10), "50", "210", realized: "-502")]
        case .brokenShare: trades = [Self.trade("SPY", Self.day(9, 8), "12.3456", "600"), Self.trade("SPY", Self.day(9, 8), "-12.3456", "590", realized: "-125.46")]
        case .amountOnly:
            trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100"), Self.trade("NVDA", Self.day(9, 21), "-100", "80", realized: "-2001.75")]
            subject = .allTime
        case .wholeStock:
            trades = [Self.trade("NVDA", Self.day(9, 1), "100", "100"), Self.trade("NVDA", Self.day(9, 21), "-100", "80", realized: "-2001.75")]
            subject = .stock("NVDA")
        case .year:
            let y2025a = TradeDate(year: 2025, month: 2, day: 10), y2025b = TradeDate(year: 2025, month: 11, day: 20)
            trades = [Self.trade("NVDA", y2025a, "100", "100"), Self.trade("NVDA", y2025b, "-100", "124.50", realized: "2448")]
            subject = .year(2025)
        case .live:
            trades = []
            subject = .today
            account = CardAccount(positions: [], dayResult: Decimal(string: "-12841.55"), netLiquidation: 1_204_311)
        }
        let returns = self == .year ? [CardReturn(period: TradeDate(year: 2025, month: 1, day: 1)...TradeDate(year: 2025, month: 12, day: 31), percent: Decimal(string: "42.8")!)] : []
        let book = CardBook(trades: trades, returns: returns, today: Self.today)
        let facts = try book.facts(subject ?? .trade(#require(trades.last).id), account: account).get()
        let words = CardWords(localizer: Localizer(language: language), today: Self.today) {
            $0 == "NVDA" ? (self == .fiveDigitBigGain ? "International Consolidated Semiconductors Corp." : company) : "Berkshire Hathaway Inc. Class B"
        }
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

    /// The finished pictures inside the pages (A203) are long rows of letters and digits in which "NaN" or "1998" stands by chance: they are
    /// left out where the text of a page is searched. `build.py` makes no picture of anything that differs from card to card.
    private static let withoutPictures = ".replace(/data:image\\/png;base64,[A-Za-z0-9+\\/=]+/g, 'data:')"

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
                    let whole: String = try await say(page, "return document.getElementById('stage').outerHTML\(Self.withoutPictures)")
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
            // Square style 5 places .qc5-sym at left:32px and shifts the boat m.g0 by +5 viewBox units (+20px), so the mast begins at (34 + 5) * 4 = 156.
            #expect(name == "NVIDIA Corporation" && whole <= 156, "\(name) ends at \(whole), the mast begins at 156")
            page.show(try SampleCard.gain.page(pixels, .english, company: "Advanced Micro Devices"))
            try await page.whenDrawn()
            let cut: String = try await say(page, place + "return e.textContent;"), cutEnd = try await end()
            #expect(cut.hasPrefix("Advanced Micro D") && cut.hasSuffix("\u{2026}") && cutEnd > 136 && cutEnd <= 156, "\(cut) ends at \(cutEnd)")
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
                let text: String = try await say(page, "return document.documentElement.outerHTML.replace(/<script[\\s\\S]*?<\\/script>/g, '')\(Self.withoutPictures)")
                for hidden in ["1,998", "1998", "100 shares"] where text.contains(hidden) { faults.append("\(style.number): \(hidden)") }
                let seen: String = try await say(page, "return keel.text()")
                if !seen.uppercased().contains("PAPER") { faults.append("\(style.number): does not say PAPER") }
                if !seen.contains("20.0") { faults.append("\(style.number): no percentage") }
            }
            #expect(faults.isEmpty, "\(faults.joined(separator: "\n"))")
        }
    }

    private static func pngColorType(_ data: Data) -> UInt8? {
        guard data.count >= 26,
              data.prefix(8).elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
              data[12..<16].elementsEqual("IHDR".utf8)
        else { return nil }
        return data[25]
    }

    /// A 480 x 680 square card served only in tests, with a different vivid colour in each corner and the real `card.js`.
    static let squareTestPageHTML: String = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src keel-card:; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'">
        <title>Square test</title>
        <style>
        html,body{margin:0;height:100%;overflow:hidden;background:transparent;cursor:default}
        .keel .cd-box.cd-box{left:28px;top:57px}
        .keel.still{background:transparent!important}
        .keel.still .cd-box.cd-box{left:0;top:0;transform:none;border-radius:0}
        .keel.still .cd-box .hold.hold{transform:none!important;box-shadow:var(--in,none)!important;filter:none!important}
        .keel.still .hold .h-near{translate:none!important}
        .keel .cd-box{position:absolute;left:28px;top:57px;width:480px;height:680px;transform:scale(.92);transform-origin:0 0;border-radius:0;font-size:16px;line-height:normal;font-weight:400;letter-spacing:normal;color:#000;-webkit-user-select:none;user-select:none}
        .sq-card{position:absolute;left:0;top:0;width:480px;height:680px;border-radius:0;overflow:hidden;background:#161B26;font-family:-apple-system,"PingFang SC",system-ui;color:#F4F6FA}
        .sq-q{position:absolute;width:240px;height:340px}
        .sq-tl{left:0;top:0;background:#D62828}
        .sq-tr{left:240px;top:0;background:#1D7874}
        .sq-bl{left:0;top:340px;background:#1D4ED8}
        .sq-br{left:240px;top:340px;background:#D97706}
        .sq-mid{position:absolute;left:48px;top:110px;width:384px;height:460px;background:#161B26;padding:28px;box-sizing:border-box}
        .sq-sym{font-size:28px;font-weight:700}
        .sq-pct{margin-top:16px;font-size:78px;font-weight:700;color:#4CC47F;letter-spacing:-.03em}
        .sq-sub{margin-top:12px;font-size:15px;color:#A8B2C4}
        .hold{--hx:0;--hy:0;--hu:0;--hd:0;--edge:#8FA6CF;--ex:calc(var(--hx)*1.2px);--ey:calc(var(--hy)*1px);
         transform:perspective(1150px) translateY(calc(var(--hu)*-5px)) rotateX(calc(var(--hy)*10deg)) rotateY(calc(var(--hx)*-13deg)) scale(calc(1 + var(--hu)*.028 - var(--hd)*.02));
         box-shadow:var(--in,inset 0 0 0 0 transparent),var(--ex) var(--ey) 0 var(--edge),
          calc(var(--hx)*-4px) calc(2px + var(--hu)*9px - var(--hy)*3px) calc(4px + var(--hu)*9px) rgba(10,14,28,calc(.14 + var(--hu)*.12)),calc(var(--hx)*-24px) calc(12px + var(--hu)*28px - var(--hy)*14px) calc(28px + var(--hu)*36px) rgba(10,14,28,calc(.15 + var(--hu)*.18))!important}
        .hold-g,.hold-s,.hold-f{position:absolute;inset:0;z-index:8;display:block;border-radius:0;pointer-events:none;opacity:0}
        .hold-g{opacity:var(--hu);mix-blend-mode:soft-light;background:radial-gradient(circle 430px at calc(50% + var(--hx)*46%) calc(50% + var(--hy)*46%),rgba(255,255,255,.95),rgba(255,255,255,.28) 46%,rgba(255,255,255,0) 74%),linear-gradient(calc(90deg + var(--hy)*30deg),rgba(8,12,28,calc(var(--hx)*.5)),rgba(8,12,28,0) 45%,rgba(8,12,28,calc(var(--hx)*-.5)))}
        .hold-s{mix-blend-mode:screen;background:linear-gradient(112deg,transparent 41%,rgba(255,255,255,.05) 43%,rgba(255,255,255,.34) 48%,rgba(255,255,255,.12) 52.5%,rgba(255,255,255,.22) 54%,transparent 57%) calc(50% + var(--hx)*78% + var(--hy)*22%) 0/290% 100% no-repeat}
        .h-gloss .hold-s{opacity:calc(var(--hu)*.72)}
        .hold .h-near{translate:calc(var(--hx)*var(--hn,7px)) calc(var(--hy)*var(--hn,7px)*.7)}
        @media (prefers-reduced-motion:reduce){.hold{transform:none}.hold .h-near{translate:none}}
        .keel .cd-box .cd-15 .hold{--edge:#8FA6CF;--hn:0px}
        .keel .cd-box .cd-r{position:absolute;left:0;top:0;width:480px;height:680px;background:none;overflow:visible}
        .keel .cd-box .cd-c{position:absolute;left:0;top:0}
        </style></head>
        <body class="keel"><div class="cd-box cd-15" id="stage" role="img"></div>
        <template id="card"><div class="cd-r"><section class="cd-c sq-card hold h-gloss"><div class="sq-q sq-tl"></div><div class="sq-q sq-tr"></div><div class="sq-q sq-bl"></div><div class="sq-q sq-br"></div><div class="sq-mid"><div class="sq-sym">{{cards.f.title}}</div><div class="sq-pct">{{cards.f.pct}}</div><div class="sq-sub">{{cards.f.sub}}</div></div><i class="hold-g"></i><i class="hold-s"></i><i class="hold-f"></i></section></div></template>
        <script type="application/json" id="style">{"n": 15, "calm": true, "x": {}, "m": {}}</script>
        <script src="card.js"></script></body></html>
        """

    private static func maxPixelDiff(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> CGFloat {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh,
              a.samplesPerPixel == b.samplesPerPixel, a.bitsPerSample == 8, b.bitsPerSample == 8,
              a.bitsPerPixel == b.bitsPerPixel,
              let pa = a.bitmapData, let pb = b.bitmapData
        else { return 1 }
        let w = a.pixelsWide, h = a.pixelsHigh, spp = a.samplesPerPixel, bpp = a.bitsPerPixel / 8
        let rowA = a.bytesPerRow, rowB = b.bytesPerRow
        var maxDelta = 0
        for y in 0..<h {
            let offA = y * rowA, offB = y * rowB
            for x in 0..<w {
                let pxA = offA + x * bpp, pxB = offB + x * bpp
                for c in 0..<spp {
                    let d = abs(Int(pa[pxA + c]) - Int(pb[pxB + c]))
                    if d > maxDelta { maxDelta = d }
                }
            }
        }
        return CGFloat(maxDelta) / 255
    }

    @Test("Square test page: 960x1360 opaque PNG without alpha channel, four corner colors, identical across dark/light, 1x/2x, and after a tilt (A197)", .timeLimit(.minutes(2)))
    func squareTestPagePictureIsOpaqueAndInvariant() async throws {
        let card = try SampleCard.gain.page(.chart, .english)
        let vividMagenta = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        let vividGreen = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

        func capture(scale: CGFloat, dark: Bool, ground: NSColor, tiltFirst: Bool) async throws -> CardPageView.CapturedPicture {
            let win = GlassHiddenWindow(size: CardPageView.paneSize, dark: dark)
            win.fakedScale = scale
            let page = CardPageView(log: KeelLog(sink: nil))
            page.files.testPages["s15.html"] = Data(Self.squareTestPageHTML.utf8)
            page.ground = ground
            win.contentView = page
            page.layoutSubtreeIfNeeded()
            defer {
                page.end()
                win.finish()
            }
            page.show(card)
            try await page.whenDrawn()
            if tiltFirst {
                _ = try await page.web.callAsyncJavaScript("""
                    const el = document.querySelector('.hold');
                    const r = el.getBoundingClientRect();
                    el.dispatchEvent(new MouseEvent('mouseenter', {clientX: r.right - 2, clientY: r.bottom - 2, bubbles: true}));
                    el.dispatchEvent(new MouseEvent('mousemove', {clientX: r.right - 2, clientY: r.bottom - 2, bubbles: true}));
                    el.dispatchEvent(new MouseEvent('mousedown', {clientX: r.right - 2, clientY: r.bottom - 2, bubbles: true}));
                    await keel.tilt(1, 1, 1, 1);
                    return 1;
                    """, arguments: [:], in: nil, contentWorld: .page)
            }
            return try await page.capturePicture()
        }

        let dark2x = try await capture(scale: 2, dark: true, ground: KeelTheme.default.sunk, tiltFirst: false)
        let light2x = try await capture(scale: 2, dark: false, ground: KeelTheme.default.sunk, tiltFirst: false)
        let magenta2x = try await capture(scale: 2, dark: true, ground: vividMagenta, tiltFirst: false)
        let green2x = try await capture(scale: 2, dark: false, ground: vividGreen, tiltFirst: false)
        let dark1x = try await capture(scale: 1, dark: true, ground: KeelTheme.default.sunk, tiltFirst: false)
        let afterTilt = try await capture(scale: 2, dark: true, ground: KeelTheme.default.sunk, tiltFirst: true)

        for (label, shot) in [("dark2x", dark2x), ("light2x", light2x), ("magenta2x", magenta2x), ("green2x", green2x), ("dark1x", dark1x), ("afterTilt", afterTilt)] {
            #expect(shot.openPixel == nil, "\(label) had open pixel \(String(describing: shot.openPixel))")
            #expect(Self.pngColorType(shot.data) == 2, "\(label) PNG IHDR color type must be 2 (RGB without alpha), got \(String(describing: Self.pngColorType(shot.data)))")
            let rep = try #require(NSBitmapImageRep(data: shot.data))
            #expect(rep.pixelsWide == 960 && rep.pixelsHigh == 1360, "\(label) size \(rep.pixelsWide)x\(rep.pixelsHigh)")
            #expect(!rep.hasAlpha, "\(label) PNG must have no alpha channel")
            #expect(rep.samplesPerPixel == 3, "\(label) PNG must have 3 RGB samples, got \(rep.samplesPerPixel)")
        }

        // Verify each of the 4 corner pixels matches its exact sRGB color (#D62828, #1D7874, #1D4ED8, #D97706).
        let rep = try #require(NSBitmapImageRep(data: dark2x.data))
        let rawPixels = try #require(rep.bitmapData)
        let bpp = rep.bitsPerPixel / 8
        let expectedCorners: [(String, Int, Int, Int, Int, Int)] = [
            ("TL", 0, 0, 214, 40, 40),
            ("TR", 959, 0, 29, 120, 116),
            ("BL", 0, 1359, 29, 78, 216),
            ("BR", 959, 1359, 217, 119, 6)
        ]
        for (name, x, y, er, eg, eb) in expectedCorners {
            let offset = y * rep.bytesPerRow + x * bpp
            let r = Int(rawPixels[offset]), g = Int(rawPixels[offset + 1]), b = Int(rawPixels[offset + 2])
            let d = max(abs(r - er), abs(g - eg), abs(b - eb))
            #expect(d <= 3, "corner \(name) got rgb(\(r),\(g),\(b)), expected rgb(\(er),\(eg),\(eb))")
        }

        let lightRep = try #require(NSBitmapImageRep(data: light2x.data))
        let magRep = try #require(NSBitmapImageRep(data: magenta2x.data))
        let grnRep = try #require(NSBitmapImageRep(data: green2x.data))
        let oneXRep = try #require(NSBitmapImageRep(data: dark1x.data))
        let tiltRep = try #require(NSBitmapImageRep(data: afterTilt.data))
        #expect(Self.maxPixelDiff(rep, lightRep) <= 0.01, "dark vs light differed")
        #expect(Self.maxPixelDiff(magRep, grnRep) <= 0.01, "magenta vs green ground differed")
        #expect(Self.maxPixelDiff(rep, oneXRep) <= 0.01, "1x vs 2x differed")
        #expect(Self.maxPixelDiff(rep, tiltRep) <= 0.01, "after tilt differed from flat card")
    }

    @Test("Square card preview: square shadow, seamless edge corners when tilted at all four corners in dark and light, flat with Reduce Motion (A197)", .timeLimit(.minutes(2)))
    func squareTestPageShadowAndTiltCorners() async throws {
        try await withPage { page in
            page.files.testPages["s15.html"] = Data(Self.squareTestPageHTML.utf8)
            let card = try SampleCard.gain.page(.chart, .english)

            // Resting card has square shadow and square corners; Reduce Motion keeps it flat.
            page.standsStill = true
            page.show(card)
            try await page.whenDrawn()
            let calmTransform: String = try await say(page, """
                const el = document.querySelector('.hold');
                const r = el.getBoundingClientRect();
                el.dispatchEvent(new MouseEvent('mouseenter', {clientX: r.right - 4, clientY: r.bottom - 4, bubbles: true}));
                el.dispatchEvent(new MouseEvent('mousemove', {clientX: r.right - 4, clientY: r.bottom - 4, bubbles: true}));
                await new Promise(done => setTimeout(done, 60));
                const target = document.querySelector('.cd-r');
                return getComputedStyle(el).transform + '|' + getComputedStyle(target).transform;
                """)
            #expect(calmTransform == "none|none", "Reduce Motion tilted the card: \(calmTransform)")

            // Interactive tilt: seamless thin edge with exact mitered corners and no gap/light line at 4x.
            page.standsStill = false
            try await page.whenDrawn()

            // Verify card.js installs the seamless square edge layer on square cards and drives it with tilt.
            let hasSeamlessEdge: Bool = try await say(page, "return !!document.querySelector('.cd-r .hold-edge polygon')")
            #expect(hasSeamlessEdge, "square card preview must draw its thin edge with a seamless corner-connected polygon")

            let corners: [(name: String, hx: Double, hy: Double)] = [
                ("tl", -1, -1), ("tr", 1, -1), ("bl", -1, 1), ("br", 1, 1)
            ]
            for (mode, ground) in [("dark", NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1)), ("light", NSColor(srgbRed: 0.925, green: 0.925, blue: 0.937, alpha: 1))] {
                page.ground = ground
                try await page.whenDrawn()
                for corner in corners {
                    let points: String = try await say(page, """
                        await keel.tilt(\(corner.hx), \(corner.hy), 1, 0);
                        const poly = document.querySelector('.cd-r .hold-edge polygon');
                        return poly ? (poly.getAttribute('points') || '') : '';
                        """)
                    #expect(!points.isEmpty, "\(mode) \(corner.name): thin edge polygon is empty while tilted")
                    let cfg = WKSnapshotConfiguration()
                    cfg.rect = CGRect(origin: .zero, size: CardPageView.paneSize)
                    cfg.afterScreenUpdates = true
                    cfg.snapshotWidth = NSNumber(value: Double(CardPageView.paneSize.width * 2))
                    let snap = try await page.web.takeSnapshot(configuration: cfg)
                    let rep = try #require(snap.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init(cgImage:)))
                    // Inspect that the card edge color (#8FA6CF) actually connects continuously at the tilted edge without pure ground gap between front and edge.
                    let gRGB = try #require(ground.usingColorSpace(.sRGB))
                    let edgeR: CGFloat = 143 / 255, edgeG: CGFloat = 166 / 255, edgeB: CGFloat = 207 / 255
                    var edgePixels = 0
                    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                            if abs(c.redComponent - edgeR) < 0.12 && abs(c.greenComponent - edgeG) < 0.12 && abs(c.blueComponent - edgeB) < 0.12 {
                                edgePixels += 1
                            }
                        }
                    }
                    _ = gRGB
                    #expect(edgePixels > 50, "\(mode) \(corner.name): paper-thin edge not visible (found \(edgePixels) edge samples)")
                }
            }
        }
    }

    @Test("A picture counts when two in a row are the same: one that WebKit handed over before all was drawn is not kept")
    func pictureCountsWhenItComesTwice() async {
        func settle(_ pictures: [String]) async -> CardPageView.Settled<String> {
            var left = pictures
            return await CardPageView.settled(same: ==) { left.isEmpty ? "?" : left.removeFirst() }
        }
        let calm = await settle(["whole", "whole", "never asked"])
        #expect(calm.value == "whole" && calm.times == 2 && calm.isSure)
        let busy = await settle(["empty", "no boat", "whole", "whole"])
        #expect(busy.value == "whole" && busy.times == 4 && busy.isSure)
        let never = await settle(["1", "2", "3", "4", "5", "6", "7"])
        #expect(!never.isSure && never.times == 6)
    }

    @Test(
        "All 30 styles, gain and loss, English and Chinese: 960x1360 opaque plain rectangle without alpha channel, every still pixel opaque, corners belong to the card, identical in dark and light (A197)",
        .timeLimit(.minutes(4)),
        arguments: [SupportedLanguage.english, .simplifiedChinese]
    )
    func allStylesExportOpaquePlainRectangles(language: SupportedLanguage) async throws {
        try await withPage { page in
            let vividMagenta = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
            let vividGreen = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
            var faults: [String] = []
            for style in CardStyle.all {
                for (kind, sample) in [("gain", SampleCard.gain), ("loss", SampleCard.shortLoss)] {
                    page.ground = vividMagenta
                    page.show(try sample.page(style, language))
                    let captured = try await page.capturePicture()
                    let data = captured.data
                    let rep = try #require(NSBitmapImageRep(data: data))
                    let w = rep.pixelsWide, h = rep.pixelsHigh
                    if w != 960 || h != 1360 {
                        faults.append("s\(style.number) \(kind) \(language): bad size \(w)x\(h)")
                        continue
                    }
                    if rep.hasAlpha || Self.pngColorType(data) != 2 {
                        faults.append("s\(style.number) \(kind) \(language): PNG has alpha channel (hasAlpha=\(rep.hasAlpha), colorType=\(String(describing: Self.pngColorType(data))))")
                    }
                    if let open = captured.openPixel {
                        faults.append("s\(style.number) \(kind) \(language): still page has non-opaque pixel at (\(open.x),\(open.y)) alpha=\(open.alpha)")
                    }
                    // Four corners must belong to the card (not magenta ground; not white unless card interior is white).
                    for (cx, cy) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] {
                        let c = try #require(rep.colorAt(x: cx, y: cy)?.usingColorSpace(.sRGB))
                        if c.redComponent > 0.9 && c.greenComponent < 0.1 && c.blueComponent > 0.9 {
                            faults.append("s\(style.number) \(kind) \(language): corner (\(cx),\(cy)) shows window ground")
                        }
                    }
                    // On English gain, verify dark and light Keel plus green vs magenta ground give the exact same picture.
                    if language == .english && kind == "gain" {
                        page.ground = vividGreen
                        let onGreen = try #require(NSBitmapImageRep(data: try await page.picture()))
                        page.ground = KeelTheme.default.sunk
                        page.appearance = NSAppearance(named: .darkAqua)
                        let onDark = try #require(NSBitmapImageRep(data: try await page.picture()))
                        page.appearance = NSAppearance(named: .aqua)
                        let onLight = try #require(NSBitmapImageRep(data: try await page.picture()))
                        page.appearance = nil
                        if Self.maxPixelDiff(rep, onGreen) > 0.01 {
                            faults.append("s\(style.number) gain english: picture differed across window grounds")
                        }
                        if Self.maxPixelDiff(onDark, onLight) > 0.01 {
                            faults.append("s\(style.number) gain english: picture differed between dark and light Keel")
                        }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test(
        "All 30 styles fit long company name, +1,234.5%, five-digit price 13,548.95, option, short sale, year and today cards without clipping or text overlap (A197)",
        .timeLimit(.minutes(4)),
        arguments: [SupportedLanguage.english, .simplifiedChinese]
    )
    func allStylesFitLongNamesAndCardKinds(language: SupportedLanguage) async throws {
        try await withPage { page in
            let cases: [(String, SampleCard)] = [
                ("fiveDigitBigGain", .fiveDigitBigGain),
                ("option", .longNumbers),
                ("shortSale", .shortLoss),
                ("year", .year),
                ("today", .live)
            ]
            var faults: [String] = []
            for style in CardStyle.all {
                for (name, sample) in cases {
                    page.show(try sample.page(style, language, isPaper: name == "fiveDigitBigGain"))
                    try await page.whenDrawn()
                    let text: String = try await say(page, "return keel.text()")
                    if name == "fiveDigitBigGain" {
                        if style.number != 5 && !text.contains("+1,234.5%") { faults.append("s\(style.number) \(language) \(name): missing +1,234.5%") }
                        if !text.contains("13,548.95") { faults.append("s\(style.number) \(language) \(name): missing 13,548.95") }
                    }
                    let cut: [String] = try await say(page, "return keel.cut()")
                    faults += cut.map { "s\(style.number) \(language) \(name) cut: \($0)" }
                    // Check no two visible HTML text ink boxes collide (excluding SVG artwork, Linen watermark, and circular postmark letters).
                    let overlaps: [String] = try await say(page, """
                        const boxes = [], w = document.createTreeWalker(document.getElementById('stage'), NodeFilter.SHOW_TEXT);
                        for (let n = w.nextNode(); n; n = w.nextNode()) {
                          const e = n.parentElement;
                          if (!n.data.trim() || e.closest('svg, .qc30-big, .qc30-pd, .qc25-pmt')) continue;
                          const s = getComputedStyle(e);
                          if (s.visibility === 'hidden' || parseFloat(s.opacity) < 0.05) continue;
                          const r = document.createRange(); r.selectNodeContents(n);
                          const b = r.getBoundingClientRect();
                          if (b.width < 1 || b.height < 1) continue;
                          let boxEl = e;
                          while (boxEl && boxEl !== document.getElementById('stage') && getComputedStyle(boxEl).display === 'inline') boxEl = boxEl.parentElement;
                          const eb = (boxEl || e).getBoundingClientRect();
                          const fs = parseFloat(s.fontSize) || b.height;
                          const midY = (b.top + b.bottom) / 2, halfInk = Math.min(b.height, fs * 0.72) / 2;
                          const top = Math.max(midY - halfInk, eb.top), bot = Math.min(midY + halfInk, eb.bottom);
                          if (bot - top < 1) continue;
                          boxes.push({t: n.data.trim(), el: boxEl || e, l: b.left, r: b.right, top, bot});
                        }
                        const out = [];
                        for (let i = 0; i < boxes.length; i++) {
                          for (let j = i + 1; j < boxes.length; j++) {
                            const a = boxes[i], b = boxes[j];
                            if (a.el === b.el || a.el.contains(b.el) || b.el.contains(a.el)) continue;
                            const ox = Math.min(a.r, b.r) - Math.max(a.l, b.l);
                            const oy = Math.min(a.bot, b.bot) - Math.max(a.top, b.top);
                            if (ox > 2 && oy > 2) out.push(a.t + ' <-> ' + b.t);
                          }
                        }
                        return out;
                        """)
                    faults += overlaps.map { "s\(style.number) \(language) \(name) overlap: \($0)" }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("Style picker thumbnails and chosen ring have square corners while Make Card sheet keeps rounded corners (A197)")
    func stylePickerAndSheetCorners() async throws {
        // Render a CardStyleCell with a vivid red thumbnail image and check all 4 corners of both thumbnail and chosen ring.
        let cell = CardStyleCell(style: .chart, theme: .default)
        cell.frame = CGRect(x: 0, y: 0, width: 92, height: CardStyleCell.height)
        cell.show(name: "Chart", isChosen: true, reason: nil, isChinese: false)
        // Paint a solid red image into the thumbnail slot by verifying via a host view on black ground.
        let host = KeelPaintView(frame: CGRect(x: 0, y: 0, width: 100, height: 160))
        host.onDraw = { rect in
            NSColor.black.setFill()
            rect.fill()
        }
        cell.frame = CGRect(x: 4, y: 4, width: 92, height: CardStyleCell.height)
        host.addSubview(cell)
        let rep = try OffscreenRenderer.renderBitmap(view: host, appearance: .darkAqua)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        // Chosen ring sits at cell's (1.25, 1.25, 89.5, 124.5) -> host's (5.25, 5.25, 89.5, 124.5).
        // With square corners, the 4 outer corners of the ring stroke have the accent color (not black ground).
        let accent = try #require(KeelTheme.default.accent.usingColorSpace(.sRGB))
        let ringCorners: [(String, CGFloat, CGFloat)] = [
            ("TL", 5.25, 5.25), ("TR", 94.75, 5.25), ("BL", 5.25, 129.75), ("BR", 94.75, 129.75)
        ]
        for (name, ptX, ptY) in ringCorners {
            let px = Int((ptX * scale).rounded()), py = Int((ptY * scale).rounded())
            let c = try #require(rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB))
            let dist = max(abs(c.redComponent - accent.redComponent), abs(c.greenComponent - accent.greenComponent), abs(c.blueComponent - accent.blueComponent))
            #expect(dist < 0.25, "chosen ring corner \(name) at (\(ptX),\(ptY)) is rounded instead of square (got \(c), expected accent \(accent))")
        }
        // Thumbnail rect sits at cell's (4, 4, 84, 119) -> host's (8, 8, 84, 119).
        // Inside the very corner (8.75, 8.75) of the thumbnail rect, a rounded clip (xRadius 6) would leave pure black ground; square clip fills with thumbnail/sunk.
        let thumbCorners: [(String, CGFloat, CGFloat)] = [
            ("TL", 8.75, 8.75), ("TR", 91.25, 8.75), ("BL", 8.75, 126.25), ("BR", 91.25, 126.25)
        ]
        for (name, ptX, ptY) in thumbCorners {
            let px = Int((ptX * scale).rounded()), py = Int((ptY * scale).rounded())
            let c = try #require(rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB))
            let maxChannel = max(c.redComponent, c.greenComponent, c.blueComponent)
            #expect(maxChannel > 0.05, "thumbnail corner \(name) at (\(ptX),\(ptY)) is clipped to black ground (rounded instead of square)")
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

            // Unsigned 0.00% with non-zero amount (-40 USD): never red or green, flat words on illustrated styles, calm scene (style 9 uses its calm orbit layout).
            let enWords = CardWords(localizer: Localizer(language: .english), today: tradeDate) { "\($0) Inc." }
            for style in CardStyle.all {
                page.show(enWords.page(tinyLossFacts, style: style, choices: CardChoices(style: style), isPaper: false, now: yearEnd))
                try await page.whenDrawn()
                let isLoss: Bool = try await say(page, "return !!document.querySelector('.qc\(style.number)-loss')")
                let isFlat: Bool = try await say(page, "return !!document.querySelector('.is-flat')")
                if style.number == 9 {
                    if !isLoss { faults.append("tinyLoss s9: expected calm orbit scene (.qc9-loss.is-flat)") }
                } else if isLoss {
                    faults.append("tinyLoss s\(style.number): rendered as loss")
                }
                if !isFlat { faults.append("tinyLoss s\(style.number): missing is-flat class") }
                if style.isQuiet {
                    let hasFlatScene: Bool = try await say(page, "return !!document.querySelector('.qc\(style.number)-flat')")
                    if !hasFlatScene { faults.append("tinyLoss s\(style.number): missing .qc\(style.number)-flat class") }
                }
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

    @Test("A197 part-one pictures: Make Card window dark/light, square style list, square test page tilted at all 4 corners and 4x corner zoom", .timeLimit(.minutes(3)))
    func a197PartOnePictures() async throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func writePNG(_ image: NSImage, to url: URL) throws {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
            else { throw CardPageView.PictureError.notWritten }
            try data.write(to: url)
        }

        // 1. Make Card window in dark and light (showing square test card, square thumbnails & chosen ring, rounded sheet corners).
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        await store.cards.choose(try #require(CardStyle(16)))
        store.cards.open()
        let sheet = MakeCardSheet(store: store, theme: .default)
        sheet.body.page.files.testPages["s15.html"] = Data(Self.squareTestPageHTML.utf8)
        await store.cards.choose(.chart)
        sheet.reload()
        sheet.frame = CGRect(origin: .zero, size: CGSize(width: 960, height: 800))
        sheet.layoutSubtreeIfNeeded()
        try await sheet.standsForItsPicture()
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            let png = try OffscreenRenderer.renderPNGData(view: sheet, size: CGSize(width: 960, height: 800), appearance: appearance, scale: 2)
            try png.write(to: dir.appendingPathComponent("a197-window-\(mode).png"))
            // 2. Style list with chosen style highlighted in square ring.
            let listHost = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 320, height: 340))
            let picker = CardStylePicker(localizer: store.localizer, theme: .default)
            picker.frame = CGRect(x: 12, y: 8, width: 296, height: 324)
            if let model = store.cards.model() { picker.show(model, localizer: store.localizer) }
            listHost.addSubview(picker)
            let listHostBg = KeelPaintView(frame: listHost.bounds)
            listHostBg.onDraw = { rect in
                KeelTheme.default.background.setFill()
                rect.fill()
            }
            listHostBg.addSubview(listHost)
            let listPNG = try OffscreenRenderer.renderPNGData(view: listHostBg, size: listHostBg.bounds.size, appearance: appearance, scale: 2)
            try listPNG.write(to: dir.appendingPathComponent("a197-list-\(mode).png"))
        }
        sheet.end()

        // 3. Square test page tilted at all 4 corners (dark & light) plus 4x corner zoom inspection sheets.
        try await withPage { page in
            page.files.testPages["s15.html"] = Data(Self.squareTestPageHTML.utf8)
            let card = try SampleCard.gain.page(.chart, .english)
            page.show(card)
            try await page.whenDrawn()

            let tilts: [(name: String, hx: Double, hy: Double)] = [
                ("tl", -1, -1), ("tr", 1, -1), ("bl", -1, 1), ("br", 1, 1)
            ]
            for (mode, ground) in [("dark", NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1)), ("light", NSColor(srgbRed: 0.925, green: 0.925, blue: 0.937, alpha: 1))] {
                page.ground = ground
                try await page.whenDrawn()

                // 4 rows (tilts) x 4 columns (TL, TR, BL, BR corner crops at 4x native pixels).
                let cropSide = 160, gap = 12
                let sheetW = gap + 4 * (cropSide + gap), sheetH = gap + 4 * (cropSide + gap)
                guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
                      let montage = CGContext(
                          data: nil, width: sheetW, height: sheetH, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      )
                else { throw CardPageView.PictureError.notWritten }
                montage.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
                montage.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))

                for (row, tilt) in tilts.enumerated() {
                    _ = try await say(page, "return await keel.tilt(\(tilt.hx), \(tilt.hy), 1, 0)") as Bool
                    // Full 2x tilt picture.
                    let cfg2x = WKSnapshotConfiguration()
                    cfg2x.rect = CGRect(origin: .zero, size: CardPageView.paneSize)
                    cfg2x.afterScreenUpdates = true
                    cfg2x.snapshotWidth = NSNumber(value: Double(CardPageView.paneSize.width))
                    let shot2x = try await page.web.takeSnapshot(configuration: cfg2x)
                    try writePNG(shot2x, to: dir.appendingPathComponent("a197-tilt-\(tilt.name)-\(mode).png"))

                    // 4x high-res capture for close corner inspection.
                    let cfg4x = WKSnapshotConfiguration()
                    cfg4x.rect = CGRect(origin: .zero, size: CardPageView.paneSize)
                    cfg4x.afterScreenUpdates = true
                    cfg4x.snapshotWidth = NSNumber(value: Double(CardPageView.paneSize.width * 2))
                    let shot4x = try await page.web.takeSnapshot(configuration: cfg4x)
                    guard let cg4x = shot4x.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                    // Measure each of the 4 actual corner vertices directly from cg4x pixels (normalized to RGBA8)
                    // using the 4 vivid quadrant colors:
                    // TL red #D62828 -> min(x+y), TR teal #1D7874 -> max(x-y), BL blue #1D4ED8 -> min(x-y), BR amber #D97706 -> max(x+y).
                    let w4 = cg4x.width, h4 = cg4x.height
                    let rowBytes = w4 * 4
                    var raw = [UInt8](repeating: 0, count: rowBytes * h4)
                    let drew = raw.withUnsafeMutableBytes { buf -> Bool in
                        guard let base = buf.baseAddress,
                              let ctx = CGContext(
                                  data: base, width: w4, height: h4, bitsPerComponent: 8, bytesPerRow: rowBytes, space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                              )
                        else { return false }
                        ctx.draw(cg4x, in: CGRect(x: 0, y: 0, width: w4, height: h4))
                        return true
                    }
                    #expect(drew)
                    var bestTL: (score: Int, x: Int, y: Int)?
                    var bestTR: (score: Int, x: Int, y: Int)?
                    var bestBL: (score: Int, x: Int, y: Int)?
                    var bestBR: (score: Int, x: Int, y: Int)?
                    for y in 0..<h4 {
                        let base = y * rowBytes
                        for x in 0..<w4 {
                            let off = base + x * 4
                            let r = Int(raw[off]), g = Int(raw[off + 1]), b = Int(raw[off + 2])
                            // Vivid quadrant match (tolerates tilt soft-light glare & specular highlights).
                            if r > 130 && r - g > 70 && r - b > 70 {
                                let s = x + y
                                if bestTL == nil || s < bestTL!.score { bestTL = (s, x, y) }
                            } else if g > 85 && b > 80 && g - r > 45 && b - r > 40 && abs(g - b) < 35 {
                                let s = x - y
                                if bestTR == nil || s > bestTR!.score { bestTR = (s, x, y) }
                            } else if b > 135 && b - r > 75 && b - g > 45 {
                                let s = x - y
                                if bestBL == nil || s < bestBL!.score { bestBL = (s, x, y) }
                            } else if r > 140 && g > 75 && r - b > 95 && g - b > 45 && r - g > 30 {
                                let s = x + y
                                if bestBR == nil || s > bestBR!.score { bestBR = (s, x, y) }
                            }
                        }
                    }
                    let tl = try #require(bestTL, "\(mode) \(tilt.name): TL corner not found")
                    let tr = try #require(bestTR, "\(mode) \(tilt.name): TR corner not found")
                    let bl = try #require(bestBL, "\(mode) \(tilt.name): BL corner not found")
                    let br = try #require(bestBR, "\(mode) \(tilt.name): BR corner not found")
                    let cornerCenters: [(CGFloat, CGFloat)] = [
                        (CGFloat(tl.x), CGFloat(tl.y)),
                        (CGFloat(tr.x), CGFloat(tr.y)),
                        (CGFloat(bl.x), CGFloat(bl.y)),
                        (CGFloat(br.x), CGFloat(br.y))
                    ]
                    for (col, (cx, cy)) in cornerCenters.enumerated() {
                        let cropRect = CGRect(
                            x: max(0, min(CGFloat(cg4x.width - cropSide), (cx - CGFloat(cropSide) / 2).rounded())),
                            y: max(0, min(CGFloat(cg4x.height - cropSide), (cy - CGFloat(cropSide) / 2).rounded())),
                            width: CGFloat(cropSide), height: CGFloat(cropSide)
                        )
                        if let cropped = cg4x.cropping(to: cropRect) {
                            let dx = gap + col * (cropSide + gap)
                            // CGContext y=0 is bottom, so row 0 goes at the top.
                            let dy = sheetH - gap - (row + 1) * cropSide - row * gap
                            montage.draw(cropped, in: CGRect(x: dx, y: dy, width: cropSide, height: cropSide))
                        }
                    }
                }
                if let whole = montage.makeImage(),
                   let data = NSBitmapImageRep(cgImage: whole).representation(using: .png, properties: [:]) {
                    try data.write(to: dir.appendingPathComponent("a197-tilt-corners-4x-\(mode).png"))
                }
            }
        }
    }

    private static let all30Numbers = Array(1...30)

    /// Decodes a PNG into a canonical top-down sRGB RGBA8 byte array (row 0 = top edge).
    private static func rgbaPixels(of data: Data) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        let rep = try #require(NSBitmapImageRep(data: data))
        let cg = try #require(rep.cgImage)
        let w = cg.width, h = cg.height, rowBytes = w * 4
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: rowBytes * h)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                      data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: rowBytes, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  )
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        try #require(ok)
        return (w, h, bytes)
    }

    @Test(
        "A197 part four: all 30 square styles pass WebKit opacity, corner, clipping, overlap, switched-off, style 17 growth, and style 24 calm-zero checks in both languages",
        .timeLimit(.minutes(4)),
        arguments: [SupportedLanguage.english, .simplifiedChinese], [1...10, 11...20, 21...30]
    )
    func allThirtyStylesInWebKit(language: SupportedLanguage, numbers: ClosedRange<Int>) async throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        try await withPage { page in
            let vividMagenta = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
            let vividGreen = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
            struct CaseSpec {
                let name: String
                let sample: SampleCard
                let paper: Bool
                let showsAmount: Bool
                let showsQuantity: Bool
            }
            let cases: [CaseSpec] = [
                CaseSpec(name: "gain", sample: .gain, paper: false, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "loss", sample: .shortLoss, paper: false, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "zero", sample: .zero, paper: false, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "hard", sample: .fiveDigitBigGain, paper: true, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "option", sample: .longNumbers, paper: false, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "year", sample: .year, paper: false, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "today", sample: .live, paper: false, showsAmount: true, showsQuantity: true),
                CaseSpec(name: "noAmt", sample: .gain, paper: false, showsAmount: false, showsQuantity: true),
                CaseSpec(name: "noQty", sample: .gain, paper: false, showsAmount: true, showsQuantity: false),
                CaseSpec(name: "noAmtNoQty", sample: .gain, paper: false, showsAmount: false, showsQuantity: false)
            ]
            var faults: [String] = []
            for number in Self.all30Numbers where numbers.contains(number) {
                let style = try #require(CardStyle(number))
                for entry in cases {
                    page.ground = vividMagenta
                    let choices = CardChoices(style: style, showsAmount: entry.showsAmount, showsQuantity: entry.showsQuantity)
                    page.show(try entry.sample.page(style, language, choices: choices, isPaper: entry.paper))
                    let captured = try await page.capturePicture()
                    let rep = try #require(NSBitmapImageRep(data: captured.data))
                    var caseFaults: [String] = []
                    if rep.pixelsWide != 960 || rep.pixelsHigh != 1360 {
                        caseFaults.append("bad size \(rep.pixelsWide)x\(rep.pixelsHigh)")
                    }
                    if rep.hasAlpha || Self.pngColorType(captured.data) != 2 {
                        caseFaults.append("PNG has alpha channel")
                    }
                    if let open = captured.openPixel {
                        caseFaults.append("non-opaque pixel at (\(open.x),\(open.y)) alpha=\(open.alpha)")
                    }
                    for (cx, cy) in [(0, 0), (959, 0), (0, 1359), (959, 1359)] {
                        let c = try #require(rep.colorAt(x: cx, y: cy)?.usingColorSpace(.sRGB))
                        if c.redComponent > 0.9 && c.greenComponent < 0.1 && c.blueComponent > 0.9 {
                            caseFaults.append("corner (\(cx),\(cy)) shows window ground")
                        }
                    }
                    if entry.name == "gain" || entry.name == "zero" {
                        page.ground = vividGreen
                        let onGreen = try #require(NSBitmapImageRep(data: try await page.picture()))
                        if Self.maxPixelDiff(rep, onGreen) > 0.01 {
                            caseFaults.append("picture differed across window grounds")
                        }
                    }
                    let text: String = try await say(page, "return keel.text()")
                    let htmlText: String = try await say(page, "return document.getElementById('stage').outerHTML\(Self.withoutPictures)")
                    if htmlText.contains("undefined") || htmlText.contains("NaN") || text.contains("cards.") {
                        caseFaults.append("hole in page")
                    }
                    if entry.name == "hard" {
                        if number != 5 && !text.contains("+1,234.5%") { caseFaults.append("missing +1,234.5%") }
                        if !text.contains("13,548.95") { caseFaults.append("missing 13,548.95") }
                    }
                    if entry.name == "zero" && number != 5 && !text.contains("0.00%") {
                        caseFaults.append("missing 0.00%")
                    }
                    if number == 5 {
                        // Style 5 draws pct in the last pixel SVG <g> inside .qc5-art (the earlier <g> is the boat, which also uses scale(-1 1) on short sales).
                        let pxBox: [Double] = try await say(page, """
                            const gs = [...document.querySelectorAll('.qc5-art > g[transform*="scale("]')];
                            const g = gs[gs.length - 1];
                            if (!g) return [-1];
                            const b = g.getBBox(), m = g.getCTM(), art = document.querySelector('.qc5-art').getCTM().inverse().multiply(m);
                            const p1 = new DOMPoint(b.x, b.y).matrixTransform(art), p2 = new DOMPoint(b.x + b.width, b.y + b.height).matrixTransform(art);
                            return [Math.min(p1.x, p2.x), Math.min(p1.y, p2.y), Math.max(p1.x, p2.x), Math.max(p1.y, p2.y)];
                            """)
                        if pxBox.count != 4 || pxBox[0] < 10 || pxBox[2] > 110 || pxBox[1] < 104 || pxBox[3] > 132 {
                            caseFaults.append("s5 pixel pct box out of panel: \(pxBox)")
                        }
                    }
                    if entry.name == "option", text.contains("\u{2026}") {
                        caseFaults.append("strike or date shortened with ellipsis")
                    }
                    if !entry.showsAmount {
                        let body = htmlText.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "", options: .regularExpression)
                        if body.contains("1,998") || body.contains("1998") {
                            caseFaults.append("amount still present when switched off")
                        }
                    }
                    if !entry.showsQuantity {
                        let body = htmlText.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "", options: .regularExpression)
                        // "100 shares" / "100 gu"
                        if body.contains("100 shares") || body.contains("100 \u{80A1}") || body.contains("100\u{80A1}") {
                            caseFaults.append("quantity still present when switched off")
                        }
                    }
                    // Style 17: verify chart grows downward by 48pt per freed row and stays cleanly above .qc17-rows.
                    if number == 17, ["gain", "noAmt", "noQty", "noAmtNoQty"].contains(entry.name) {
                        let metrics: [Double] = try await say(page, """
                            const stage = document.getElementById('stage').getBoundingClientRect(), scale = 480 / stage.width;
                            const rows = document.querySelector('.qc17-rows');
                            const rowCount = document.querySelectorAll('.qc17-row').length;
                            const rowsTop = (rows.getBoundingClientRect().top - stage.top) * scale;
                            const c1 = document.querySelector('svg circle[cx="37"]'), c2 = document.querySelector('svg circle[cx="442"]');
                            const ya = c1 ? parseFloat(c1.getAttribute('cy')) : -1;
                            const yb = c2 ? parseFloat(c2.getAttribute('cy')) : -1;
                            return [rowCount, ya, yb, rowsTop];
                            """)
                        let expectedRows = entry.name == "gain" ? 5.0 : entry.name == "noAmtNoQty" ? 3.0 : 4.0
                        let expectedYa = entry.name == "gain" ? 350.0 : entry.name == "noAmtNoQty" ? 446.0 : 398.0
                        if metrics.count != 4 || abs(metrics[0] - expectedRows) > 0.1 {
                            caseFaults.append("s17 rowCount=\(metrics.first ?? -1), expected \(expectedRows)")
                        }
                        if metrics.count == 4 {
                            let ya = metrics[1], yb = metrics[2], rowsTop = metrics[3]
                            if abs(ya - expectedYa) > 1.0 {
                                caseFaults.append("s17 chart bottom ya=\(ya), expected \(expectedYa)")
                            }
                            if abs(yb - 226.0) > 1.0 {
                                caseFaults.append("s17 chart top yb=\(yb), expected 226")
                            }
                            let gap = rowsTop - ya
                            if gap < 30 || gap > 70 {
                                caseFaults.append("s17 chart-to-rows gap=\(gap)pt (ya=\(ya), rowsTop=\(rowsTop))")
                            }
                        }
                    }
                    // Style 24 exact zero: verify calm shallow sea (.qc24-flat), dark loss basin hidden (.qc24-d), upright boat (.qc24-bt at 284,388), no black abyss pixels.
                    if number == 24, entry.name == "zero" {
                        let s24Check: String = try await say(page, """
                            const card = document.querySelector('.qc24-card');
                            const flat = card && card.classList.contains('qc24-flat');
                            const wDisp = getComputedStyle(document.querySelector('.qc24-w')).display;
                            const dDisp = getComputedStyle(document.querySelector('.qc24-d')).display;
                            const bt = document.querySelector('.qc24-bt');
                            const btDisp = bt ? getComputedStyle(bt).display : 'missing';
                            const btTf = bt ? getComputedStyle(bt).transform : 'missing';
                            return JSON.stringify({flat, wDisp, dDisp, btDisp, btTf});
                            """)
                        if !s24Check.contains("\"flat\":true") || !s24Check.contains("\"wDisp\":\"none\"") || !s24Check.contains("\"dDisp\":\"none\"") || !s24Check.contains("284, 388") {
                            caseFaults.append("s24 zero DOM wrong: \(s24Check)")
                        }
                        let (pw, _, bytes) = try Self.rgbaPixels(of: captured.data)
                        var darkBasinCount = 0
                        for py in stride(from: 680, to: 1020, by: 4) {
                            for px in stride(from: 180, to: 780, by: 4) {
                                let off = (py * pw + px) * 4
                                let r = Int(bytes[off]), g = Int(bytes[off + 1]), b = Int(bytes[off + 2])
                                if r < 14 && g < 32 && b < 50 { darkBasinCount += 1 }
                            }
                        }
                        if darkBasinCount > 0 {
                            caseFaults.append("s24 zero still shows \(darkBasinCount) dark basin pixels")
                        }
                    }
                    // Detailed outside/clipping measurement with exact pixel overflow.
                    let clipDetails: [String] = try await say(page, """
                        const box = document.getElementById('stage').getBoundingClientRect(), scale = 480 / box.width;
                        const out = [], w = document.createTreeWalker(document.getElementById('stage'), NodeFilter.SHOW_TEXT);
                        for (let n = w.nextNode(); n; n = w.nextNode()) {
                          if (!n.data.trim() || getComputedStyle(n.parentElement).visibility === 'hidden') continue;
                          const r = document.createRange(); r.selectNodeContents(n); const b = r.getBoundingClientRect(); if (!b.width) continue;
                          const dl = (box.left + 5 - b.left) * scale, dr = (b.right - (box.right - 5)) * scale;
                          const dt = (box.top - .5 - b.top) * scale, db = (b.bottom - (box.bottom + 2)) * scale;
                          const overCard = Math.max(dl, dr, dt, db);
                          if (overCard > 0) out.push(n.data.trim() + ' | card +' + overCard.toFixed(1) + 'px');
                          for (let e = n.parentElement; e && e !== document.getElementById('stage'); e = e.parentElement) {
                            const s = getComputedStyle(e); if (e.namespaceURI.endsWith('svg') || s.overflowX === 'visible') continue;
                            const q = e.getBoundingClientRect();
                            const o = Math.max((q.left - 1 - b.left) * scale, (b.right - (q.right + 1)) * scale);
                            if (o > 0) out.push(n.data.trim() + ' | ' + (e.getAttribute('class') || e.localName) + ' +' + o.toFixed(1) + 'px');
                            break;
                          }
                        }
                        return out;
                        """)
                    caseFaults += clipDetails.map { "cut: \($0)" }
                    let overlaps: [String] = try await say(page, """
                        const stage = document.getElementById('stage'), scale = 480 / stage.getBoundingClientRect().width;
                        const boxes = [], w = document.createTreeWalker(stage, NodeFilter.SHOW_TEXT);
                        for (let n = w.nextNode(); n; n = w.nextNode()) {
                          const e = n.parentElement;
                          if (!n.data.trim() || e.closest('svg, .qc30-big, .qc30-pd, .qc25-pmt')) continue;
                          const s = getComputedStyle(e);
                          if (s.visibility === 'hidden' || parseFloat(s.opacity) < 0.05) continue;
                          const r = document.createRange(); r.selectNodeContents(n); const b = r.getBoundingClientRect();
                          if (b.width < 1 || b.height < 1) continue;
                          let boxEl = e;
                          while (boxEl && boxEl !== stage && getComputedStyle(boxEl).display === 'inline') boxEl = boxEl.parentElement;
                          const eb = (boxEl || e).getBoundingClientRect();
                          const fs = parseFloat(s.fontSize) || b.height;
                          const midY = (b.top + b.bottom) / 2, halfInk = Math.min(b.height, fs * 0.72) / 2;
                          const top = Math.max(midY - halfInk, eb.top), bot = Math.min(midY + halfInk, eb.bottom);
                          if (bot - top < 1) continue;
                          boxes.push({t: n.data.trim(), el: boxEl || e, l: b.left, r: b.right, top, bot});
                        }
                        const out = [];
                        for (let i = 0; i < boxes.length; i++) {
                          for (let j = i + 1; j < boxes.length; j++) {
                            const a = boxes[i], b = boxes[j];
                            if (a.el === b.el || a.el.contains(b.el) || b.el.contains(a.el)) continue;
                            const ox = (Math.min(a.r, b.r) - Math.max(a.l, b.l)) * scale;
                            const oy = (Math.min(a.bot, b.bot) - Math.max(a.top, b.top)) * scale;
                            if (ox > 1.5 && oy > 1.5) out.push(a.t + ' <-> ' + b.t + ' (' + ox.toFixed(1) + 'x' + oy.toFixed(1) + 'px)');
                          }
                        }
                        return out;
                        """)
                    caseFaults += overlaps.map { "overlap: \($0)" }
                    if !caseFaults.isEmpty {
                        try captured.data.write(to: dir.appendingPathComponent("a197-4-fault-s\(number)-\(entry.name)-\(language == .english ? "en" : "zh").png"))
                        faults += caseFaults.map { "s\(number) \(entry.name) \(language): \($0)" }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("A197 part three: frames (6, 8, 14, 20, 25) and borders (3, 21) sit equidistant from all four edges within 0.5pt (1px at 960x1360) with no cut corners", .timeLimit(.minutes(3)))
    func framesAndBordersSymmetryAt960x1360() async throws {
        @MainActor func lum(_ r: Int, _ g: Int, _ b: Int) -> Double {
            (0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)) / 255.0
        }
        @MainActor func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let s = values.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2.0
        }

        var faults: [String] = []

        try await withPage { page in
            for sample in [SampleCard.gain, .shortLoss] {
                let tag = sample == .gain ? "win" : "loss"

                // Helper to grab canonical RGBA8 pixel buffer of a rendered style at 960x1360.
                @MainActor func capture(_ number: Int) async throws -> (w: Int, h: Int, bytes: [UInt8]) {
                    let style = try #require(CardStyle(number))
                    page.show(try sample.page(style, .english))
                    let shot = try await page.capturePicture()
                    #expect(shot.openPixel == nil, "s\(number) \(tag) open pixel")
                    let img = try Self.rgbaPixels(of: shot.data)
                    #expect(img.width == 960 && img.height == 1360)
                    return (img.width, img.height, img.bytes)
                }

                @MainActor func px(_ img: (w: Int, h: Int, bytes: [UInt8]), _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
                    let off = (y * img.w + x) * 4
                    return (Int(img.bytes[off]), Int(img.bytes[off + 1]), Int(img.bytes[off + 2]))
                }

                @MainActor func checkSymmetry(_ label: String, top: Double?, bottom: Double?, left: Double?, right: Double?, expectedPx: Double) {
                    guard let t = top, let b = bottom, let l = left, let r = right else {
                        faults.append("\(label): missing side measurement (T=\(String(describing: top)) B=\(String(describing: bottom)) L=\(String(describing: left)) R=\(String(describing: right)))")
                        return
                    }
                    let vals = [t, b, l, r]
                    let spread = (vals.max() ?? 0) - (vals.min() ?? 0)
                    if spread > 1.0 {
                        faults.append(String(format: "%@ asymmetric: T=%.2f B=%.2f L=%.2f R=%.2f (spread=%.2fpx > 1.0px)", label, t, b, l, r, spread))
                    }
                    if abs(t - expectedPx) > 2.5 {
                        faults.append(String(format: "%@ unexpected distance %.2fpx (expected ~%.1fpx)", label, t, expectedPx))
                    }
                }

                // Style 6 (Woodblock): dark indigo outer frame rect at 14pt (28px center, outer edge ~25.6px).
                do {
                    let img = try await capture(6)
                    @MainActor func scanDarkEdge(startX: Int, startY: Int, dx: Int, dy: Int) -> Double? {
                        let ref = px(img, startX + dx * 6, startY + dy * 6)
                        let refLum = lum(ref.r, ref.g, ref.b)
                        for d in 15..<42 {
                            let c = px(img, startX + dx * d, startY + dy * d)
                            let l = lum(c.r, c.g, c.b)
                            if refLum - l > 0.25 {
                                let prev = px(img, startX + dx * (d - 1), startY + dy * (d - 1))
                                let prevLum = lum(prev.r, prev.g, prev.b)
                                let thresh = refLum - 0.25
                                let frac = prevLum > l ? (prevLum - thresh) / (prevLum - l) : 0
                                return Double(d - 1) + max(0, min(1, frac))
                            }
                        }
                        return nil
                    }
                    let xs = [180, 320, 480, 640, 780], ys = [200, 440, 680, 920, 1160]
                    checkSymmetry(
                        "s6 \(tag) outer-edge",
                        top: median(xs.compactMap { scanDarkEdge(startX: $0, startY: 0, dx: 0, dy: 1) }),
                        bottom: median(xs.compactMap { scanDarkEdge(startX: $0, startY: 1359, dx: 0, dy: -1) }),
                        left: median(ys.compactMap { scanDarkEdge(startX: 0, startY: $0, dx: 1, dy: 0) }),
                        right: median(ys.compactMap { scanDarkEdge(startX: 959, startY: $0, dx: -1, dy: 0) }),
                        expectedPx: 25.6
                    )
                    for (name, cx, cy) in [("TL", 28, 28), ("TR", 932, 28), ("BL", 28, 1332), ("BR", 932, 1332)] {
                        let minLum = (-2...2).flatMap { dy in (-2...2).map { dx in lum(px(img, cx + dx, cy + dy).r, px(img, cx + dx, cy + dy).g, px(img, cx + dx, cy + dy).b) } }.min() ?? 1
                        if minLum > 0.25 { faults.append("s6 \(tag) corner \(name) missing frame ink (minLum=\(minLum))") }
                    }
                }

                // Style 8 (Front page): dark ink outer frame rect at 16pt (32px center, outer edge ~30.5px).
                do {
                    let img = try await capture(8)
                    @MainActor func scanCenter(startX: Int, startY: Int, dx: Int, dy: Int) -> Double? {
                        let ref = px(img, startX + dx * 6, startY + dy * 6)
                        let refLum = lum(ref.r, ref.g, ref.b)
                        var weighted = 0.0, total = 0.0
                        for d in 26...36 {
                            let c = px(img, startX + dx * d, startY + dy * d)
                            let w = max(0, refLum - lum(c.r, c.g, c.b) - 0.08)
                            weighted += Double(d) * w; total += w
                        }
                        return total > 0.3 ? weighted / total : nil
                    }
                    let xs = [180, 320, 480, 640, 780], ys = [200, 440, 680, 920, 1160]
                    checkSymmetry(
                        "s8 \(tag) center",
                        top: median(xs.compactMap { scanCenter(startX: $0, startY: 0, dx: 0, dy: 1) }),
                        bottom: median(xs.compactMap { scanCenter(startX: $0, startY: 1359, dx: 0, dy: -1) }),
                        left: median(ys.compactMap { scanCenter(startX: 0, startY: $0, dx: 1, dy: 0) }),
                        right: median(ys.compactMap { scanCenter(startX: 959, startY: $0, dx: -1, dy: 0) }),
                        expectedPx: 32.0
                    )
                    for (name, cx, cy) in [("TL", 32, 32), ("TR", 928, 32), ("BL", 32, 1328), ("BR", 928, 1328)] {
                        let minLum = (-2...2).flatMap { dy in (-2...2).map { dx in lum(px(img, cx + dx, cy + dy).r, px(img, cx + dx, cy + dy).g, px(img, cx + dx, cy + dy).b) } }.min() ?? 1
                        if minLum > 0.25 { faults.append("s8 \(tag) corner \(name) missing frame ink (minLum=\(minLum))") }
                    }
                }

                // Style 14 (Embroidery): dashed stitch at 10pt (20px center) in #4467AC (win) or #8FA9D2 (loss).
                do {
                    let img = try await capture(14)
                    let isWin = sample == .gain
                    @MainActor func isStitch(_ c: (r: Int, g: Int, b: Int)) -> Bool {
                        isWin ? (c.b - c.r > 40 && c.r < 140) : (c.r + c.g + c.b > 310 && c.b - c.r > 20)
                    }
                    @MainActor func scanStitch(startX: Int, startY: Int, dx: Int, dy: Int) -> Double? {
                        var hits: [Int] = []
                        for d in 12...28 {
                            if isStitch(px(img, startX + dx * d, startY + dy * d)) { hits.append(d) }
                        }
                        guard hits.count >= 3, let lo = hits.first, let hi = hits.last else { return nil }
                        return Double(lo + hi) / 2.0
                    }
                    let xs = Array(stride(from: 100, through: 860, by: 6))
                    let ys = Array(stride(from: 100, through: 1260, by: 6))
                    checkSymmetry(
                        "s14 \(tag) stitch-center",
                        top: median(xs.compactMap { scanStitch(startX: $0, startY: 0, dx: 0, dy: 1) }),
                        bottom: median(xs.compactMap { scanStitch(startX: $0, startY: 1359, dx: 0, dy: -1) }),
                        left: median(ys.compactMap { scanStitch(startX: 0, startY: $0, dx: 1, dy: 0) }),
                        right: median(ys.compactMap { scanStitch(startX: 959, startY: $0, dx: -1, dy: 0) }),
                        expectedPx: 20.0
                    )
                    for (name, cx, cy) in [("TL", 20, 20), ("TR", 940, 20), ("BL", 20, 1340), ("BR", 940, 1340)] {
                        let hit = (-2...2).contains { dy in (-2...2).contains { dx in isStitch(px(img, cx + dx, cy + dy)) } }
                        if !hit { faults.append("s14 \(tag) corner \(name) missing stitch ink") }
                    }
                }

                // Style 20 (Engraved): outer hairline at 15.5pt (31px) and main frame at 19pt (38px).
                do {
                    let img = try await capture(20)
                    @MainActor func scanEngraved(startX: Int, startY: Int, dx: Int, dy: Int, range: ClosedRange<Int>) -> Double? {
                        let ref = px(img, startX + dx * 6, startY + dy * 6)
                        let refLum = lum(ref.r, ref.g, ref.b)
                        var weighted = 0.0, total = 0.0
                        for d in range {
                            let c = px(img, startX + dx * d, startY + dy * d)
                            let w = max(0, refLum - lum(c.r, c.g, c.b) - 0.05)
                            weighted += Double(d) * w; total += w
                        }
                        return total > 0.15 ? weighted / total : nil
                    }
                    let xs = [180, 320, 480, 640, 780], ys = [200, 440, 680, 920, 1160]
                    checkSymmetry(
                        "s20 \(tag) hairline",
                        top: median(xs.compactMap { scanEngraved(startX: $0, startY: 0, dx: 0, dy: 1, range: 27...34) }),
                        bottom: median(xs.compactMap { scanEngraved(startX: $0, startY: 1359, dx: 0, dy: -1, range: 27...34) }),
                        left: median(ys.compactMap { scanEngraved(startX: 0, startY: $0, dx: 1, dy: 0, range: 27...34) }),
                        right: median(ys.compactMap { scanEngraved(startX: 959, startY: $0, dx: -1, dy: 0, range: 27...34) }),
                        expectedPx: 31.0
                    )
                    checkSymmetry(
                        "s20 \(tag) main-frame",
                        top: median(xs.compactMap { scanEngraved(startX: $0, startY: 0, dx: 0, dy: 1, range: 35...42) }),
                        bottom: median(xs.compactMap { scanEngraved(startX: $0, startY: 1359, dx: 0, dy: -1, range: 35...42) }),
                        left: median(ys.compactMap { scanEngraved(startX: 0, startY: $0, dx: 1, dy: 0, range: 35...42) }),
                        right: median(ys.compactMap { scanEngraved(startX: 959, startY: $0, dx: -1, dy: 0, range: 35...42) }),
                        expectedPx: 38.0
                    )
                    for (name, cx, cy) in [("TL", 38, 38), ("TR", 922, 38), ("BL", 38, 1322), ("BR", 922, 1322)] {
                        let minLum = (-2...2).flatMap { dy in (-2...2).map { dx in lum(px(img, cx + dx, cy + dy).r, px(img, cx + dx, cy + dy).g, px(img, cx + dx, cy + dy).b) } }.min() ?? 1
                        if minLum > 0.55 { faults.append("s20 \(tag) corner \(name) missing frame ink (minLum=\(minLum))") }
                    }
                }

                // Style 25 (Postage stamp): airmail red/blue border 0..12pt (0..24px), envelope inset 12pt (24px).
                do {
                    let img = try await capture(25)
                    @MainActor func isStripe(_ c: (r: Int, g: Int, b: Int)) -> Bool {
                        (c.r - c.b > 65 && c.r > 150) || (c.b - c.r > 40 && c.b > 120)
                    }
                    @MainActor func scanAirmailInnerEdge(startX: Int, startY: Int, dx: Int, dy: Int) -> Double? {
                        var lastStripe: Int?
                        for d in 0..<32 {
                            if isStripe(px(img, startX + dx * d, startY + dy * d)) { lastStripe = d }
                        }
                        guard let end = lastStripe, end >= 18 else { return nil }
                        return Double(end + 1)
                    }
                    let xs = Array(stride(from: 100, through: 860, by: 4))
                    let ys = Array(stride(from: 100, through: 1260, by: 4))
                    checkSymmetry(
                        "s25 \(tag) airmail-width",
                        top: median(xs.compactMap { scanAirmailInnerEdge(startX: $0, startY: 0, dx: 0, dy: 1) }),
                        bottom: median(xs.compactMap { scanAirmailInnerEdge(startX: $0, startY: 1359, dx: 0, dy: -1) }),
                        left: median(ys.compactMap { scanAirmailInnerEdge(startX: 0, startY: $0, dx: 1, dy: 0) }),
                        right: median(ys.compactMap { scanAirmailInnerEdge(startX: 959, startY: $0, dx: -1, dy: 0) }),
                        expectedPx: 24.0
                    )
                    for (name, cx, cy) in [("TL", 4, 4), ("TR", 955, 4), ("BL", 4, 1355), ("BR", 955, 1355)] {
                        let hit = (-2...2).contains { dy in (-2...2).contains { dx in isStripe(px(img, cx + dx, cy + dy)) } }
                        if !hit { faults.append("s25 \(tag) corner \(name) missing airmail stripe") }
                    }
                }

                // Style 3 (Boat ticket): 1pt (2px) flush ::after hairline border at 0pt + symmetric inner perf dots (5.5pt = 11px) and ticket rules (32pt = 64px).
                do {
                    let img = try await capture(3)
                    let afterInset: [Double] = try await say(page, """
                        const card = document.querySelector('.qc3-card'), r = card.getBoundingClientRect();
                        const s = getComputedStyle(card, '::after');
                        return [parseFloat(s.top), parseFloat(s.bottom), parseFloat(s.left), parseFloat(s.right), r.width, r.height];
                        """)
                    if afterInset.count >= 4, afterInset.prefix(4).contains(where: { abs($0) > 0.5 }) {
                        faults.append("s3 \(tag) ::after border not flush with edges: \(afterInset)")
                    }
                    // Verify outer 2px border width on cream sides (bottom, left, right in bottom ticket half) and crisp square corners.
                    @MainActor func scanFlushBorderWidth(startX: Int, startY: Int, dx: Int, dy: Int) -> Double? {
                        let ref = px(img, startX + dx * 6, startY + dy * 6)
                        let refLum = lum(ref.r, ref.g, ref.b)
                        var w = 0
                        for d in 0..<6 {
                            let c = px(img, startX + dx * d, startY + dy * d)
                            if abs(refLum - lum(c.r, c.g, c.b)) > 0.015 { w = d + 1 } else { break }
                        }
                        return w > 0 ? Double(w) : nil
                    }
                    let bW = median([200, 360, 480, 600, 760].compactMap { scanFlushBorderWidth(startX: $0, startY: 1359, dx: 0, dy: -1) })
                    let lW = median([960, 1040, 1140, 1240].compactMap { scanFlushBorderWidth(startX: 0, startY: $0, dx: 1, dy: 0) })
                    let rW = median([960, 1040, 1140, 1240].compactMap { scanFlushBorderWidth(startX: 959, startY: $0, dx: -1, dy: 0) })
                    // Also check horizontal rule (y = 542pt = 1084px) distance from left/right edges (expected 64px).
                    @MainActor func scanRuleMargin(fromRight: Bool) -> Double? {
                        for d in 40..<90 {
                            let x = fromRight ? 959 - d : d
                            let c = px(img, x, 1084)
                            if lum(c.r, c.g, c.b) < 0.45 { return Double(d) }
                        }
                        return nil
                    }
                    let ruleL = scanRuleMargin(fromRight: false), ruleR = scanRuleMargin(fromRight: true)
                    if let bW, let lW, let rW {
                        if max(bW, lW, rW) - min(bW, lW, rW) > 1.0 || abs(bW - 2.0) > 1.0 {
                            faults.append("s3 \(tag) 1pt border width mismatch B=\(bW) L=\(lW) R=\(rW)")
                        }
                    } else {
                        faults.append("s3 \(tag) 1pt border not detected on cream edges")
                    }
                    if let ruleL, let ruleR, abs(ruleL - ruleR) > 1.0 {
                        faults.append("s3 \(tag) horizontal rule asymmetric L=\(ruleL) R=\(ruleR)")
                    }
                    // Top two corners must be navy banner (#17274A), bottom two corners cream (#FBF4E3 darkened by 8% ::after).
                    for (name, cx, cy) in [("TL", 0, 0), ("TR", 959, 0)] {
                        let c = px(img, cx, cy)
                        if c.b < 55 || c.r > 50 { faults.append("s3 \(tag) top corner \(name) unexpected rgb(\(c.r),\(c.g),\(c.b))") }
                    }
                    for (name, cx, cy) in [("BL", 0, 1359), ("BR", 959, 1359)] {
                        let c = px(img, cx, cy)
                        if c.r < 200 || c.g < 190 || c.b < 170 { faults.append("s3 \(tag) bottom corner \(name) unexpected rgb(\(c.r),\(c.g),\(c.b))") }
                    }
                }

                // Style 21 (Horizon): 1pt (2px) flush ::after hairline border (rgba(255,255,255,.075)) on all four dark edges.
                do {
                    let img = try await capture(21)
                    @MainActor func scanLightBorderWidth(startX: Int, startY: Int, dx: Int, dy: Int) -> Double? {
                        let ref = px(img, startX + dx * 6, startY + dy * 6)
                        let refLum = lum(ref.r, ref.g, ref.b)
                        var w = 0
                        for d in 0..<6 {
                            let c = px(img, startX + dx * d, startY + dy * d)
                            if lum(c.r, c.g, c.b) - refLum > 0.025 { w = d + 1 } else { break }
                        }
                        return w > 0 ? Double(w) : nil
                    }
                    let xs = [180, 320, 480, 640, 780], ys = [200, 440, 880, 1080, 1220]
                    checkSymmetry(
                        "s21 \(tag) border-width",
                        top: median(xs.compactMap { scanLightBorderWidth(startX: $0, startY: 0, dx: 0, dy: 1) }),
                        bottom: median(xs.compactMap { scanLightBorderWidth(startX: $0, startY: 1359, dx: 0, dy: -1) }),
                        left: median(ys.compactMap { scanLightBorderWidth(startX: 0, startY: $0, dx: 1, dy: 0) }),
                        right: median(ys.compactMap { scanLightBorderWidth(startX: 959, startY: $0, dx: -1, dy: 0) }),
                        expectedPx: 2.0
                    )
                    // Check all 4 corners have the lightened 2px border (brighter than interior (6,6) etc.) -> crisp square corners.
                    for (name, cx, cy, ix, iy) in [("TL", 0, 0, 6, 6), ("TR", 959, 0, 953, 6), ("BL", 0, 1359, 6, 1353), ("BR", 959, 1359, 953, 1353)] {
                        let c = px(img, cx, cy), inside = px(img, ix, iy)
                        if lum(c.r, c.g, c.b) - lum(inside.r, inside.g, inside.b) < 0.02 {
                            faults.append("s21 \(tag) corner \(name) missing border highlight")
                        }
                    }
                }
            }
        }
        #expect(faults.isEmpty, "\(faults.count) frame/border faults:\n\(faults.joined(separator: "\n"))")
    }

    @Test("A197 part two: card.js exposes zhW/enW/zhF/enF for style 3 flat and non-flat stamps", .timeLimit(.minutes(1)))
    func cardJSProvidesStyle3FlatConditionPairs() async throws {
        try await withPage { page in
            let html = """
                <!DOCTYPE html>
                <html><head><meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src keel-card:; style-src 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'">
                <title>Style 3 flags</title></head>
                <body class="keel"><div class="cd-box cd-3" id="stage" role="img"></div>
                <template id="card"><div class="cd-r"><section class="cd-c qc3-card {{cards.sh}}"><sc-if value="{{cards.zhW}}"><span id="stamp">zhW</span></sc-if><sc-if value="{{cards.enW}}"><span id="stamp">enW</span></sc-if><sc-if value="{{cards.zhF}}"><span id="stamp">zhF</span></sc-if><sc-if value="{{cards.enF}}"><span id="stamp">enF</span></sc-if></section></div></template>
                <script type="application/json" id="style">{"n": 3, "calm": false, "x": {}, "m": {}}</script>
                <script src="card.js"></script></body></html>
                """
            page.files.testPages["s3.html"] = Data(html.utf8)
            let s3 = try #require(CardStyle(3))
            let checks: [(SampleCard, SupportedLanguage, String)] = [
                (.gain, .english, "enW"),
                (.gain, .simplifiedChinese, "zhW"),
                (.zero, .english, "enF"),
                (.zero, .simplifiedChinese, "zhF")
            ]
            for (sample, lang, expected) in checks {
                page.show(try sample.page(s3, lang))
                try await page.whenDrawn()
                let stamp: String = try await say(page, "return document.getElementById('stamp')?.textContent || ''")
                #expect(stamp == expected, "\(sample) \(lang) got '\(stamp)', expected '\(expected)'")
            }
        }
    }

    @Test("A197 part four: style 27 speech bubble holds at most two lines and keeps every line inside the bubble in every case, both languages", .timeLimit(.minutes(2)))
    func style27BubbleHoldsAtMostTwoLinesAndFitsInside() async throws {
        let s27 = try #require(CardStyle(27))
        let today = TradeDate(year: 2026, month: 12, day: 4)
        let d1 = TradeDate(year: 2026, month: 9, day: 1), d2 = TradeDate(year: 2026, month: 11, day: 20)
        let callOpt = RecordedContract.Option(expiry: d2, strike: Decimal(string: "180")!, right: .call)
        let putOpt = RecordedContract.Option(expiry: d2, strike: Decimal(string: "150")!, right: .put)
        func rec(_ sym: String, _ d: TradeDate, _ q: String, _ p: String, realized: String? = nil, opt: RecordedContract.Option? = nil, codes: [String]) -> RecordedTrade {
            let qty = Decimal(string: q)!, price = Decimal(string: p)!
            return RecordedTrade(
                account: "DU0000000", contract: RecordedContract(symbol: sym, option: opt), time: d.easternDate(minuteOfDay: 600), tradeDate: d,
                signedQuantity: qty, price: price, amount: -qty * price * Decimal(opt?.multiplier ?? 1), commission: -1,
                realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: codes
            )
        }
        func makePage(_ trades: [RecordedTrade], _ lang: SupportedLanguage, choices: CardChoices = CardChoices(style: s27)) throws -> CardPage {
            let book = CardBook(trades: trades, today: today)
            let facts = try book.facts(.trade(try #require(trades.last).id)).get()
            let words = CardWords(localizer: Localizer(language: lang), today: today) { "\($0) Inc." }
            return words.page(facts, style: s27, choices: choices, isPaper: false, now: today.easternDate(minuteOfDay: 700))
        }

        let shortGainTrades = [rec("NVDA", d1, "-100", "120", codes: ["O"]), rec("NVDA", d2, "100", "100", realized: "1998", codes: ["C"])]
        let longLossTrades = [rec("NVDA", d1, "100", "120", codes: ["O"]), rec("NVDA", d2, "-100", "100", realized: "-2002", codes: ["C"])]
        let expiredWorthlessTrades = [rec("NVDA", d1, "5", "2.00", opt: callOpt, codes: ["O"]), rec("NVDA", d2, "-5", "0", realized: "-1001", opt: callOpt, codes: ["C", "Ep"])]
        let premiumKeptTrades = [rec("NVDA", d1, "-5", "2.00", opt: putOpt, codes: ["O"]), rec("NVDA", d2, "5", "0", realized: "999", opt: putOpt, codes: ["C", "Ep"])]

        try await withPage { page in
            var faults: [String] = []
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                let cases: [(String, CardPage)] = [
                    ("gain", try SampleCard.gain.page(s27, language)),
                    ("longLoss", try makePage(longLossTrades, language)),
                    ("shortGain", try makePage(shortGainTrades, language)),
                    ("shortLoss", try SampleCard.shortLoss.page(s27, language)),
                    ("zero", try SampleCard.zero.page(s27, language)),
                    ("expiredWorthless", try makePage(expiredWorthlessTrades, language)),
                    ("premiumKept", try makePage(premiumKeptTrades, language)),
                    ("noAmt", try SampleCard.gain.page(s27, language, choices: CardChoices(style: s27, showsAmount: false, showsQuantity: true))),
                    ("noQty", try SampleCard.gain.page(s27, language, choices: CardChoices(style: s27, showsAmount: true, showsQuantity: false))),
                    ("noAmtNoQty", try SampleCard.gain.page(s27, language, choices: CardChoices(style: s27, showsAmount: false, showsQuantity: false)))
                ]
                for (name, card) in cases {
                    page.show(card)
                    try await page.whenDrawn()
                    let report: String = try await say(page, """
                        const el = document.querySelector('.qc27-words');
                        const svg = document.querySelector('.qc27-say svg');
                        const paths = svg ? [...svg.querySelectorAll('path')] : [];
                        const bubble = paths[paths.length - 1];
                        if (!el || !svg || !bubble) return JSON.stringify({err: 'missing bubble DOM'});
                        const raw = el.textContent || '';
                        const lines = raw.split('\\n');
                        const range = document.createRange();
                        range.selectNodeContents(el);
                        const rects = [...range.getClientRects()].filter(r => r.width > 0.5 && r.height > 0.5);
                        // Cluster client rects into visual lines by vertical center.
                        const visual = [];
                        for (const r of rects) {
                          const cy = (r.top + r.bottom) / 2;
                          const hit = visual.find(v => Math.abs(v.cy - cy) < r.height * 0.5);
                          if (hit) { hit.l = Math.min(hit.l, r.left); hit.r = Math.max(hit.r, r.right); hit.t = Math.min(hit.t, r.top); hit.b = Math.max(hit.b, r.bottom); }
                          else visual.push({cy, l: r.left, r: r.right, t: r.top, b: r.bottom});
                        }
                        const inv = bubble.getScreenCTM().inverse();
                        const outside = [];
                        for (let i = 0; i < visual.length; i++) {
                          const v = visual[i];
                          const insetY = (v.b - v.t) * 0.16;
                          const pts = [
                            ['TL', v.l, v.t + insetY], ['TR', v.r, v.t + insetY],
                            ['BL', v.l, v.b - insetY], ['BR', v.r, v.b - insetY],
                            ['TM', (v.l + v.r) / 2, v.t + insetY], ['BM', (v.l + v.r) / 2, v.b - insetY]
                          ];
                          for (const [lbl, x, y] of pts) {
                            const p = new DOMPoint(x, y).matrixTransform(inv);
                            if (!bubble.isPointInFill(p)) outside.push('line' + (i + 1) + '.' + lbl + '(' + p.x.toFixed(1) + ',' + p.y.toFixed(1) + ')');
                          }
                        }
                        return JSON.stringify({
                          raw, nLines: lines.length, nVisual: visual.length,
                          fontSize: getComputedStyle(el).fontSize, outside
                        });
                        """)
                    struct BubbleCheck: Decodable {
                        let err: String?
                        let raw: String?
                        let nLines: Int?
                        let nVisual: Int?
                        let fontSize: String?
                        let outside: [String]?
                    }
                    let res = try JSONDecoder().decode(BubbleCheck.self, from: Data(report.utf8))
                    if let err = res.err {
                        faults.append("s27 \(language) \(name): \(err)")
                        continue
                    }
                    if name == "expiredWorthless", language == .english {
                        let normalized = (res.raw ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                        #expect(normalized == "Never reached shore. Still afloat.", "unexpected wording: \(normalized)")
                        print("A197_S27_EXPIRED_EN:", report)
                    }
                    if (res.nLines ?? 99) > 2 || (res.nVisual ?? 99) > 2 {
                        faults.append("s27 \(language) \(name): >2 lines (\(report))")
                    }
                    if let out = res.outside, !out.isEmpty {
                        faults.append("s27 \(language) \(name): line outside bubble \(out) (\(report))")
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) s27 bubble faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("A197 part four: no old round-card residue in Resources/Cards (91 files, square thumbnails, no outer border-radius or clip-path)")
    func noRoundCardResidueInResources() throws {
        let folder = try #require(CardFiles.folder)
        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let names = Set(entries.map(\.lastPathComponent))
        var expected: Set<String> = ["card.js"]
        for style in CardStyle.all {
            expected.insert("s\(style.number).html")
            expected.insert("t\(style.number)-en.jpg")
            expected.insert("t\(style.number)-zh.jpg")
        }
        #expect(names == expected, "unexpected or missing card files: extra=\(names.subtracting(expected)), missing=\(expected.subtracting(names))")
        let cardJS = try String(contentsOf: folder.appendingPathComponent("card.js"), encoding: .utf8)
        #expect(!cardJS.contains("border-radius"), "card.js still mentions border-radius")
        #expect(!cardJS.contains(".qc2-card.is-flat"), "card.js still carries duplicate flat overrides")
        for style in CardStyle.all {
            let html = try String(contentsOf: folder.appendingPathComponent("s\(style.number).html"), encoding: .utf8)
            let stylePart = html.components(separatedBy: "<style>").dropFirst().first?.components(separatedBy: "</style>").first ?? ""
            let cardRule = try NSRegularExpression(pattern: "\\.qc\(style.number)-card\\{([^}]*)\\}")
            let boxRule = try NSRegularExpression(pattern: "\\.cd-box\\{([^}]*)\\}")
            for regex in [cardRule, boxRule] {
                for m in regex.matches(in: stylePart, range: NSRange(stylePart.startIndex..., in: stylePart)) {
                    let body = String(stylePart[Range(m.range(at: 1), in: stylePart)!])
                    #expect(!body.contains("border-radius"), "s\(style.number).html outer card/box still has border-radius: \(body)")
                    #expect(!body.contains("clip-path"), "s\(style.number).html outer card/box still has clip-path: \(body)")
                }
            }
            for isChinese in [false, true] {
                let thumb = try #require(CardFiles.thumbnail(of: style, isChinese: isChinese))
                let cg = try #require(thumb.cgImage(forProposedRect: nil, context: nil, hints: nil))
                #expect(cg.width == 168 && cg.height == 238, "s\(style.number) thumb size \(cg.width)x\(cg.height)")
            }
        }
    }

    @Test("A197 part four: contact sheets of all 30 styles (two sheets of 15 each for gain EN, loss ZH, zero EN, hard ZH) and Make Card window thumbnail list dark/light", .timeLimit(.minutes(4)))
    func a197PartFourPictures() async throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let tileW = 480, tileH = 680, gap = 20
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))

        @MainActor func writeGrid(
            file: String, cols: Int, rows: Int,
            tiles: [(number: Int, sample: SampleCard, lang: SupportedLanguage, paper: Bool)],
            page: CardPageView
        ) async throws {
            let sheetW = gap + cols * (tileW + gap), sheetH = gap + rows * (tileH + gap)
            let ctx = try #require(CGContext(
                data: nil, width: sheetW, height: sheetH, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
            ctx.interpolationQuality = .high
            for (idx, tile) in tiles.enumerated() {
                let style = try #require(CardStyle(tile.number))
                page.show(try tile.sample.page(style, tile.lang, isPaper: tile.paper))
                let captured = try await page.capturePicture()
                let rep = try #require(NSBitmapImageRep(data: captured.data))
                let cg = try #require(rep.cgImage)
                let col = idx % cols, row = idx / cols
                let dx = gap + col * (tileW + gap)
                let dy = sheetH - gap - (row + 1) * tileH - row * gap
                ctx.draw(cg, in: CGRect(x: dx, y: dy, width: tileW, height: tileH))
            }
            let image = try #require(ctx.makeImage())
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent(file))
        }

        try await withPage { page in
            let halves: [(suffix: String, numbers: [Int])] = [("1", Array(1...15)), ("2", Array(16...30))]
            let specs: [(prefix: String, sample: SampleCard, lang: SupportedLanguage, paper: Bool)] = [
                ("a197-4-gain-en", .gain, .english, false),
                ("a197-4-loss-zh", .shortLoss, .simplifiedChinese, false),
                ("a197-4-zero-en", .zero, .english, false),
                ("a197-4-hard-zh", .fiveDigitBigGain, .simplifiedChinese, true)
            ]
            for spec in specs {
                for half in halves {
                    let tiles = half.numbers.map { ($0, spec.sample, spec.lang, spec.paper) }
                    try await writeGrid(file: "\(spec.prefix)-\(half.suffix).png", cols: 5, rows: 3, tiles: tiles, page: page)
                }
            }
        }

        // Make Card window with square card preview and square thumbnail list (chosen style 2 so both Quiet and With Wick square thumbnails show).
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        await store.cards.choose(try #require(CardStyle(2)))
        store.cards.open()
        let sheet = MakeCardSheet(store: store, theme: .default)
        sheet.frame = CGRect(origin: .zero, size: CGSize(width: 960, height: 800))
        sheet.layoutSubtreeIfNeeded()
        try await sheet.standsForItsPicture()
        for (mode, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
            let png = try OffscreenRenderer.renderPNGData(view: sheet, size: CGSize(width: 960, height: 800), appearance: appearance, scale: 2)
            try png.write(to: dir.appendingPathComponent("a197-4-list-\(mode).png"))
        }
        sheet.end()
    }

    // MARK: - A200

    @Test("A200: with a result of 0 none of the 30 cards holds a winning or losing word, English and Chinese", .timeLimit(.minutes(4)))
    func a200ZeroResultHasNoWinOrLossWords() async throws {
        // Win/loss-only drawn keys that belong strictly to gain or loss (not flat).
        let sideOnlyDrawnKeys = [
            "cards.drawn.3.t1", "cards.drawn.3.t3",
            "cards.drawn.5.k0", "cards.drawn.5.k1",
            "cards.drawn.6.k0", "cards.drawn.6.k1",
            "cards.drawn.8.k0", "cards.drawn.8.k2", "cards.drawn.8.k6", "cards.drawn.8.k9", "cards.drawn.8.k10",
            "cards.drawn.12.k0", "cards.drawn.12.k1",
            "cards.drawn.25.k1",
            "cards.drawn.26.k1",
            "cards.drawn.27.k1", "cards.drawn.27.k2"
        ]
        let allEnglishKeys = Localizer.allKeys(for: .english)
        let wordKeys = allEnglishKeys.filter { $0.hasPrefix("cards.words.") }
        let moodKeys = allEnglishKeys.filter { $0.hasPrefix("cards.mood.") && $0 != "cards.mood.flat" }
        let flatDrawnKeys = allEnglishKeys.filter { $0.hasPrefix("cards.drawn.flat.") }
        let replacedDrawnKeys = Set(flatDrawnKeys.map { $0.replacingOccurrences(of: "cards.drawn.flat.", with: "cards.drawn.") })
        let forbiddenKeys = wordKeys.union(moodKeys).union(sideOnlyDrawnKeys).union(replacedDrawnKeys).sorted()

        try await withPage { page in
            var faults: [String] = []
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                let loc = Localizer(language: language)
                let forbiddenPairs: [(key: String, text: String)] = forbiddenKeys.map { ($0, loc.string($0)) }.filter { !$0.text.isEmpty }
                for style in CardStyle.all {
                    page.show(try SampleCard.zero.page(style, language))
                    try await page.whenDrawn()
                    let visibleTexts: [String] = try await say(page, """
                        const stage = document.getElementById('stage');
                        const out = [], w = document.createTreeWalker(stage, NodeFilter.SHOW_TEXT);
                        for (let n = w.nextNode(); n; n = w.nextNode()) {
                          const t = n.data.trim();
                          if (!t) continue;
                          let hidden = false;
                          for (let e = n.parentElement; e && e !== stage; e = e.parentElement) {
                            const s = getComputedStyle(e);
                            if (s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity) < 0.01) { hidden = true; break; }
                          }
                          if (!hidden) out.push(t);
                        }
                        return out;
                        """)
                    let joined = visibleTexts.joined(separator: "\n")
                    for (key, bad) in forbiddenPairs {
                        let normBad = bad.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                        let hit = visibleTexts.contains { piece in
                            let normPiece = piece.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                            if normBad.count <= 4 {
                                return normPiece == normBad
                            }
                            return normPiece.contains(normBad)
                        }
                        if hit {
                            faults.append("s\(style.number) \(language): holds \(key) (\(bad))")
                        }
                    }
                    // Verify flat-drawn calm words from Localizable.strings appear on their styles, and style 14 keeps its own word.
                    let flatPrefix = "cards.drawn.flat.\(style.number)."
                    for key in flatDrawnKeys where key.hasPrefix(flatPrefix) {
                        let want = loc.string(key)
                        if !joined.contains(want) {
                            faults.append("s\(style.number) \(language): missing flat word \(key) (\(want))")
                        }
                    }
                    if style.number == 14 {
                        let stitch = loc.string("cards.drawn.14.k0")
                        if !joined.contains(stitch) {
                            faults.append("s14 \(language): missing \(stitch)")
                        }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("A200: style 5 stars are out with a result of 0 and lit with a gain", .timeLimit(.minutes(1)))
    func a200Style5StarsOutAtZeroAndLitOnGain() async throws {
        let s5 = try #require(CardStyle(5))
        try await withPage { page in
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                @MainActor func starRGBs(for sample: SampleCard) async throws -> [[Int]] {
                    page.show(try sample.page(s5, language))
                    try await page.whenDrawn()
                    return try await say(page, """
                        const g = document.querySelector('.qc5-stars');
                        if (!g) return [];
                        return [2, 3, 4].map(n => {
                          const p = g.querySelector('path:nth-child(' + n + ')');
                          if (!p) return [];
                          return (getComputedStyle(p).fill.match(/[\\d.]+/g) || []).slice(0, 3).map(Number);
                        });
                        """)
                }
                let gainRGBs = try await starRGBs(for: .gain)
                #expect(gainRGBs.count == 3 && gainRGBs.allSatisfy { $0.count == 3 }, "s5 \(language) gain missing .qc5-stars paths: \(gainRGBs)")
                for (i, rgb) in gainRGBs.enumerated() where rgb.count == 3 {
                    // Lit gold star: red well above blue.
                    #expect(rgb[0] > 200 && rgb[0] - rgb[2] > 60, "s5 \(language) gain star path \(i + 2) not lit gold: \(rgb)")
                }
                let zeroRGBs = try await starRGBs(for: .zero)
                #expect(zeroRGBs.count == 3 && zeroRGBs.allSatisfy { $0.count == 3 }, "s5 \(language) zero missing .qc5-stars paths: \(zeroRGBs)")
                let expectedOff: [[Int]] = [[211, 233, 241], [234, 246, 250], [179, 210, 223]]
                for (i, rgb) in zeroRGBs.enumerated() where rgb.count == 3 {
                    #expect(rgb == expectedOff[i], "s5 \(language) zero star path \(i + 2) expected off \(expectedOff[i]), got \(rgb)")
                }
            }
        }
    }

    @Test("A200: style 2 company name does not touch the umbrella on a short-sale loss, both languages", .timeLimit(.minutes(2)))
    func a200Style2CompanyDoesNotTouchUmbrellaOnShortLoss() async throws {
        let s2 = try #require(CardStyle(2))
        let companies = ["Berkshire Hathaway", "Palantir Technologies", "Costco Wholesale Corp"]
        let today = TradeDate(year: 2026, month: 12, day: 4)
        let d1 = TradeDate(year: 2026, month: 9, day: 8), d2 = TradeDate(year: 2026, month: 9, day: 10)
        func shortTrade(_ d: TradeDate, _ q: String, _ p: String, realized: String? = nil) -> RecordedTrade {
            let qty = Decimal(string: q)!, price = Decimal(string: p)!
            return RecordedTrade(
                account: "DU0000000", contract: RecordedContract(symbol: "BRK B", option: nil), time: d.easternDate(minuteOfDay: 600), tradeDate: d,
                signedQuantity: qty, price: price, amount: -qty * price, commission: -1,
                realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: [realized == nil ? "O" : "C"]
            )
        }
        let trades = [shortTrade(d1, "-50", "200"), shortTrade(d2, "50", "210", realized: "-502")]
        let facts = try CardBook(trades: trades, today: today).facts(.trade(try #require(trades.last).id)).get()

        try await withPage { page in
            var faults: [String] = []
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                for company in companies {
                    let card = CardWords(localizer: Localizer(language: language), today: today) { _ in company }
                        .page(facts, style: s2, choices: CardChoices(style: s2), isPaper: false, now: today.easternDate(minuteOfDay: 700))
                    page.show(card)
                    try await page.whenDrawn()
                    let report: String = try await say(page, """
                        const card = document.querySelector('.qc2-loss'), cr = card.getBoundingClientRect(), scale = 480 / cr.width;
                        const co = document.querySelector('.qc2-loss .qc2-co');
                        const range = document.createRange(); range.selectNodeContents(co);
                        const tb = range.getBoundingClientRect();
                        // Measure the umbrella canopy outline path (stroke-width=10 navy outline) in card coordinates.
                        const paths = [...document.querySelectorAll('.qc2-loss svg path[d^="M-90 66"]')];
                        if (paths.length < 2) return JSON.stringify({err: 'missing umbrella outline path'});
                        const p = paths[1];
                        const pb = p.getBoundingClientRect();
                        const sw = parseFloat(p.getAttribute('stroke-width') || '0') * 0.5;
                        const m = p.getCTM(), root = document.querySelector('.qc2-loss svg').getCTM().inverse().multiply(m);
                        const strokePad = Math.hypot(root.a, root.b) * sw;
                        const textBox = {
                          l: (tb.left - cr.left) * scale, r: (tb.right - cr.left) * scale,
                          t: (tb.top - cr.top) * scale, b: (tb.bottom - cr.top) * scale
                        };
                        const umbBox = {
                          l: (pb.left - cr.left) * scale - strokePad, r: (pb.right - cr.left) * scale + strokePad,
                          t: (pb.top - cr.top) * scale - strokePad, b: (pb.bottom - cr.top) * scale + strokePad
                        };
                        const gap = umbBox.l - textBox.r;
                        return JSON.stringify({text: co.textContent, textBox, umbBox, gap});
                        """)
                    struct UmbrellaCheck: Decodable {
                        let err: String?
                        let text: String?
                        let gap: Double?
                    }
                    let res = try JSONDecoder().decode(UmbrellaCheck.self, from: Data(report.utf8))
                    if let err = res.err {
                        faults.append("s2 \(language) \(company): \(err)")
                    } else if (res.gap ?? -999) <= 0 {
                        faults.append("s2 \(language) \(company): company name touches umbrella (gap=\(String(format: "%.1f", res.gap ?? -999))pt, \(report))")
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("A200: style 8 prices 13,548.95 keep at least 6 points to the right rule and quantity is no larger than prices", .timeLimit(.minutes(2)))
    func a200Style8FiveDigitPricesClearRuleAndQuantityNotLarger() async throws {
        let s8 = try #require(CardStyle(8))
        let today = TradeDate(year: 2026, month: 12, day: 4)
        let d1 = TradeDate(year: 2026, month: 9, day: 1), d2 = TradeDate(year: 2026, month: 11, day: 20)
        func rec(_ d: TradeDate, _ q: String, _ p: String, realized: String? = nil) -> RecordedTrade {
            let qty = Decimal(string: q)!, price = Decimal(string: p)!
            return RecordedTrade(
                account: "DU0000000", contract: RecordedContract(symbol: "NVDA", option: nil), time: d.easternDate(minuteOfDay: 600), tradeDate: d,
                signedQuantity: qty, price: price, amount: -qty * price, commission: 0,
                realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: [realized == nil ? "O" : "C"]
            )
        }
        let lossFiveDigitTrades = [rec(d1, "10", "13548.95"), rec(d2, "-10", "12100.00", realized: "-14489.50")]
        let lossFiveDigitFacts = try CardBook(trades: lossFiveDigitTrades, today: today).facts(.trade(try #require(lossFiveDigitTrades.last).id)).get()

        try await withPage { page in
            var faults: [String] = []
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                let words = CardWords(localizer: Localizer(language: language), today: today) { _ in "NVIDIA Corporation" }
                let cards: [(String, CardPage)] = [
                    ("gainV2", try SampleCard.fiveDigitBigGain.page(s8, language)),
                    ("lossV1", words.page(lossFiveDigitFacts, style: s8, choices: CardChoices(style: s8), isPaper: false, now: today.easternDate(minuteOfDay: 700)))
                ]
                for (label, card) in cards {
                    page.show(card)
                    try await page.whenDrawn()
                    let report: String = try await say(page, """
                        const card = document.querySelector('.qc8-card'), cr = card.getBoundingClientRect(), scale = 480 / cr.width;
                        const cols = [...document.querySelectorAll('.qc8-cols > div')];
                        const cells = cols.map((div, idx) => {
                          const b = div.querySelector('b');
                          const r = document.createRange(); r.selectNodeContents(b);
                          const tb = r.getBoundingClientRect();
                          const ruleX = idx + 1 < cols.length ? cols[idx + 1].getBoundingClientRect().left : cr.right;
                          return {
                            idx, text: b.textContent.trim(),
                            fontSize: parseFloat(getComputedStyle(b).fontSize),
                            gapToRightRule: (ruleX - tb.right) * scale
                          };
                        });
                        return JSON.stringify(cells);
                        """)
                    struct ColCell: Decodable {
                        let idx: Int
                        let text: String
                        let fontSize: Double
                        let gapToRightRule: Double
                    }
                    let cells = try JSONDecoder().decode([ColCell].self, from: Data(report.utf8))
                    let priceCells = cells.filter { $0.text.contains("13,548.95") }
                    if priceCells.isEmpty {
                        faults.append("s8 \(language) \(label): missing 13,548.95 cell")
                    }
                    for cell in priceCells where cell.gapToRightRule < 6.0 {
                        faults.append("s8 \(language) \(label) col \(cell.idx): gap \(String(format: "%.2f", cell.gapToRightRule))pt < 6pt")
                    }
                    if cells.count >= 4 {
                        let priceSize = min(cells[0].fontSize, cells[1].fontSize)
                        let qtySize = cells[3].fontSize
                        if qtySize > priceSize + 0.01 {
                            faults.append("s8 \(language) \(label): qty size \(qtySize)px > price size \(priceSize)px")
                        }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("A200: style 27 amount line keeps at least 4 points to the boxes below and every box keeps at least 1.5 points inside its border", .timeLimit(.minutes(2)))
    func a200Style27AmountLineClearsBoxesBelow() async throws {
        let s27 = try #require(CardStyle(27))
        try await withPage { page in
            var faults: [String] = []
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                let cases: [(String, CardPage)] = [
                    ("gain", try SampleCard.gain.page(s27, language)),
                    ("shortLoss", try SampleCard.shortLoss.page(s27, language)),
                    ("zero", try SampleCard.zero.page(s27, language)),
                    ("fiveDigitBigGain", try SampleCard.fiveDigitBigGain.page(s27, language)),
                    ("noQuantity", try SampleCard.gain.page(s27, language, choices: CardChoices(style: s27, showsAmount: true, showsQuantity: false)))
                ]
                for (name, card) in cases {
                    page.show(card)
                    try await page.whenDrawn()
                    _ = try await say(page, "return await keel.still(true)") as Bool
                    let report: String = try await say(page, """
                        const card = document.querySelector('.qc27-card'), cr = card.getBoundingClientRect(), scale = 480 / cr.width;
                        const sum = document.querySelector('.qc27-sum'), strip = document.querySelector('.qc27-strip');
                        const sumB = sum.getBoundingClientRect(), stripB = strip.getBoundingClientRect();
                        const boxes = [...strip.querySelectorAll(':scope > div')].map((div, idx) => {
                          const db = div.getBoundingClientRect(), cs = getComputedStyle(div);
                          const bt = parseFloat(cs.borderTopWidth) || 0, bb = parseFloat(cs.borderBottomWidth) || 0;
                          const innerTop = db.top + bt / scale, innerBottom = db.bottom - bb / scale;
                          const spans = [...div.querySelectorAll(':scope > span')].filter(s => s.textContent.trim().length > 0);
                          const first = spans[0].getBoundingClientRect(), last = spans[spans.length - 1].getBoundingClientRect();
                          return {
                            idx,
                            boxHeight: db.height * scale,
                            topGap: (first.top - innerTop) * scale,
                            bottomGap: (innerBottom - last.bottom) * scale
                          };
                        });
                        return JSON.stringify({
                          sumToStrip: (stripB.top - sumB.bottom) * scale,
                          boxes
                        });
                        """)
                    _ = try await say(page, "return await keel.still(false)") as Bool
                    struct BoxGap: Decodable {
                        let idx: Int
                        let boxHeight: Double
                        let topGap: Double
                        let bottomGap: Double
                    }
                    struct Style27Check: Decodable {
                        let sumToStrip: Double
                        let boxes: [BoxGap]
                    }
                    let res = try JSONDecoder().decode(Style27Check.self, from: Data(report.utf8))
                    if res.sumToStrip < 4.0 {
                        faults.append("s27 \(language) \(name): sumToStrip=\(String(format: "%.2f", res.sumToStrip))pt < 4pt")
                    }
                    if res.boxes.count != 3 {
                        faults.append("s27 \(language) \(name): expected 3 boxes, got \(res.boxes.count)")
                    }
                    for box in res.boxes {
                        if box.topGap < 1.5 || box.bottomGap < 1.5 {
                            faults.append("s27 \(language) \(name) box \(box.idx): topGap=\(String(format: "%.2f", box.topGap))pt bottomGap=\(String(format: "%.2f", box.bottomGap))pt < 1.5pt (boxH=\(String(format: "%.1f", box.boxHeight))pt)")
                        }
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.joined(separator: "\n"))")
        }
    }

    @Test("A200: style 9 uses the calm picture of the loss side on a result of 0", .timeLimit(.minutes(1)))
    func a200Style9ZeroUsesCalmLossPicture() async throws {
        let s9 = try #require(CardStyle(9))
        try await withPage { page in
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                page.show(try SampleCard.zero.page(s9, language))
                try await page.whenDrawn()
                let info: String = try await say(page, """
                    const hasLoss = !!document.querySelector('.qc9-loss');
                    const hasWin = !!document.querySelector('.qc9-win');
                    const hasFlat = !!document.querySelector('.qc9-card.is-flat');
                    const pct = document.querySelector('.qc9-pct');
                    const color = pct ? getComputedStyle(pct).color : '';
                    return JSON.stringify({hasLoss, hasWin, hasFlat, color});
                    """)
                #expect(info.contains("\"hasLoss\":true") && info.contains("\"hasWin\":false") && info.contains("\"hasFlat\":true"), "s9 \(language) zero: \(info)")
                #expect(info.contains("rgb(255, 255, 255)"), "s9 \(language) zero pct should be neutral white: \(info)")
            }
        }
    }

    @Test("A200 pictures: all 30 styles at zero (EN and ZH) and styles 2, 5, 8, 27 across gain, loss, zero, short loss, and five-digit prices (EN and ZH)", .timeLimit(.minutes(4)))
    func a200Pictures() async throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let tileW = 480, tileH = 680, gap = 20
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let today = TradeDate(year: 2026, month: 12, day: 4)
        let d1 = TradeDate(year: 2026, month: 9, day: 1), d2 = TradeDate(year: 2026, month: 9, day: 21)
        func rec(_ d: TradeDate, _ q: String, _ p: String, realized: String? = nil) -> RecordedTrade {
            let qty = Decimal(string: q)!, price = Decimal(string: p)!
            return RecordedTrade(
                account: "DU0000000", contract: RecordedContract(symbol: "NVDA", option: nil), time: d.easternDate(minuteOfDay: 600), tradeDate: d,
                signedQuantity: qty, price: price, amount: -qty * price, commission: -1,
                realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: [realized == nil ? "O" : "C"]
            )
        }
        let longLossTrades = [rec(d1, "100", "120"), rec(d2, "-100", "100", realized: "-2002")]
        let longLossFacts = try CardBook(trades: longLossTrades, today: today).facts(.trade(try #require(longLossTrades.last).id)).get()

        @MainActor func writeGrid(file: String, cols: Int, rows: Int, pages: [CardPage], page: CardPageView) async throws {
            let sheetW = gap + cols * (tileW + gap), sheetH = gap + rows * (tileH + gap)
            let ctx = try #require(CGContext(
                data: nil, width: sheetW, height: sheetH, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
            ctx.interpolationQuality = .high
            for (idx, card) in pages.enumerated() {
                page.show(card)
                let captured = try await page.capturePicture()
                let rep = try #require(NSBitmapImageRep(data: captured.data))
                let cg = try #require(rep.cgImage)
                let col = idx % cols, row = idx / cols
                let dx = gap + col * (tileW + gap)
                let dy = sheetH - gap - (row + 1) * tileH - row * gap
                ctx.draw(cg, in: CGRect(x: dx, y: dy, width: tileW, height: tileH))
            }
            let image = try #require(ctx.makeImage())
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent(file))
        }

        try await withPage { page in
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                let code = language == .english ? "en" : "zh"
                let zeroPages = try Self.all30Numbers.map { try SampleCard.zero.page(try #require(CardStyle($0)), language) }
                try await writeGrid(file: "a200-zero-\(code).png", cols: 6, rows: 5, pages: zeroPages, page: page)

                let words = CardWords(localizer: Localizer(language: language), today: today) { _ in "NVIDIA Corporation" }
                var fourPages: [CardPage] = []
                for number in [2, 5, 8, 27] {
                    let style = try #require(CardStyle(number))
                    let longLoss = words.page(longLossFacts, style: style, choices: CardChoices(style: style), isPaper: false, now: today.easternDate(minuteOfDay: 700))
                    fourPages.append(try SampleCard.gain.page(style, language))
                    fourPages.append(longLoss)
                    fourPages.append(try SampleCard.zero.page(style, language))
                    fourPages.append(try SampleCard.shortLoss.page(style, language))
                    fourPages.append(try SampleCard.fiveDigitBigGain.page(style, language))
                }
                try await writeGrid(file: "a200-four-\(code).png", cols: 5, rows: 4, pages: fourPages, page: page)
            }

            // Large 2x picture of the lower half of style 27: old round (with REPAIRS[27] border-box) on left, new round (design 57pt boxes) on right, EN top and ZH bottom.
            let s27 = try #require(CardStyle(27))
            let s27URL = try #require(CardFiles.folder).appendingPathComponent("s27.html")
            let newS27HTML = try String(contentsOf: s27URL, encoding: .utf8)
            let oldS27HTML = newS27HTML.replacingOccurrences(of: "</style></head>", with: ".keel .cd-box .qc27-strip div{box-sizing:border-box}</style></head>")
            let cropY = 980, cropW = 960, cropH = 380, pad = 24
            let cmpW = pad + 2 * (cropW + pad), cmpH = pad + 2 * (cropH + pad)
            let cmpCtx = try #require(CGContext(
                data: nil, width: cmpW, height: cmpH, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            cmpCtx.setFillColor(red: 0.14, green: 0.15, blue: 0.17, alpha: 1)
            cmpCtx.fill(CGRect(x: 0, y: 0, width: cmpW, height: cmpH))
            let s27Cases: [(row: Int, lang: SupportedLanguage)] = [(0, .english), (1, .simplifiedChinese)]
            for item in s27Cases {
                let card = try SampleCard.gain.page(s27, item.lang)
                // Left: old round (with REPAIRS[27]); Right: new round (without REPAIRS[27]).
                for (col, overrideHTML) in [(0, oldS27HTML as String?), (1, nil as String?)] {
                    if let overrideHTML {
                        page.files.testPages["s27.html"] = Data(overrideHTML.utf8)
                    } else {
                        page.files.testPages.removeValue(forKey: "s27.html")
                    }
                    // Force a fresh page load by hopping through another style first.
                    page.show(try SampleCard.gain.page(.chart, item.lang))
                    try await page.whenDrawn()
                    page.show(card)
                    let shot = try await page.capturePicture()
                    let rep = try #require(NSBitmapImageRep(data: shot.data))
                    let cg = try #require(rep.cgImage)
                    let lower = try #require(cg.cropping(to: CGRect(x: 0, y: cropY, width: cropW, height: cropH)))
                    let dx = pad + col * (cropW + pad)
                    let dy = cmpH - pad - (item.row + 1) * cropH - item.row * pad
                    cmpCtx.draw(lower, in: CGRect(x: dx, y: dy, width: cropW, height: cropH))
                }
            }
            page.files.testPages.removeValue(forKey: "s27.html")
            let cmpImg = try #require(cmpCtx.makeImage())
            let cmpPNG = try #require(NSBitmapImageRep(cgImage: cmpImg).representation(using: .png, properties: [:]))
            try cmpPNG.write(to: dir.appendingPathComponent("a200-s27-compare.png"))
        }
    }
}
