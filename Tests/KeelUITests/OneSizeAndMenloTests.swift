import AppKit
import Foundation
import Testing
@testable import KeelUI

@Suite("KeelUI A150 — One Size of Text, Menlo Figures, Baselines, Floor, and Heights")
@MainActor
struct OneSizeAndMenloTests {
    @Test("Figures use Menlo-Regular below semibold, Menlo-Bold from semibold on, are kept, and fall back to system monospaced")
    func figuresFontWeightsCachingAndFallback() {
        let regularWeights: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium]
        let boldWeights: [NSFont.Weight] = [.semibold, .bold, .heavy, .black]

        for weight in regularWeights {
            let font = KeelTypography.figures(ofSize: 13, weight: weight)
            #expect(font.fontName == "Menlo-Regular", "weight \(weight.rawValue) gave \(font.fontName)")
            #expect(font.pointSize == 13)
            #expect(font === KeelTypography.figures(ofSize: 13, weight: weight))
        }
        for weight in boldWeights {
            let font = KeelTypography.figures(ofSize: 13, weight: weight)
            #expect(font.fontName == "Menlo-Bold", "weight \(weight.rawValue) gave \(font.fontName)")
            #expect(font.pointSize == 13)
            #expect(font === KeelTypography.figures(ofSize: 13, weight: weight))
        }
        #expect(KeelTypography.figures(ofSize: 13, weight: .semibold) === KeelTypography.figures(ofSize: 13, weight: .bold))
        #expect(KeelTypography.figures(ofSize: 13, weight: .regular) === KeelTypography.figures(ofSize: 13, weight: .medium))

        // Style helper & monospaced style
        #expect(KeelTypography.figures(.body) === KeelTypography.figures(ofSize: 13, weight: .regular))
        #expect(KeelTypography.figures(.body, emphasized: true) === KeelTypography.figures(ofSize: 13, weight: .semibold))
        #expect(KeelTypography.figures(.headline) === KeelTypography.figures(ofSize: 13, weight: .bold))
        #expect(KeelTypography.font(.monospaced) === KeelTypography.figures(ofSize: 12, weight: .regular))
        #expect(KeelTypography.font(.monospaced, emphasized: true) === KeelTypography.figures(ofSize: 12, weight: .semibold))

        // Fallback when Menlo is missing gives system monospaced font
        let fallbackReg = KeelTypography.resolveFiguresFont(size: 13, weight: .regular) { _, _ in nil }
        let fallbackBold = KeelTypography.resolveFiguresFont(size: 13, weight: .semibold) { _, _ in nil }
        #expect(fallbackReg == NSFont.monospacedSystemFont(ofSize: 13, weight: .regular))
        #expect(fallbackBold == NSFont.monospacedSystemFont(ofSize: 13, weight: .bold))
    }

    @Test("Words in system font and figures in Menlo share a baseline within 0.5 pt in the same box", arguments: [
        CGFloat(11), 12, 13, 14, 15, 18, 28, 32, 36
    ])
    func wordsAndFiguresShareBaseline(size: CGFloat) throws {
        func renderedBottom(text: String, font: NSFont, rectHeight: CGFloat) throws -> CGFloat {
            let scale = 2
            let width = 80
            let height = Int(rectHeight)
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width * scale,
                pixelsHigh: height * scale,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            rep.size = NSSize(width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            let flipped = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
            ctx.cgContext.translateBy(x: 0, y: CGFloat(height))
            ctx.cgContext.scaleBy(x: 1, y: -1)
            NSGraphicsContext.current = flipped
            KeelTypography.drawSingleLine(
                text,
                in: CGRect(x: 4, y: 0, width: CGFloat(width - 8), height: rectHeight),
                font: font,
                color: .white,
                alignment: .left
            )
            var maxY = -1
            for py in 0..<(height * scale) {
                for px in 0..<(width * scale) {
                    if let c = rep.colorAt(x: px, y: py), c.alphaComponent > 0.25 {
                        maxY = max(maxY, py)
                    }
                }
            }
            return CGFloat(maxY) / CGFloat(scale)
        }

        let boxH = max(36, size + 16)
        let sfBot = try renderedBottom(text: "H", font: KeelTypography.systemFont(ofSize: size), rectHeight: boxH)
        let menloRegBot = try renderedBottom(text: "1", font: KeelTypography.figures(ofSize: size, weight: .regular), rectHeight: boxH)
        let menloBoldBot = try renderedBottom(text: "1", font: KeelTypography.figures(ofSize: size, weight: .semibold), rectHeight: boxH)
        #expect(abs(menloRegBot - sfBot) <= 0.5, "size \(size): SF=\(sfBot), Menlo-Regular=\(menloRegBot)")
        #expect(abs(menloBoldBot - sfBot) <= 0.5, "size \(size): SF=\(sfBot), Menlo-Bold=\(menloBoldBot)")
    }

    @Test("Minimum font size is 11 pt at runtime, styles match A150, and Sources has no new calls below 11 pt")
    func elevenPointFloorAndStyles() throws {
        // Runtime floor
        for small: CGFloat in [0, 6, 8, 9.5, 10, 10.5] {
            #expect(KeelTypography.systemFont(ofSize: small).pointSize == 11)
            #expect(KeelTypography.systemFont(ofSize: small, tabularDigits: false).pointSize == 11)
            #expect(KeelTypography.figures(ofSize: small).pointSize == 11)
            #expect(KeelTypography.figures(ofSize: small, weight: .bold).pointSize == 11)
            #expect(KeelTypography.resized(KeelTypography.systemFont(ofSize: 13), to: small).pointSize == 11)
        }

        // Style table
        #expect(KeelTextStyle.title2.pointSize == 18 && KeelTextStyle.title2.lineHeight == 22 && KeelTextStyle.title2.defaultWeight(emphasized: false) == .semibold)
        #expect(KeelTextStyle.title3.pointSize == 15 && KeelTextStyle.title3.lineHeight == 20)
        #expect(KeelTextStyle.headline.pointSize == 13 && KeelTextStyle.headline.lineHeight == 16 && KeelTextStyle.headline.defaultWeight(emphasized: false) == .bold)
        #expect(KeelTextStyle.body.pointSize == 13 && KeelTextStyle.body.lineHeight == 16)
        #expect(KeelTextStyle.callout.pointSize == 12 && KeelTextStyle.callout.lineHeight == 15)
        #expect(KeelTextStyle.subheadline.pointSize == 11 && KeelTextStyle.subheadline.lineHeight == 14)
        #expect(KeelTextStyle.footnote.pointSize == 11 && KeelTextStyle.footnote.lineHeight == 14)
        #expect(KeelTextStyle.monospaced.pointSize == 12 && KeelTextStyle.monospaced.lineHeight == 16)
        for style in KeelTextStyle.allCases {
            #expect(KeelTypography.font(style).pointSize >= 11)
        }

        // Plain fits question
        let font = KeelTypography.systemFont(ofSize: 13)
        let exact = KeelTypography.measureSingleLine("Portfolio", font: font).width
        #expect(KeelTypography.fits("Portfolio", font: font, width: exact))
        #expect(!KeelTypography.fits("Portfolio", font: font, width: exact - 1))

        // Source-tree scan: files belonging to A153/A154 are explicitly tracked until those steps clear them.
        let pendingForA153AndA154: Set<String> = [
            "Sources/KeelApp/Options/OptionsLook.swift",
            "Sources/KeelApp/Trade/ChartToolbarView.swift",
            "Sources/KeelApp/Trading/OrderLeftChartAndBookView.swift",
            "Sources/KeelApp/Trading/OrderFormView.swift",
            "Sources/KeelApp/Peek/PeekFactsAndDetailsView.swift"
        ]
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourcesURL = repoRoot.appendingPathComponent("Sources", isDirectory: true)
        let pattern = try NSRegularExpression(
            pattern: #"(?:KeelTypography\.(?:systemFont|figures)\(ofSize:|AlertsTextView\(size:)\s*([0-9]+(?:\.[0-9]+)?)"#
        )
        var unexpected: [String] = []
        if let enumerator = FileManager.default.enumerator(at: sourcesURL, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator where url.pathExtension == "swift" {
                let rel = url.path.replacingOccurrences(of: repoRoot.path + "/", with: "")
                if pendingForA153AndA154.contains(rel) { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let ns = text as NSString
                for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let numText = ns.substring(with: match.range(at: 1))
                    if let val = Double(numText), val < 11 {
                        unexpected.append("\(rel): \(numText)")
                    }
                }
            }
        }
        #expect(unexpected.isEmpty, "Found font requests below 11 pt outside pending A153/A154 files: \(unexpected)")
    }

    @Test("KeelMetrics, KeelControlSize, and shared KeelUI controls match the A150 heights and text sizes")
    func heightsAndSharedControls() {
        #expect(KeelControlSize.mini.height == 18 && KeelControlSize.mini.fontSize == 12)
        #expect(KeelControlSize.small.height == 24 && KeelControlSize.small.fontSize == 13)
        #expect(KeelControlSize.medium.height == 26 && KeelControlSize.medium.fontSize == 13)
        #expect(KeelControlSize.largeCapsule.height == 30 && KeelControlSize.largeCapsule.fontSize == 13)
        #expect(KeelControlSize.extraLargeCapsule.height == 38 && KeelControlSize.extraLargeCapsule.fontSize == 13)

        #expect(KeelMetrics.tableRowHeight == 30)
        #expect(KeelMetrics.compactRowHeight == 26)
        #expect(KeelMetrics.sidebarRowHeight == 36)
        #expect(KeelMetrics.tableHeaderHeight == 32)
        #expect(KeelMetrics.groupBannerHeight == 32)
        #expect(KeelMetrics.tableFooterHeight == 36)
        #expect(KeelMetrics.searchFieldSidebarHeight == 30)

        // macOS sizes preserved
        #expect(KeelMetrics.toolbarHeight == 52)
        #expect(KeelMetrics.toolbarGroupHeight == 36)
        #expect(KeelMetrics.toolbarButtonSize == 28)
        #expect(KeelMetrics.switchSize == CGSize(width: 36, height: 16))
        #expect(KeelMetrics.checkboxSize == 16)
        #expect(KeelPanelCloseButton.discSize == 14 && KeelPanelCloseButton.edgeInset == 19 && KeelPanelCloseButton.headHeight == 52)

        // Panes and windows
        #expect(KeelMetrics.sidebarDefaultWidth == 296)
        #expect(KeelMetrics.peekPanelWidth == 560)
        #expect(KeelMetrics.peekFloatingHeight == 610)
        #expect(KeelMetrics.orderWindowSize == CGSize(width: 1040, height: 706))

        // Shared controls take their height from KeelMetrics / KeelControlSize
        for size in KeelControlSize.allCases {
            #expect(KeelButton(title: "OK", size: size).intrinsicContentSize.height == size.height)
            #expect(KeelPopUpButton(options: [.init(id: "a", title: "Alpha")], selectedId: "a", size: size).intrinsicContentSize.height == size.height)
            #expect(KeelPullDownButton(title: "Menu", size: size).intrinsicContentSize.height == size.height)
            #expect(KeelTextField(size: size).intrinsicContentSize.height == size.height)
            #expect(KeelNumberField(value: 100, size: size).intrinsicContentSize.height == size.height)
            #expect(KeelSegmentedControl(segments: [.init(id: "a", title: "A")], selectedId: "a", size: size).intrinsicContentSize.height == size.height)
        }
        #expect(KeelTabBar(tabs: [.init(id: "a", title: "Positions", countText: "8")], selectedTabId: "a").intrinsicContentSize.height == 30)
        #expect(KeelTabBar(tabs: [.init(id: "a", title: "List")], selectedTabId: "a", style: .toolbarGlass).intrinsicContentSize.height == 36)
        #expect(KeelChip(title: "NVDA").intrinsicContentSize.height == 24)
        #expect(KeelBadgeView(style: .neutralCount("4")).intrinsicContentSize.height == 18)
        #expect(KeelSearchField(surfaceStyle: .content).intrinsicContentSize.height == 30)
        #expect(KeelSearchField(surfaceStyle: .toolbar).intrinsicContentSize.height == 36)

        // Number fields use Menlo for typed figures
        let numField = KeelNumberField(value: 184.30, size: .medium)
        #expect(numField.fieldForKeyboard.font?.fontName == "Menlo-Regular")
        #expect(numField.fieldForKeyboard.font?.pointSize == 13)

        // High contrast / reduced transparency light sidebar shares page ground #F4F6F4 (not bluish white)
        let hcLight = KeelTheme(reduceTransparency: true, increaseContrast: true)
        if let hcAqua = NSAppearance(named: .accessibilityHighContrastAqua) {
            var sideRGB: (CGFloat, CGFloat, CGFloat)?
            var bgRGB: (CGFloat, CGFloat, CGFloat)?
            hcAqua.performAsCurrentDrawingAppearance {
                if let sc = hcLight.glassFill(for: .sidebarPane, isOffscreen: true).usingColorSpace(.sRGB) {
                    sideRGB = (sc.redComponent, sc.greenComponent, sc.blueComponent)
                }
                if let bc = hcLight.background.usingColorSpace(.sRGB) {
                    bgRGB = (bc.redComponent, bc.greenComponent, bc.blueComponent)
                }
            }
            #expect(sideRGB?.0 == bgRGB?.0 && sideRGB?.1 == bgRGB?.1 && sideRGB?.2 == bgRGB?.2)
        }
    }
}
