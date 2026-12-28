import AppKit
import KeelDomain
import Testing
@testable import KeelUI

/// The chosen piece of a control is written in semibold and nothing moves for it; the tag of a draft keeps the word that says its side
/// (`PLAN.md` A209).
@Suite("Chosen piece in semibold, and the first word of a draft's tag")
@MainActor
struct ChosenPieceAndDraftTagA209Tests {
    private func drawn(_ view: NSView) -> [String: DrawnText] {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let sheet = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: sheet) }
        return Dictionary(DrawnTextRecorder.stop().map { ($0.text, $0) }, uniquingKeysWith: { one, _ in one })
    }

    @Test("Tabs: the chosen one and its number are semibold, every tab keeps the room for it, and no other word moves", arguments: [true, false])
    func tabs(equalWidths: Bool) throws {
        let words = [("Positions", "8"), ("Orders", "4"), ("Filled", "11"), ("\u{5DF2}\u{53D6}\u{6D88}", "2")]
        let bar = KeelTabBar(
            tabs: words.map { KeelTabItem(id: $0.0, title: $0.0, countText: $0.1) }, selectedTabId: words[0].0, equalWidths: equalWidths
        )
        let size = bar.intrinsicContentSize
        bar.frame = CGRect(origin: .zero, size: size)
        let frames = bar.tabFrames()
        func width(_ word: String, _ weight: NSFont.Weight, count: Bool) -> CGFloat {
            let points = count ? KeelTypography.font(.subheadline).pointSize : KeelControlSize.largeCapsule.fontSize
            return ceil(KeelTypography.measureSingleLine(word, font: KeelTypography.systemFont(ofSize: points, weight: weight)).width)
        }
        var places: [String: Set<CGFloat>] = [:]
        for (chosen, _) in words {
            bar.selectedTabId = chosen
            #expect(bar.intrinsicContentSize == size)
            #expect(bar.tabFrames() == frames)
            let texts = drawn(bar)
            for (index, (title, count)) in words.enumerated() {
                let isChosen = title == chosen
                let name = try #require(texts[title]), number = try #require(texts[count])
                #expect(ceil(name.neededSize.width) == width(title, isChosen ? .semibold : .regular, count: false), "\(title) of \(chosen)")
                #expect(ceil(number.neededSize.width) == width(count, isChosen ? .semibold : .regular, count: true), "\(count) of \(chosen)")
                #expect(name.frame.minX >= frames[index].minX + 9.5 && number.frame.minX + number.neededSize.width <= frames[index].maxX - 9.5, "\(title)")
                if !isChosen { places[title, default: []].insert(name.frame.minX) }
            }
        }
        #expect(places.values.allSatisfy { $0.count == 1 }, "\(places)")
    }

    @Test("A draft's tag in a chart that gets narrower: the side is its first word to the end, in both languages")
    func narrowTags() throws {
        let start = Date(timeIntervalSince1970: 1_764_000_000)
        let bars = (0..<60).map { index in
            let price = 180 + Double(index % 9)
            return Bar(timestamp: start.addingTimeInterval(Double(index) * 300), open: price, high: price + 1, low: price - 1, close: price + 0.5, volume: 1000)
        }
        let labels = [
            ("Buy", "Buy limit on close 184.36 \u{00B7} 100"), ("Sell", "Sell trailing stop 1,184.36 \u{00B7} 2.00 behind"), ("Buy", "Buy cap 184.36"),
            ("\u{4E70}\u{5165}", "\u{4E70}\u{5165}\u{89E6}\u{4EF7} 184.36 \u{00B7} 100"), ("\u{5356}\u{51FA}", "\u{5356}\u{51FA}\u{9650}\u{4EF7} 184.36")
        ]
        for (word, label) in labels {
            for price in [184.36, 400] {
                var lengths: [Int] = []
                for width in stride(from: 420.0, through: 90, by: -10) {
                    let line = ChartTaggedLine(id: "d", price: price, label: label, leadingWord: word, tone: .draftEntry, includeInAutoScale: false)
                    let canvas = ChartCanvasView(model: ChartCanvasModel(bars: bars, lines: [line]), style: .order, theme: .default)
                    canvas.frame = CGRect(x: 0, y: 0, width: width, height: 200)
                    canvas.layoutSubtreeIfNeeded()
                    let tag = try #require(canvas.placedTags.first { $0.lineId == "d" }, "\(width)")
                    let text = tag.text.replacing(#/^[\u2191\u2193] /#, with: "")
                    #expect(text.hasPrefix(word), "\(width): \(tag.text) of \(label)")
                    lengths.append(text.count)
                }
                #expect(lengths.first == label.count)
                #expect(lengths == lengths.sorted(by: >), "\(lengths)")
            }
        }
    }
}
