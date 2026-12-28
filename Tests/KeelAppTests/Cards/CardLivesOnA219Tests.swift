import AppKit
import KeelTestSupport
import Testing
import WebKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// The owner, 2026-12-28: the animation of a card jerks, as if it began anew with every price. A card about today or about a position gets
/// new figures every second, and each time the whole card was taken out of the page and put in again.
@Suite("A219: a card that lives goes on moving when its figures change", .serialized)
@MainActor
struct CardLivesOnA219Tests {
    private func withPages(_ body: @MainActor (CardPageView, CardPageView) async throws -> Void) async throws {
        var windows: [NSWindow] = [], pages: [CardPageView] = []
        for _ in 0..<2 {
            let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 498, height: 740), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let page = CardPageView(log: KeelLog(sink: nil))
            page.ground = KeelTheme.default.sunk
            window.contentView = page
            page.layoutSubtreeIfNeeded()
            windows.append(window)
            pages.append(page)
        }
        defer {
            pages.forEach { $0.end() }
            for window in windows {
                window.contentView = nil
                window.close()
            }
        }
        try await body(pages[0], pages[1])
    }

    private func say<T>(_ page: CardPageView, _ script: String) async throws -> T {
        try #require(try await page.web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? T)
    }

    /// The same card at the next prices: other figures, much longer ones, other candles, one candle more, no amount, the first ones again.
    private func course(_ first: CardPage) -> [CardPage] {
        func at(_ percent: Double, _ amount: String, _ price: String, last: Double, bars: Int) -> CardPage {
            var page = first
            let sign = first.card.num[0]
            if page.card.pct != nil {
                page.card.pct = sign == "+" ? percent : -percent
                page.card.num = [sign, "\(percent)%"]
                if !page.card.amtText.isEmpty { page.card.amtText = sign + amount }
            } else {
                page.card.num = [sign, amount]
            }
            page.card.v2 = price
            if var path = page.card.path, page.card.prices {
                path.b = last
                path.bars = (0..<bars).map { bar in
                    let open = path.a + (last - path.a) * Double(bar) / Double(bars), close = path.a + (last - path.a) * Double(bar + 1) / Double(bars)
                    return [open, max(open, close) + 1, min(open, close) - 1, close]
                }
                page.card.path = path
            }
            return page
        }
        let from = first.card.path?.a ?? 100, way = (first.card.path?.b ?? 120) - from
        var bare = at(20.4, "2,041.00", "120.41", last: from + way * 1.02, bars: 12)
        bare.options.amt = false
        bare.card.amtText = ""
        return [
            at(20.1, "2,010.00", "120.10", last: from + way * 1.01, bars: 12),
            at(20.2, "2,021.55", "120.22", last: from + way * 1.015, bars: 12),
            at(1_120.3, "1,234,567.89", "12,120.35", last: from + way * 1.4, bars: 13),
            bare,
            at(20.1, "2,010.00", "120.10", last: from + way * 1.01, bars: 12)
        ]
    }

    /// The card as it stands, in an order of its own: a declaration that was written again stands at another place.
    private static let written = """
        const seen = n => n.nodeType === 3 ? n.data : n.nodeType !== 1 ? '' : '<' + n.localName + [...n.attributes].map(a => {
          if (a.name === 'class') return ['class', [...n.classList].sort().join(' ')];
          if (a.name === 'style') return ['style', a.value.replace(/data:[^)"]+/g, m => m.length).split(';').map(s => s.trim()).filter(s => s && !/^--h[xyud]:/.test(s)).sort().join(';')];
          return [a.name, a.value.length > 400 ? a.value.length + a.value.slice(-40) : a.value];
        }).filter(a => a[1]).map(a => ' ' + a.join('=')).sort().join('') + '>' + [...n.childNodes].map(seen).join('') + '</' + n.localName + '>\\n';
        return [...document.getElementById('stage').childNodes].map(seen).join('');
        """

    @Test("With new figures every style is the card that is drawn from nothing", .timeLimit(.minutes(4)), arguments: [1...10, 11...20, 21...30])
    func sameCard(numbers: ClosedRange<Int>) async throws {
        try await withPages { page, other in
            var faults: [String] = []
            for style in CardStyle.all where numbers.contains(style.number) {
                for sample in [SampleCard.gain, .shortLoss, .live] {
                    for (step, card) in course(try sample.page(style, .english)).enumerated() {
                        page.show(card)
                        try await page.whenDrawn()
                        // In the other language in between: that one is another card, and this one is drawn from nothing.
                        other.show(try sample.page(style, .simplifiedChinese))
                        try await other.whenDrawn()
                        other.show(card)
                        try await other.whenDrawn()
                        let here: String = try await say(page, Self.written), there: String = try await say(other, Self.written)
                        guard here != there else { continue }
                        let pair = zip(here.split(separator: "\n"), there.split(separator: "\n")).first { $0 != $1 }
                        faults.append("\(style.number) \(sample) \(step): \(pair.map { "\($0.prefix(300)) | \($1.prefix(300))" } ?? "longer")")
                    }
                }
            }
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.prefix(20).joined(separator: "\n"))")
        }
    }

    @Test("No small animation begins anew with a price, and no drawing is put in again", .timeLimit(.minutes(4)))
    func goesOn() async throws {
        try await withPages { page, _ in
            var faults: [String] = [], moving = 0
            for style in CardStyle.all {
                for sample in [SampleCard.gain, .shortLoss, .live] {
                    let cards = course(try sample.page(style, .english))
                    page.show(cards[0])
                    try await page.whenDrawn()
                    let count: Int = try await say(page, """
                        const all = document.getAnimations().filter(a => a.animationName); all.forEach(a => {a.currentTime = 5000;});
                        window.before = {all, scenes: [...document.querySelectorAll('#stage svg:not(.hold-edge), #stage image')]}; return all.length;
                        """)
                    moving += count
                    for (step, card) in cards.enumerated().dropFirst() {
                        page.show(card)
                        try await page.whenDrawn()
                        // Only the figures differ: every animation is the one that ran, on the element it ran on. Later steps may draw parts anew.
                        let fault: String = try await say(page, """
                            const now = document.getAnimations().filter(a => a.animationName), out = [];
                            if (now.some(a => a.currentTime < 5000)) out.push('begins anew: ' + now.filter(a => a.currentTime < 5000).map(a => a.animationName).join(' '));
                            if (\(step) === 1 && window.before.all.some(a => !now.includes(a))) out.push('another animation');
                            if (\(step) === 1 && window.before.scenes.some(e => !e.isConnected)) out.push('a drawing was put in again');
                            return out.join(', ');
                            """)
                        if !fault.isEmpty { faults.append("\(style.number) \(sample) \(step): \(fault)") }
                    }
                }
            }
            #expect(moving > 60, "\(moving) animations")
            #expect(faults.isEmpty, "\(faults.count) faults:\n\(faults.prefix(30).joined(separator: "\n"))")
        }
    }

    @Test("A card that is held under the pointer stays held when a part of it is drawn anew", .timeLimit(.minutes(2)))
    func staysHeld() async throws {
        try await withPages { page, _ in
            var faults: [String] = []
            for style in CardStyle.all {
                let cards = course(try SampleCard.gain.page(style, .english))
                page.show(cards[0])
                try await page.whenDrawn()
                let held = "return [...document.querySelectorAll('#stage .hold-wrap')].map(e => ['--hx', '--hy', '--hu'].map(k => e.style.getPropertyValue(k)).join(' ')).join()"
                let _: Bool = try await say(page, "keel.sleep(false); return await keel.tilt(.5, -.4)")
                let before: String = try await say(page, held)
                for card in cards.dropFirst() {
                    page.show(card)
                    try await page.whenDrawn()
                }
                let after: String = try await say(page, held)
                if before != after || !before.contains("0.5") { faults.append("\(style.number): \(before) | \(after)") }
            }
            #expect(faults.isEmpty, "\(faults.joined(separator: "\n"))")
        }
    }
}
