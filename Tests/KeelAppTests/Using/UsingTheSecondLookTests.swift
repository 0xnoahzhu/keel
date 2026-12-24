import AppKit
import KeelTestSupport
@testable import KeelUI
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain

/// Values of the look that had come apart when the steps were joined (step A79).
@Suite("Using the app: the second look at Trade, Charts and Options", .timeLimit(.minutes(2)))
@MainActor
struct UsingTheSecondLookTests {
    @Test("The intervals of Charts keep the width that the control asks for, as on Trade")
    func intervalsOfCharts() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            let segments = user.controller.chartsPageViewController.intervalSegments
            #expect(await user.waits { segments.frame.width > 0 })
            #expect(segments.frame.size == segments.intrinsicContentSize)
            #expect(segments.frame.width > 170)
        }
    }

    @Test("The price at the head of a tile takes the same room whatever its figures are")
    func headsStandStill() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            let grid = user.controller.chartsPageViewController.gridView
            #expect(await user.waits { grid.tileViews.count > 1 && grid.tileViews.allSatisfy(\.showsCandles) })
            let font = KeelTypography.systemFont(ofSize: 12, weight: .bold)
            var rooms: [String: [CGFloat]] = [:]
            for tile in grid.tileViews {
                let content = tile.content.tile
                let symbol = ceil(KeelTypography.measureSingleLine(content.symbol, font: font).width)
                let form = content.lastText.map { $0.isNumber ? "0" : String($0) }.joined() + " "
                    + content.changePercentText.map { $0.isNumber ? "0" : $0 == "+" ? "\u{2212}" : String($0) }.joined()
                rooms[form, default: []].append(tile.intervalButton.frame.minX - tile.tileRect.minX - symbol)
            }
            for (form, starts) in rooms {
                #expect((starts.max() ?? 0) - (starts.min() ?? 0) <= 1, "\(form): \(starts)")
            }
            #expect(rooms.values.contains { $0.count > 1 }, "\(rooms)")
        }
    }

    @Test("A symbol whose name has not come stands alone at the head of its chart")
    func noNameYet() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.store.chartName(forSymbol: "NVDA") == "NVIDIA Corp")
            #expect(user.store.chartName(forSymbol: "ZZZZ").isEmpty)
        }
    }

    @Test("A sentence of two lines has them 18 points apart")
    func linesOfASentence() throws {
        let size = CGSize(width: 90, height: 60)
        let picture = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 90, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: picture)).cgContext
        NSGraphicsContext.saveGraphicsState()
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor.white.setFill()
        CGRect(origin: .zero, size: size).fill()
        OptionsLook.draw("HHHHH HHHHH HHHHH", .sentence, in: CGRect(origin: .zero, size: size), color: .black)
        NSGraphicsContext.restoreGraphicsState()
        let inked = (0..<60).map { row in (0..<90).contains { (picture.colorAt(x: $0, y: row)?.brightnessComponent ?? 1) < 0.5 } }
        let tops = inked.indices.filter { inked[$0] && ($0 == 0 || !inked[$0 - 1]) }
        #expect(tops.count > 1 && zip(tops, tops.dropFirst()).allSatisfy { abs($1 - $0 - 18) <= 1 }, "\(tops)")
        #expect((tops.last ?? 0) - (tops.first ?? 0) == 18 * (tops.count - 1), "\(tops)")
    }
}
