// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

@Suite("A158 UI — Segmented control weights (3) and plot line tag shortening (5)", .serialized)
@MainActor
struct WhatTheSizesLeftA158UITests {
    private func recordDrawnTexts(in view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop()
    }

    // MARK: - Item 3: KeelSegmentedControl chosen weight 600 vs others 400, reserved for 600

    @Test("KeelSegmentedControl draws chosen piece in 600 and others in 400 on every size and style, reserving 600 width")
    func segmentedControlWeightsAndReservedWidths() throws {
        let items: [KeelSegmentItem] = [
            KeelSegmentItem(id: "first", title: "Connection"),
            KeelSegmentItem(id: "second", title: "Shares"),
            KeelSegmentItem(id: "third", title: "Extended")
        ]
        for style in [KeelSegmentedControl.VisualStyle.content, .toolbarGlass] {
            for size in KeelControlSize.allCases {
                let seg = KeelSegmentedControl(
                    segments: items,
                    selectedId: "first",
                    visualStyle: style,
                    size: size,
                    fitsTitles: true
                )
                let intrinsic = seg.intrinsicContentSize
                seg.frame = CGRect(origin: .zero, size: intrinsic)
                seg.layoutSubtreeIfNeeded()

                let rectsBefore = seg.pieceRects()
                #expect(rectsBefore.count == 3)

                let fontSize = size.fontSize
                let regularFont = KeelTypography.systemFont(ofSize: fontSize, weight: .regular)
                let semiboldFont = KeelTypography.systemFont(ofSize: fontSize, weight: .semibold)

                let drawnFirst = recordDrawnTexts(in: seg)
                let firstEntry = try #require(drawnFirst.first { $0.text == "Connection" })
                let secondEntry = try #require(drawnFirst.first { $0.text == "Shares" })
                let thirdEntry = try #require(drawnFirst.first { $0.text == "Extended" })

                let firstSemi = KeelTypography.measureSingleLine("Connection", font: semiboldFont).width
                let firstReg = KeelTypography.measureSingleLine("Connection", font: regularFont).width
                let thirdSemi = KeelTypography.measureSingleLine("Extended", font: semiboldFont).width
                let thirdReg = KeelTypography.measureSingleLine("Extended", font: regularFont).width

                // Chosen ("Connection") must match weight 600; unselected ("Extended") must match weight 400.
                #expect(
                    abs(firstEntry.neededSize.width - firstSemi) < abs(firstEntry.neededSize.width - firstReg),
                    "\(style) \(size): chosen 'Connection' width \(firstEntry.neededSize.width) expected semibold ~\(firstSemi) not regular ~\(firstReg)"
                )
                #expect(
                    abs(thirdEntry.neededSize.width - thirdReg) < abs(thirdEntry.neededSize.width - thirdSemi),
                    "\(style) \(size): unselected 'Extended' width \(thirdEntry.neededSize.width) expected regular ~\(thirdReg) not semibold ~\(thirdSemi)"
                )
                #expect(!firstEntry.isCutOff && !secondEntry.isCutOff && !thirdEntry.isCutOff)

                // Switching selection must not move any piece or change intrinsic width.
                seg.selectedId = "third"
                seg.layoutSubtreeIfNeeded()
                #expect(seg.intrinsicContentSize == intrinsic)
                #expect(seg.pieceRects() == rectsBefore, "\(style) \(size): pieces shifted on selection change")

                let drawnThird = recordDrawnTexts(in: seg)
                let firstAfter = try #require(drawnThird.first { $0.text == "Connection" })
                let thirdAfter = try #require(drawnThird.first { $0.text == "Extended" })
                #expect(
                    abs(thirdAfter.neededSize.width - thirdSemi) < abs(thirdAfter.neededSize.width - thirdReg),
                    "\(style) \(size): newly chosen 'Extended' width \(thirdAfter.neededSize.width) expected semibold ~\(thirdSemi)"
                )
                #expect(
                    abs(firstAfter.neededSize.width - firstReg) < abs(firstAfter.neededSize.width - firstSemi),
                    "\(style) \(size): deselected 'Connection' width \(firstAfter.neededSize.width) expected regular ~\(firstReg)"
                )
            }
        }
    }

    // MARK: - Item 5: Small chart plot line tags give up whole parts from the back, price always stays

    @Test("Plot line tag drops hours, then amount, keeping price whole with no ellipsis in EN and ZH, full text in tooltip")
    func plotLineTagDropsWholePartsFromBack() throws {
        let base = TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 570)
        let bars: [Bar] = (0..<30).map { i in
            let p = 135.0 + Double(i % 5) * 0.6
            return Bar(
                timestamp: base.addingTimeInterval(Double(i) * 300),
                open: p,
                high: p + 0.8,
                low: p - 0.8,
                close: p + 0.2,
                volume: 10_000
            )
        }

        // Chinese: "Buy limit 134.00 x 200 · Ext" (as shown in AMD tile in Chinese)
        let zhFull = "\u{4E70}\u{5165}\u{9650}\u{4EF7} 134.00 \u{00D7} 200 \u{00B7} \u{5EF6}\u{957F}\u{65F6}\u{6BB5}"
        let enFull = "Buy limit 134.00 \u{00D7} 200 \u{00B7} EXT"

        for (lang, fullLabel) in [("zh", zhFull), ("en", enFull)] {
            // Test narrow plot widths where full tag overflows, then where qty overflows, then ultra-narrow where only price fits.
            // Sweep widths across .tile (down to non-spark minimum) and .full (very narrow) to hit every shortening tier:
            // full -> drop hours -> drop amount -> keep price alone, with zero ellipsis and full text in tooltip & VoiceOver.
            let cases: [(ChartStyle, CGFloat)] = [
                (.tile, 320), (.tile, 240), (.tile, 200),
                (.full, 220), (.full, 185), (.full, 150)
            ]
            for (style, width) in cases {
                let model = ChartCanvasModel(
                    bars: bars,
                    interval: .minute5,
                    lines: [
                        ChartTaggedLine(
                            id: "o:amd-1",
                            price: 134.00,
                            label: fullLabel,
                            tone: .buyOrder,
                            tagPlacement: .plotTrailing,
                            tooltip: "Working order"
                        )
                    ],
                    accessibilitySummary: "AMD 5m"
                )
                let view = ChartCanvasView(model: model, style: style, theme: .default)
                view.frame = CGRect(x: 0, y: 0, width: width, height: 180)
                view.layoutSubtreeIfNeeded()

                let drawn = recordDrawnTexts(in: view)
                let foundTag = view.placedTags.first { $0.category == .plotLineTag && $0.lineId == "o:amd-1" }
                let tag = try #require(foundTag, "\(lang) \(style) w=\(Int(width)): expected plotLineTag")
                #expect(!tag.text.contains("\u{2026}"), "\(lang) \(style) w=\(Int(width)): tag has ellipsis '\(tag.text)'")
                #expect(tag.text.contains("134.00"), "\(lang) \(style) w=\(Int(width)): price lost in '\(tag.text)'")

                let drawnTag = try #require(
                    drawn.first { $0.text == tag.text },
                    "\(lang) \(style) w=\(Int(width)): tag '\(tag.text)' not drawn"
                )
                #expect(!drawnTag.isCutOff, "\(lang) \(style) w=\(Int(width)): tag '\(tag.text)' cut off (needed \(drawnTag.neededSize.width) > avail \(drawnTag.availableSize.width))")

                // When shortened, tooltip carries the full untruncated label; when full, tooltip stays as provided.
                // VoiceOver always carries the full label.
                let tip = view.toolTipText(at: CGPoint(x: tag.frame.midX, y: tag.frame.midY)) ?? ""
                if tag.text.hasSuffix(fullLabel) {
                    #expect(tip == "Working order")
                } else {
                    #expect(tip.contains(fullLabel), "\(lang) \(style) w=\(Int(width)): tooltip '\(tip)' missing full label '\(fullLabel)'")
                }
                let spokenChildren = (view.accessibilityChildren() ?? [])
                    .compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
                #expect(spokenChildren.contains(fullLabel), "\(lang) \(style) w=\(Int(width)): VoiceOver children \(spokenChildren) missing full label '\(fullLabel)'")
            }
        }
    }
}
