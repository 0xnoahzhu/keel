import AppKit
import Darwin
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A148: Liquid Glass (`KeelFieldGlassView`) behind every page-drawn input field across the app,
/// width/inset/focus-ring clearance, body reuse and zero tick churn, chart Clear / Empty glass buttons,
/// Option Chain Columns open fill removal, full-app input glass audit, and 3x `GlassCamera` photography.
@Suite("Step A148: page-drawn input fields on Liquid Glass, chart buttons, reuse, audit, and 3x photos", .serialized)
@MainActor
struct PageFieldsGlassA148Tests {
    private static let picturesDir = ".build/pictures-of-mine/a148"

    private static func saveCamera(_ pixels: GlassPixels, name: String) throws {
        let dir = URL(fileURLWithPath: picturesDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try pixels.write(to: dir.appendingPathComponent(name))
    }

    private static func saveCropped(_ pixels: GlassPixels, view: NSView, in root: NSView, pad: CGFloat = 14, name: String) throws {
        let rect = view.convert(view.bounds, to: root).insetBy(dx: -pad, dy: -pad).intersection(root.bounds)
        let x0 = max(0, Int((rect.minX * pixels.scale).rounded(.down)))
        let y0 = max(0, Int((rect.minY * pixels.scale).rounded(.down)))
        let x1 = min(pixels.width, Int((rect.maxX * pixels.scale).rounded(.up)))
        let y1 = min(pixels.height, Int((rect.maxY * pixels.scale).rounded(.up)))
        let cw = max(1, x1 - x0)
        let ch = max(1, y1 - y0)
        var cropped = [UInt8](repeating: 0, count: cw * ch * 4)
        for y in 0..<ch {
            let srcStart = ((y0 + y) * pixels.width + x0) * 4
            let dstStart = y * cw * 4
            cropped.replaceSubrange(dstStart..<(dstStart + cw * 4), with: pixels.bytes[srcStart..<(srcStart + cw * 4)])
        }
        let dir = URL(fileURLWithPath: picturesDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &cropped,
                width: cw,
                height: ch,
                bitsPerComponent: 8,
                bytesPerRow: cw * 4,
                space: srgb,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let image = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            return
        }
        try png.write(to: dir.appendingPathComponent(name))
    }

    private func findViews<T: NSView>(of type: T.Type, in root: NSView, includeHidden: Bool = false) -> [T] {
        if !includeHidden && root.isHidden { return [] }
        var out: [T] = []
        if let typed = root as? T { out.append(typed) }
        for sub in root.subviews {
            out.append(contentsOf: findViews(of: type, in: sub, includeHidden: includeHidden))
        }
        return out
    }

    private func containsGlassEffectView(_ root: NSView) -> Bool {
        if root is NSGlassEffectView { return true }
        return root.subviews.contains { containsGlassEffectView($0) }
    }

    private func glassBodies(in root: NSView, includeHidden: Bool = false) -> [KeelGlassBody] {
        findViews(of: KeelGlassBody.self, in: root, includeHidden: includeHidden)
    }

    /// Finds the `KeelFieldGlassView` positioned behind `control` in the same container (or its direct superview chain).
    private func backingFieldGlass(for control: NSView, in root: NSView) -> KeelFieldGlassView? {
        guard let window = control.window ?? root.window else { return nil }
        let controlRectInRoot = control.convert(control.bounds, to: root)
        guard !controlRectInRoot.isEmpty else { return nil }
        let candidates = findViews(of: KeelFieldGlassView.self, in: root)
        for glass in candidates {
            guard glass.window === window, !glass.isHiddenOrHasHiddenAncestor else { continue }
            let glassRect = glass.convert(glass.bounds, to: root)
            if glassRect.insetBy(dx: -2, dy: -2).contains(CGPoint(x: controlRectInRoot.midX, y: controlRectInRoot.midY)) {
                return glass
            }
        }
        return nil
    }

    /// Verifies that a visible `KeelFieldGlassView` has an unclipped exterior focus ring on all 4 edges in `GlassCamera`.
    private func assertWholeFocusRing(
        around glass: KeelFieldGlassView,
        in container: NSView,
        unfocused: GlassPixels,
        focused: GlassPixels,
        label: String
    ) {
        let f = glass.convert(glass.bounds, to: container)
        let edges: [(String, CGRect)] = [
            ("top", CGRect(x: f.minX + min(12, f.width * 0.25), y: f.minY - 4, width: max(6, f.width * 0.5), height: 3)),
            ("bottom", CGRect(x: f.minX + min(12, f.width * 0.25), y: f.maxY + 1, width: max(6, f.width * 0.5), height: 3)),
            ("left", CGRect(x: f.minX - 4, y: f.midY - min(6, f.height * 0.25), width: 3, height: max(6, f.height * 0.5))),
            ("right", CGRect(x: f.maxX + 1, y: f.midY - min(6, f.height * 0.25), width: 3, height: max(6, f.height * 0.5)))
        ]
        for (edgeName, rect) in edges {
            let clamped = rect.intersection(CGRect(origin: .zero, size: container.bounds.size))
            guard !clamped.isEmpty else {
                Issue.record("\(label): focus ring \(edgeName) rect \(rect) falls outside container \(container.bounds)")
                continue
            }
            let diff = unfocused.maxDifference(from: focused, in: clamped)
            #expect(diff >= 10.0, "\(label): exterior focus ring missing or clipped on \(edgeName) edge (diff=\(diff), rect=\(clamped))")
        }
    }

    /// Verifies the inset 1.5 pt red error ring is drawn visibly along the rim of `glass`.
    private func assertRedErrorRim(on glass: KeelFieldGlassView, in container: NSView, pixels: GlassPixels, label: String) {
        let f = glass.convert(glass.bounds, to: container)
        let sample = pixels.color(atPointX: f.midX, y: f.minY + 0.75)
        #expect(
            sample.r > sample.g + 20 && sample.r > sample.b + 20,
            "\(label): expected red error ring at top rim, got RGB(\(sample.r), \(sample.g), \(sample.b))"
        )
    }

    /// Asserts that `text` fits inside `field`'s glass box with at least 12 pt air at each end (10 pt when height < 24).
    private func assertFitsWithAir(
        _ sample: String,
        font: NSFont,
        field: NSTextField,
        glass: KeelFieldGlassView,
        label: String
    ) {
        let requiredAir = KeelFieldGlassView.textInset(forHeight: glass.bounds.height)
        let fieldInGlass = field.convert(field.bounds, to: glass)
        // AppKit's NSTextFieldCell adds 2 pt horizontal padding inside the field frame.
        let leftAir = fieldInGlass.minX + 2
        let rightAir = glass.bounds.width - fieldInGlass.maxX + 2
        #expect(leftAir >= requiredAir - 0.5, "\(label): left air \(leftAir) < \(requiredAir)")
        #expect(rightAir >= requiredAir - 0.5, "\(label): right air \(rightAir) < \(requiredAir)")
        let textWidth = ceil(KeelTypography.measureSingleLine(sample, font: font).width)
        let usable = glass.bounds.width - requiredAir * 2
        #expect(usable >= textWidth - 1.0, "\(label): '\(sample)' (\(textWidth) pt) does not fit inside usable width \(usable) pt (box=\(glass.bounds.width))")
    }

    // MARK: - 1. Order Window & Conditions Popover

    @Test("A148-1: Order window fields (qty, limit, bracket, More from IB, conditions) stand on reused KeelFieldGlassView >= 108 pt wide with error/focus rings and intact editing")
    func orderWindowFieldsAndConditions() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))

            let form = user.controller.orderWindowSheetController.formView
            let formFields = findViews(of: NSTextField.self, in: form)
            #expect(formFields.count >= 2, "Limit order should show quantity and limit price fields")

            for tf in formFields {
                let glass = try #require(backingFieldGlass(for: tf, in: form), "Order form field missing KeelFieldGlassView")
                #expect(!glass.glassBody.isPlain && containsGlassEffectView(glass))
                #expect(glass.cornerRadius == nil)
                #expect(!glass.isInteractive)
                #expect(!tf.isBordered && !tf.drawsBackground && tf.focusRingType == .none)
                #expect(!tf.mouseDownCanMoveWindow && !glass.mouseDownCanMoveWindow)
                #expect(glass.bounds.width >= 108.0 - 0.5, "Order field width \(glass.bounds.width) < 108")
                #expect(abs(glass.bounds.height - KeelMetrics.controlHeightMedium) <= 0.5)
                if let font = tf.font {
                    assertFitsWithAir("12,345.67", font: font, field: tf, glass: glass, label: "OrderForm")
                    assertFitsWithAir("1,000,000", font: font, field: tf, glass: glass, label: "OrderForm")
                }
            }

            // Click into limit price, type, step with arrow key, check focus & error rings.
            let limitInput = try #require(form.priceField as? NSTextField)
            let limitGlass = try #require(backingFieldGlass(for: limitInput, in: form))
            try await user.click(.view(limitInput))
            await user.settle()
            #expect(limitGlass.isFocused, "Clicking order price field must activate focus ring on KeelFieldGlassView")

            let beforeStep = limitInput.stringValue
            await user.press(.up)
            await user.settle()
            #expect(limitInput.stringValue != beforeStep, "Up arrow must step order price")

            // Typing an invalid price and committing activates the red ring and shows validation text.
            await user.press("a", .command)
            await user.type("0")
            await user.press(.return)
            await user.settle()
            #expect(limitGlass.hasError, "Zero limit price should activate red error ring on KeelFieldGlassView")

            // Restore a valid 5-figure price and verify it stays intact.
            await user.press("a", .command)
            await user.type("184.25")
            await user.settle()
            #expect(!limitGlass.hasError)
            #expect(form.displayedText(for: .limitPrice) == "184.25")

            // Bracket toggle: fields appear on KeelFieldGlassView and REUSE the same body when toggled off and back on.
            form.onToggleBracket?(true)
            await user.settle()
            let stopLossInput1 = try #require(findViews(of: NSTextField.self, in: form).first { $0.accessibilityLabel()?.localizedCaseInsensitiveContains("stop") == true })
            let stopLossGlass1 = try #require(backingFieldGlass(for: stopLossInput1, in: form))
            #expect(stopLossGlass1.bounds.width >= 108.0 - 0.5)

            form.onToggleBracket?(false)
            await user.settle()
            form.onToggleBracket?(true)
            await user.settle()
            let stopLossInput2 = try #require(findViews(of: NSTextField.self, in: form).first { $0.accessibilityLabel()?.localizedCaseInsensitiveContains("stop") == true })
            let stopLossGlass2 = try #require(backingFieldGlass(for: stopLossInput2, in: form))
            #expect(stopLossGlass1 === stopLossGlass2, "Toggling bracket must reuse the same KeelFieldGlassView body")

            // More from IB: Good after & Show only fields on KeelFieldGlassView >= 108 pt wide.
            form.onToggleMoreFromIB?()
            await user.settle()
            let allMoreGlasses = findViews(of: KeelFieldGlassView.self, in: form)
            #expect(allMoreGlasses.count >= 6, "Quantity + Limit + Bracket(2) + Good after + Show only")
            for g in allMoreGlasses {
                #expect(g.bounds.width >= 108.0 - 0.5)
                #expect(!g.isInteractive)
            }

            // Order Conditions popover: symbol & price fields >= 108 pt wide on KeelFieldGlassView.
            user.controller.orderWindowSheetController.openConditionsEditorPopover()
            await user.settle()
            let condPop = user.controller.orderWindowSheetController.conditionsPopover
            let condFields = findViews(of: KeelTextField.self, in: condPop)
            #expect(condFields.count == 2)
            for field in condFields {
                #expect(field.fieldGlass.bounds.width >= 108.0 - 0.5, "Conditions field width \(field.fieldGlass.bounds.width) < 108")
                #expect(!field.fieldGlass.glassBody.isPlain && containsGlassEffectView(field.fieldGlass))
                #expect(abs(field.fieldGlass.bounds.height - KeelMetrics.controlHeightMedium) <= 0.5)
            }
            await user.press(.escape)
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))
        }
    }

    // MARK: - 2. New Alert Window (Sentence Level + Note + Reuse)

    @Test("A148-2: New Alert sentence level and note stand on KeelFieldGlassView, fit 5-figure prices, step/validate/reuse cleanly")
    func newAlertSentenceAndNoteFields() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            await user.settle()

            let body = user.controller.alertWindowSheetController.bodyView
            let token1 = try #require(findViews(of: AlertNumberTokenView.self, in: body.form.sentence).first)
            let glass1 = token1.fieldGlass
            #expect(!glass1.glassBody.isPlain && containsGlassEffectView(glass1))
            #expect(glass1.cornerRadius == nil && !glass1.isInteractive)
            #expect(!token1.input.isBordered && !token1.input.drawsBackground && token1.input.focusRingType == .none)
            #expect(abs(glass1.bounds.height - KeelMetrics.controlHeightMedium) <= 0.5)
            if let font = token1.input.font {
                assertFitsWithAir("12,345.67", font: font, field: token1.input, glass: glass1, label: "AlertLevel")
            }

            // Click in, check focus, step up with arrow, enter invalid value -> red ring + danger explanation.
            try await user.click(.view(token1.input))
            await user.settle()
            #expect(glass1.isFocused)
            let before = token1.input.stringValue
            await user.press(.up)
            await user.settle()
            #expect(token1.input.stringValue != before)

            await user.press("a", .command)
            await user.type("0")
            await user.settle()
            #expect(glass1.hasError, "Invalid alert level must activate red error ring on KeelFieldGlassView")
            #expect(body.form.sentence.nowLabel.ink == .danger)

            await user.press("a", .command)
            await user.type("195.50")
            await user.settle()
            #expect(!glass1.hasError)

            // Switching alert kinds reuses the pooled AlertNumberTokenView / KeelFieldGlassView body.
            let kindButtons = findViews(of: AlertKindButtonView.self, in: body.form.grid)
            if let other = kindButtons.first(where: { $0.item?.id == .fallsBelow }) {
                let spot = user.place(of: other)
                try await user.click(.at(spot.midX, spot.midY))
                await user.settle()
                let token2 = try #require(findViews(of: AlertNumberTokenView.self, in: body.form.sentence).first)
                #expect(token2.fieldGlass === glass1, "Switching alert kinds must reuse pooled KeelFieldGlassView body")
            }

            // Note field stands on KeelFieldGlassView at KeelMetrics height.
            let note = body.form.noteField
            #expect(!note.fieldGlass.glassBody.isPlain && containsGlassEffectView(note.fieldGlass))
            #expect(abs(note.fieldGlass.bounds.height - KeelMetrics.controlHeightMedium) <= 0.5)
            try await user.click(.view(note))
            await user.type("Breakout watch")
            await user.settle()
            #expect(note.text == "Breakout watch")

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))
        }
    }

    // MARK: - 3. Strategy Builder Net Limit Field & Leg Body Reuse

    /// The templates wait for the option chain, which comes later on a busy Mac.
    private func picks(_ template: StrategyTemplateId, in builder: StrategyBuilderView, _ user: AppUser) async -> Bool {
        for _ in 0..<200 {
            if builder.selectTemplate(template) {
                await user.settle()
                return true
            }
            await user.settle()
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test("A148-3: Strategy builder net limit field stands on 92 pt KeelFieldGlassView, steps/validates, and leg glass bodies reuse across leg churn")
    func strategyBuilderFieldAndLegReuse() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))

            let builder = try #require(findViews(of: StrategyBuilderView.self, in: user.controller.workspaceRootView).first)
            #expect(await picks(.bullCallSpread, in: builder, user))

            let netInput = try #require(findViews(of: NSTextField.self, in: builder).first)
            let netGlass = try #require(backingFieldGlass(for: netInput, in: builder))
            #expect(!netGlass.glassBody.isPlain && containsGlassEffectView(netGlass))
            #expect(netGlass.cornerRadius == nil && !netGlass.isInteractive)
            #expect(!netInput.isBordered && !netInput.drawsBackground && netInput.focusRingType == .none)
            #expect(abs(netGlass.bounds.width - 92.0) <= 0.5, "Strategy net field width \(netGlass.bounds.width) != 92")
            #expect(abs(netGlass.bounds.height - KeelMetrics.controlHeightMedium) <= 0.5)
            if let font = netInput.font {
                assertFitsWithAir("12,345.67", font: font, field: netInput, glass: netGlass, label: "StrategyNet")
            }

            try await user.click(.view(netInput))
            await user.settle()
            #expect(netGlass.isFocused)
            let before = netInput.stringValue
            await user.press(.up)
            await user.settle()
            #expect(netInput.stringValue != before)

            // Invalid net price shows red error ring.
            await user.press("a", .command)
            await user.type("abc")
            await user.settle()
            #expect(netGlass.hasError, "Invalid net price must activate red error ring")

            await user.press("a", .command)
            await user.type("2.15")
            await user.settle()
            #expect(!netGlass.hasError)

            // Leg glass bodies are recycled when clearing and rebuilding a strategy.
            let bodiesBefore = Set(glassBodies(in: builder).map(ObjectIdentifier.init))
            try await user.click(.view(builder.clearButton))
            await user.settle()
            #expect(await picks(.bullCallSpread, in: builder, user))
            let bodiesAfter = Set(glassBodies(in: builder).map(ObjectIdentifier.init))
            #expect(!bodiesBefore.intersection(bodiesAfter).isEmpty, "Strategy leg glass bodies should be reused from pool")
        }
    }

    // MARK: - 4. Portfolio Inline Cell Editor, Modify, What If, and Renames

    @Test("A148-4: Portfolio inline cell editor, Modify, What If, and list/set renames stand on reused KeelFieldGlassView bodies")
    func portfolioInlineCellModifyWhatIfAndRenames() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Portfolio")
            await user.settle()

            let table = user.controller.portfolioPageViewController.tableView
            let firstPos = try #require(user.store.livePositions.first { $0.contract.kind == .stock })
            // Select row so inline cell editor sits on a chosen blue row and gets frosted selected-row glass.
            try await user.click(.row(firstPos.contract.symbol, in: PortfolioTableView.self))
            await user.settle()

            #expect(user.store.beginPortfolioCellEdit(positionId: firstPos.id, column: .quantity))
            await user.settle()

            let cellInput = try #require(findViews(of: NSTextField.self, in: table).first { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor })
            let cellGlass1 = try #require(backingFieldGlass(for: cellInput, in: table))
            #expect(!cellGlass1.glassBody.isPlain && containsGlassEffectView(cellGlass1))
            #expect(cellGlass1.isOnSelectedRow, "Inline cell editor on chosen blue row must use frosted selected-row glass")
            #expect(!cellInput.isBordered && !cellInput.drawsBackground && cellInput.focusRingType == .none)
            #expect(abs(cellGlass1.bounds.height - KeelMetrics.controlHeightSmall) <= 0.5)
            if table.positionsTableView.numberOfColumns > 1 {
                let symRect = table.positionsTableView.rect(ofColumn: 0)
                let colRect = table.positionsTableView.rect(ofColumn: 1)
                let glassInTable = cellGlass1.convert(cellGlass1.bounds, to: table.positionsTableView)
                #expect(glassInTable.minX >= symRect.maxX - 0.5,
                        "Inline cell editor (minX=\(glassInTable.minX)) must not overlap pinned Symbol column (maxX=\(symRect.maxX))")
                #expect(glassInTable.maxX <= colRect.maxX + 0.5,
                        "Inline cell editor for short quantity (maxX=\(glassInTable.maxX)) should stay inside its column (maxX=\(colRect.maxX))")
            }

            // Typing a 7-figure quantity expands the glass pill so "1,000,000" fits cleanly with full 10 pt air at both ends.
            await user.press("a", .command)
            await user.type("1,000,000")
            await user.settle()
            if let font = cellInput.font {
                assertFitsWithAir("1,000,000", font: font, field: cellInput, glass: cellGlass1, label: "InlineCellQty")
                assertFitsWithAir("12,345.67", font: font, field: cellInput, glass: cellGlass1, label: "InlineCellPrice")
            }

            // Step, Escape cancels cleanly.
            await user.press(.up)
            await user.settle()
            await user.press(.escape)
            await user.settle()
            #expect(cellInput.isHiddenOrHasHiddenAncestor)

            // Re-opening cell edit on another row reuses the exact same KeelFieldGlassView body.
            let secondPos = try #require(user.store.livePositions.first { $0.id != firstPos.id && $0.contract.kind == .stock })
            #expect(user.store.beginPortfolioCellEdit(positionId: secondPos.id, column: .quantity))
            await user.settle()
            let cellInput2 = try #require(findViews(of: NSTextField.self, in: table).first { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor })
            let cellGlass2 = try #require(backingFieldGlass(for: cellInput2, in: table))
            #expect(cellGlass1 === cellGlass2, "Inline cell editor must reuse one KeelFieldGlassView body")
            await user.press(.escape)
            await user.settle()

            // Modify Order popover: price & quantity fields >= 108 pt wide on KeelFieldGlassView.
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            if let working = user.store.liveOpenOrders.first {
                _ = user.store.openModifyOrderPopover(orderId: working.id, anchor: OverlayAnchorRect(x: 400, y: 200, width: 60, height: 24))
                #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
                await user.settle()
                let mod = user.controller.portfolioPageViewController.modifyOrderPopover
                if !mod.priceField.isHidden {
                    #expect(mod.priceField.fieldGlass.bounds.width >= 108.0 - 0.5)
                }
                #expect(mod.quantityField.fieldGlass.bounds.width >= 108.0 - 0.5)
                await user.press(.escape)
            }
            user.store.selectPortfolioTab(.positions)
            await user.settle()

            // What If move field: live KeelFieldGlassView and >= 6 pt vertical clearance.
            try await user.chooses("Trade", "What-If\u{2026}")
            #expect(await user.nowSees(.kind(WhatIfStressView.self)))
            let whatIf = user.controller.portfolioPageViewController.whatIfStressView
            let moveField = try #require(findViews(of: KeelTextField.self, in: whatIf).first)
            #expect(!moveField.fieldGlass.glassBody.isPlain && containsGlassEffectView(moveField.fieldGlass))
            try await user.click(.view(moveField))
            await user.press("a", .command)
            await user.type("-10")
            await user.press(.return)
            await user.settle()
            try await user.chooses("Trade", "What-If\u{2026}")

            // Charts set rename reuses the same KeelFieldGlassView across rename cycles.
            await user.press("3", .command)
            await user.settle()
            let tabs = user.controller.chartsPageViewController.setTabs
            if let setId = tabs.tabs.first(where: { $0.kind == .user })?.setId {
                await user.store.beginChartsSetRename(id: setId)
                await user.settle()
                let rename1 = try #require(tabs.renameField)
                let renameGlass1 = rename1.fieldGlass
                #expect(!renameGlass1.glassBody.isPlain && containsGlassEffectView(renameGlass1))
                user.store.cancelChartsSetRename()
                await user.settle()
                #expect(tabs.renameField == nil)

                await user.store.beginChartsSetRename(id: setId)
                await user.settle()
                let rename2 = try #require(tabs.renameField)
                #expect(rename2.fieldGlass === renameGlass1, "Charts set rename must reuse one KeelFieldGlassView body")
                user.store.cancelChartsSetRename()
                await user.settle()
            }

            // Manage Lists rename reuses the same KeelFieldGlassView across rename cycles.
            user.store.openManageWatchlistsSheet()
            await user.settle()
            if let custom = user.store.watchlists.first(where: { !$0.isAutomatic }) {
                await user.store.beginManageListsRename(listId: custom.id)
                await user.settle()
                let sheet = try #require(findViews(of: ManageListsSheet.self, in: user.controller.workspaceRootView).first)
                let mRename1 = try #require(findViews(of: KeelTextField.self, in: sheet).first)
                let mGlass1 = mRename1.fieldGlass
                user.store.cancelManageListsRename()
                await user.settle()

                await user.store.beginManageListsRename(listId: custom.id)
                await user.settle()
                let mRename2 = try #require(findViews(of: KeelTextField.self, in: sheet).first)
                #expect(mRename2.fieldGlass === mGlass1, "Manage Lists rename must reuse one KeelFieldGlassView body")
                user.store.cancelManageListsRename()
                await user.settle()
            }
            await user.press(.escape)
        }
    }

    // MARK: - 5. History Date Pickers (`NSDatePicker` on Glass)

    @Test("A148-5: History date pickers stay borderless NSDatePicker on 138 pt KeelFieldGlassView capsules with focus tracking")
    func historyDatePickersOnGlass() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "History")
            await user.settle()

            let history = user.controller.historyPageViewController.historyView
            user.store.tradeHistory.choose(.dates(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31)))
            await user.settle()
            #expect(!history.firstDay.isHidden && !history.lastDay.isHidden)

            for (picker, glass) in [(history.firstDay, history.firstDayGlass), (history.lastDay, history.lastDayGlass)] {
                #expect(!picker.isBordered && !picker.drawsBackground && picker.focusRingType == .none)
                #expect(!picker.mouseDownCanMoveWindow)
                #expect(!glass.isHidden && !glass.glassBody.isPlain && containsGlassEffectView(glass))
                #expect(glass.cornerRadius == nil && !glass.isInteractive)
                #expect(glass.bounds.width >= 138.0 - 0.5, "History date box width \(glass.bounds.width) < 138")
                #expect(abs(glass.bounds.height - KeelMetrics.controlHeightLarge) <= 0.5)
            }

            // Focusing firstDay and lastDay switches KeelFieldGlassView.isFocused cleanly.
            try await user.click(.view(history.firstDay))
            await user.settle()
            #expect(history.firstDayGlass.isFocused)
            #expect(!history.lastDayGlass.isFocused)

            try await user.click(.view(history.lastDay))
            await user.settle()
            #expect(history.lastDayGlass.isFocused)
            #expect(!history.firstDayGlass.isFocused)
        }
    }

    // MARK: - 6. Note a Problem (`ProblemSheet`, corners 14, scrolling, text inset, undo)

    @Test("A148-6: Note a Problem text view stands on corner-14 KeelFieldGlassView, keeps first letter clear of corner, scrolls inside, supports undo and Tab")
    func noteAProblemTextGlass() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("Help", "Note a Problem\u{2026}")
            #expect(await user.nowSees(.kind(ProblemSheet.self)))

            let sheet = try #require(findViews(of: ProblemSheet.self, in: user.controller.workspaceRootView).first)
            let body = sheet.body
            let glass = body.textGlass
            #expect(glass.cornerRadius == 14)
            #expect(!glass.isInteractive && !glass.glassBody.isPlain && containsGlassEffectView(glass))
            #expect(!body.textView.drawsBackground && !body.textView.mouseDownCanMoveWindow)

            // First letter starts at least (13, 9) inside the 14 pt corner box, and scrollView clips to 14 pt radius.
            let padX = body.textView.textContainerInset.width + (body.textView.textContainer?.lineFragmentPadding ?? 5)
            let padY = body.textView.textContainerInset.height
            #expect(padX >= 12.5, "First letter x inset \(padX) too close to 14 pt round corner")
            #expect(padY >= 8.5, "First letter y inset \(padY) too close to 14 pt round corner")
            let scroll = try #require(body.textView.enclosingScrollView)
            #expect(scroll.layer?.cornerRadius == 14 && scroll.layer?.masksToBounds == true)

            // Type multiple lines so it scrolls inside, check focus toggles on Tab / Shift-Tab, check Undo.
            try await user.click(.view(body.textView))
            await user.settle()
            #expect(glass.isFocused)
            await user.type("Line 1")
            await user.press(.return)
            await user.type("Line 2")
            await user.press(.return)
            await user.type("Line 3")
            await user.press(.return)
            await user.type("Line 4")
            await user.press(.return)
            await user.type("Line 5")
            await user.settle()
            #expect(body.textView.string.contains("Line 5"))

            await user.press("z", .command)
            await user.settle()
            #expect(body.textView.string != "Line 1\nLine 2\nLine 3\nLine 4\nLine 5")

            await user.press(.tab)
            await user.settle()
            #expect(!glass.isFocused, "Tabbing out of ProblemTextView must clear focus ring on textGlass")

            await user.press(.tab, .shift)
            await user.settle()
            #expect(glass.isFocused, "Shift-Tabbing back must restore focus ring on textGlass")

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ProblemSheet.self)))
        }
    }

    // MARK: - 7. Lock Screen PIN Cells & Change PIN Sheet

    @Test("A148-7: Lock screen PIN has 6 corner-11 KeelFieldGlassView cells with dots/ring/error/lockout, and Change PIN has 3 secure glass fields")
    func lockScreenPinAndChangePinFields() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let mainWindow = user.window

            // A. Change PIN in Settings -> Privacy and Security
            user.store.openSettings(pane: .privacyAndSecurity)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            try await user.click("Change PIN\u{2026}")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))

            let settingsContent = try #require(settingsWin.contentView)
            let pinSheet = try #require(findViews(of: ChangePinSheet.self, in: settingsContent).first)
            let pinPairs: [(NSSecureTextField, KeelFieldGlassView)] = [
                (pinSheet.currentPinField, pinSheet.currentPinGlass),
                (pinSheet.newPinField, pinSheet.newPinGlass),
                (pinSheet.repeatPinField, pinSheet.repeatPinGlass)
            ]
            for (field, glass) in pinPairs where !field.isHidden {
                #expect(!field.isBordered && !field.drawsBackground && field.focusRingType == .none)
                #expect(!field.mouseDownCanMoveWindow)
                #expect(!glass.glassBody.isPlain && containsGlassEffectView(glass))
                #expect(glass.cornerRadius == nil && !glass.isInteractive)
                #expect(abs(glass.bounds.height - KeelMetrics.controlHeightMedium) <= 0.5)
            }

            // Focus each visible secure field and verify focus ring follows.
            try await user.click(.view(pinSheet.newPinField))
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused)
            try await user.click(.view(pinSheet.repeatPinField))
            await user.settle()
            #expect(pinSheet.repeatPinGlass.isFocused && !pinSheet.newPinGlass.isFocused)

            // Submitting a mismatched PIN lights up the error ring and shows message.
            pinSheet.currentPinField.stringValue = "123456"
            pinSheet.newPinField.stringValue = "654321"
            pinSheet.repeatPinField.stringValue = "111111"
            _ = await pinSheet.submitNow()
            await user.settle()
            #expect(pinSheet.form.message?.isEmpty == false)
            #expect(pinSheet.newPinGlass.hasError || pinSheet.currentPinGlass.hasError)

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ChangePinSheet.self)))
            await user.press(.escape)
            await user.turns(to: mainWindow)

            // B. Lock Screen 6 PIN cells (corners 11, glass each, dot centered, waiting cell has focus ring, wrong PIN red ring).
            await user.press("l", .command)
            #expect(await user.nowSees(.kind(LockScreenCoverView.self)))
            let cover = user.controller.lockScreenCoverView
            let cells = cover.pinCellsView
            #expect(cells.cellGlasses.count == 6)
            for (idx, glass) in cells.cellGlasses.enumerated() {
                #expect(glass.cornerRadius == 11)
                #expect(!glass.isInteractive && !glass.glassBody.isPlain && containsGlassEffectView(glass))
                #expect(glass.isFocused == (idx == 0), "Initial waiting PIN cell should be index 0")
            }

            // Type 2 characters: dots 0 and 1 appear centered in their cells, waiting ring moves to index 2.
            await user.type("12")
            await user.settle()
            #expect(!cells.dots[0].isHidden && !cells.dots[1].isHidden && cells.dots[2].isHidden)
            #expect(cells.cellGlasses[2].isFocused && !cells.cellGlasses[0].isFocused)

            // Type 4 wrong chars to finish wrong PIN -> red error ring + error message.
            await user.type("0000")
            await user.settle()
            #expect(cells.cellGlasses.allSatisfy { $0.hasError }, "Wrong PIN must show red error ring on PIN cells")

            // Correct PIN unlocks cleanly.
            await user.type("123456")
            await user.settle()
            #expect(await user.nowMisses(.kind(LockScreenCoverView.self)))
        }
    }

    // MARK: - 8. Point 4: Chart Clear & Empty Chart Glass Buttons + Option Chain Columns…

    @Test("A148-8: Chart Clear and Empty buttons use live glass (ChartOverlayGlassButton), and Option Chain open Columns has no flat fill behind its glass")
    func chartOverlayGlassButtonsAndOptionChainColumns() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.settle()

            // 1. Chart Clear button on a ruler result card uses live glass and clears when clicked.
            let canvas = try #require(findViews(of: ChartCanvasView.self, in: user.controller.tradePageViewController.view).first)
            try await user.click("Measure")
            try await user.click(.row("Ruler"))
            let plot = canvas.currentLayout.frame.plot
            let start = Spot.view(canvas).part(
                CGFloat(plot.minX + 60) / canvas.bounds.width,
                CGFloat((plot.minY + plot.maxY) * 0.5) / canvas.bounds.height
            )
            try await user.holdMouse(on: start)
            await user.dragPointer(by: CGVector(dx: 120, dy: 40))
            await user.letGo()
            await user.settle()

            let clearBtn = try #require(findViews(of: ChartOverlayGlassButton.self, in: canvas).first)
            #expect(!clearBtn.isHidden)
            #expect(!clearBtn.glassBody.isPlain && containsGlassEffectView(clearBtn))
            #expect(clearBtn.glassBody.isInteractive)
            try await user.hover(over: .view(clearBtn))
            #expect(canvas.toolTip == "Clear this drawing")
            try await user.holdMouse(on: .view(clearBtn))
            #expect(canvas.model.toolOverlay != nil)
            await user.letGo()
            await user.settle()
            #expect(canvas.model.toolOverlay == nil)
            #expect(clearBtn.isHidden)

            // 2. Empty chart action button uses live glass and invokes onEmptyStateAction when clicked.
            try GlassStage.withActiveStage {
                let win = GlassHiddenWindow(size: NSSize(width: 480, height: 260), dark: true)
                defer { win.finish() }
                var clicked = false
                var emptyModel = ChartCanvasModel()
                emptyModel.emptyState = ChartEmptyStateSpec(message: "No trades for this filter.", actionTitle: "Reset Filter")
                let emptyCanvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 480, height: 260), model: emptyModel, style: .full, theme: .default)
                emptyCanvas.onEmptyStateAction = { clicked = true }
                win.contentView = emptyCanvas
                emptyCanvas.layoutSubtreeIfNeeded()
                GlassStage.pass(0.25)

                let emptyBtn = try #require(findViews(of: ChartOverlayGlassButton.self, in: emptyCanvas).first)
                #expect(!emptyBtn.isHidden)
                #expect(!emptyBtn.glassBody.isPlain && containsGlassEffectView(emptyBtn))
                #expect(emptyBtn.glassBody.isInteractive)
                #expect(emptyBtn.accessibilityPerformPress())
                #expect(clicked, "Empty chart glass button must fire onEmptyStateAction")
            }

            // 3. Option Chain open Columns button has no flat rectangular fill drawn behind its glass capsule.
            try await user.click("Options")
            await user.settle()
            try await user.click("Columns")
            await user.settle()
            let chain = user.controller.tradePageViewController.optionChainViewController
            let colBtn = try #require(findViews(of: KeelButton.self, in: chain.view).first { $0.title.contains("Columns") })
            #expect(!colBtn.isHidden && colBtn.glass == .regular)
            // Verify the superview (OptionGroupBarView) does not paint a flat corner behind the rounded capsule button.
            let root = user.controller.workspaceRootView
            root.wantsLayer = true
            let shot = try #require(GlassCamera.photo(root, scale: 3))
            let btnInRoot = colBtn.convert(colBtn.bounds, to: root)
            let outsideCorner = shot.color(atPointX: btnInRoot.minX + 0.5, y: btnInRoot.minY + 0.5)
            let plainGround = shot.color(atPointX: max(2, btnInRoot.minX - 10), y: btnInRoot.minY + 0.5)
            let cornerDiff = max(abs(outsideCorner.r - plainGround.r), abs(outsideCorner.g - plainGround.g), abs(outsideCorner.b - plainGround.b))
            #expect(cornerDiff < 12.0, "Open Columns button still has a flat rectangular fill behind its capsule corner (diff=\(cornerDiff))")
            await user.press(.escape)
        }
    }

    // MARK: - 9. Whole-App Audit: Every Input Field in Every Page, Sheet, and Popover

    @Test("A148-9: Audit every page, sheet, and popover — zero text fields, text views, or date pickers without KeelFieldGlassView")
    func auditEverySurfaceForUnglassedFields() async throws {
        var offenders: [String] = []

        @MainActor func audit(_ surfaceName: String, in root: NSView) {
            // Check NSTextField / NSSecureTextField
            for tf in findViews(of: NSTextField.self, in: root) where tf.isEditable && tf.isEnabled && !tf.isHiddenOrHasHiddenAncestor {
                // Skip Command Palette's intentional boxless .panel header search input.
                if let search = tf.superview as? KeelSearchField, search.surfaceStyle == .panel { continue }
                let label = tf.accessibilityLabel() ?? String(describing: type(of: tf))
                guard let glass = backingFieldGlass(for: tf, in: root) else {
                    offenders.append("\(surfaceName): \(type(of: tf)) '\(label)' has no KeelFieldGlassView behind it")
                    continue
                }
                if glass.glassBody.isPlain || !containsGlassEffectView(glass) {
                    offenders.append("\(surfaceName): \(type(of: tf)) '\(label)' KeelFieldGlassView is plain instead of live glass")
                }
                if tf.isBordered || tf.drawsBackground || tf.focusRingType != .none {
                    offenders.append("\(surfaceName): \(type(of: tf)) '\(label)' still has native border/background/focusRing")
                }
                if tf.mouseDownCanMoveWindow {
                    offenders.append("\(surfaceName): \(type(of: tf)) '\(label)' allows mouseDownCanMoveWindow")
                }
            }
            // Check editable NSTextView (excluding field editors attached to NSTextField)
            for tv in findViews(of: NSTextView.self, in: root) where tv.isEditable && !tv.isFieldEditor && !tv.isHiddenOrHasHiddenAncestor {
                let label = tv.accessibilityLabel() ?? String(describing: type(of: tv))
                guard let glass = backingFieldGlass(for: tv, in: root) else {
                    offenders.append("\(surfaceName): \(type(of: tv)) '\(label)' has no KeelFieldGlassView behind it")
                    continue
                }
                if glass.glassBody.isPlain || !containsGlassEffectView(glass) {
                    offenders.append("\(surfaceName): \(type(of: tv)) '\(label)' KeelFieldGlassView is plain instead of live glass")
                }
                if tv.drawsBackground {
                    offenders.append("\(surfaceName): \(type(of: tv)) '\(label)' drawsBackground is true")
                }
            }
            // Check NSDatePicker
            for dp in findViews(of: NSDatePicker.self, in: root) where dp.isEnabled && !dp.isHiddenOrHasHiddenAncestor {
                let label = dp.accessibilityLabel() ?? "NSDatePicker"
                guard let glass = backingFieldGlass(for: dp, in: root) else {
                    offenders.append("\(surfaceName): NSDatePicker '\(label)' has no KeelFieldGlassView behind it")
                    continue
                }
                if glass.glassBody.isPlain || !containsGlassEffectView(glass) {
                    offenders.append("\(surfaceName): NSDatePicker '\(label)' KeelFieldGlassView is plain instead of live glass")
                }
                if dp.isBordered || dp.drawsBackground || dp.focusRingType != .none {
                    offenders.append("\(surfaceName): NSDatePicker '\(label)' still has native border/background/focusRing")
                }
            }
        }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let mainWin = user.window
            let root = user.controller.workspaceRootView

            // 1. Portfolio + inline cell editor + What If + Columns popover + Modify popover
            try await user.chooses("View", "Portfolio")
            await user.settle()
            if let pos = user.store.livePositions.first(where: { $0.contract.kind == .stock }) {
                _ = user.store.beginPortfolioCellEdit(positionId: pos.id, column: .quantity)
                await user.settle()
                audit("Portfolio+InlineCell", in: root)
                user.store.cancelPortfolioCellEdit()
                await user.settle()
            }
            try await user.chooses("Trade", "What-If\u{2026}")
            await user.settle()
            audit("Portfolio+WhatIf", in: root)
            try await user.chooses("Trade", "What-If\u{2026}")
            try await user.click("Columns\u{2026}")
            await user.settle()
            audit("Portfolio+ColumnsPopover", in: root)
            await user.press(.escape)

            user.store.selectPortfolioTab(.orders)
            await user.settle()
            if let working = user.store.liveOpenOrders.first {
                _ = user.store.openModifyOrderPopover(orderId: working.id, anchor: OverlayAnchorRect(x: 400, y: 200, width: 60, height: 24))
                await user.settle()
                audit("Portfolio+ModifyPopover", in: root)
                await user.press(.escape)
            }
            user.store.selectPortfolioTab(.positions)
            await user.settle()

            // 2. Order Window (stock limit + bracket + More from IB + Conditions popover)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            await user.settle()
            let orderForm = user.controller.orderWindowSheetController.formView
            orderForm.onToggleBracket?(true)
            orderForm.onToggleMoreFromIB?()
            await user.settle()
            audit("OrderWindow", in: root)
            user.controller.orderWindowSheetController.openConditionsEditorPopover()
            await user.settle()
            audit("OrderWindow+Conditions", in: root)
            await user.press(.escape)
            await user.press(.escape)

            // 3. Trade + Option Chain + Strategy Builder
            try await user.chooses("View", "Trade")
            await user.settle()
            audit("Trade", in: root)
            try await user.click("Options")
            await user.settle()
            if let builder = findViews(of: StrategyBuilderView.self, in: root).first {
                #expect(await picks(.bullCallSpread, in: builder, user))
            }
            audit("Options+StrategyBuilder", in: root)

            // 4. Charts + Set Rename + Add Symbol
            try await user.chooses("View", "Charts")
            await user.settle()
            if let setId = user.controller.chartsPageViewController.setTabs.tabs.first(where: { $0.kind == .user })?.setId {
                await user.store.beginChartsSetRename(id: setId)
                await user.settle()
                audit("Charts+SetRename", in: root)
                user.store.cancelChartsSetRename()
                await user.settle()
            }

            // 5. History + Custom Dates
            try await user.chooses("View", "History")
            await user.settle()
            user.store.tradeHistory.choose(.dates(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31)))
            await user.settle()
            audit("History+Dates", in: root)

            // 6. New Alert Sheet
            user.store.openAlertWindow(.symbol("NVDA"))
            await user.settle()
            audit("NewAlertSheet", in: root)
            await user.press(.escape)

            // 7. Note a Problem Sheet
            try await user.chooses("Help", "Note a Problem\u{2026}")
            await user.settle()
            audit("NoteAProblemSheet", in: root)
            await user.press(.escape)

            // 8. Manage Lists Sheet (rename)
            user.store.openManageWatchlistsSheet()
            await user.settle()
            if let custom = user.store.watchlists.first(where: { !$0.isAutomatic }) {
                await user.store.beginManageListsRename(listId: custom.id)
                await user.settle()
                audit("ManageLists+Rename", in: root)
                user.store.cancelManageListsRename()
                await user.settle()
            }
            await user.press(.escape)

            // 9. Settings (General, Trading, Privacy + Change PIN, Connection)
            for pane in [SettingsPane.general, .trading, .privacyAndSecurity, .connection] {
                user.store.openSettings(pane: pane)
                let win = try #require(await user.opensWindow("settings"))
                await user.turns(to: win)
                let content = try #require(win.contentView)
                audit("Settings.\(pane)", in: content)
                if pane == .privacyAndSecurity {
                    try await user.click("Change PIN\u{2026}")
                    await user.settle()
                    audit("Settings.ChangePinSheet", in: content)
                    await user.press(.escape)
                }
            }
            await user.press(.escape)
            await user.turns(to: mainWin)

            // 10. Shortcuts Window
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let scWin = try #require(await user.opensWindow("settings.shortcuts"))
            await user.turns(to: scWin)
            audit("ShortcutsWindow", in: try #require(scWin.contentView))
            await user.press(.escape)
            await user.turns(to: mainWin)

            // 11. Lock Screen + Reset Keel
            await user.press("l", .command)
            await user.settle()
            audit("LockScreen", in: root)
            let lockCells = user.controller.lockScreenCoverView.pinCellsView
            if lockCells.cellGlasses.count != 6 || lockCells.cellGlasses.contains(where: { $0.glassBody.isPlain || !containsGlassEffectView($0) }) {
                offenders.append("LockScreen: LockPinCellsView missing 6 live KeelFieldGlassView cells")
            }
            await user.controller.lockScreenCoverView.viewModel.openReset()
            await user.settle()
            audit("LockScreen+ResetKeel", in: root)
            await user.controller.lockScreenCoverView.viewModel.cancelReset()
            await user.type("123456")
            await user.settle()
        }

        #expect(offenders.isEmpty, "Found unglassed or improperly configured fields:\n\(offenders.joined(separator: "\n"))")
    }

    // MARK: - 10. 3x GlassCamera Photography of Every Place (Rest, Caret, Mistake, Disabled; Dark & Light)

    @Test("A148-10: Capture 3x GlassCamera photographs of every place (rest, focused/caret, error, disabled, a11y) in dark and light and verify focus/error rings",
          arguments: [true, false])
    func capture3xGlassCameraOfEveryPlace(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"

        // A. Live real-page captures at 3x via AppUser + GlassCamera
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.store.setTheme(dark ? .dark : .light)
            await user.settle()
            let root = user.controller.workspaceRootView
            root.wantsLayer = true
            user.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

            // 1. Order Window (rest, focused with caret & whole focus ring, mistake with red ring)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let form = user.controller.orderWindowSheetController.formView
            form.onToggleMoreFromIB?()
            await user.settle()

            let orderRest = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(orderRest, view: form, in: root, name: "a148-order-rest-\(mode).png")

            let limitInput = try #require(form.priceField as? NSTextField)
            let limitGlass = try #require(backingFieldGlass(for: limitInput, in: form))
            try await user.click(.view(limitInput))
            await user.settle()
            let orderFocused = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(orderFocused, view: form, in: root, name: "a148-order-focus-\(mode).png")
            assertWholeFocusRing(around: limitGlass, in: root, unfocused: orderRest, focused: orderFocused, label: "OrderWindow(\(mode))")

            await user.press("a", .command)
            await user.type("0")
            await user.press(.return)
            await user.settle()
            let orderError = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(orderError, view: form, in: root, name: "a148-order-error-\(mode).png")
            assertRedErrorRim(on: limitGlass, in: root, pixels: orderError, label: "OrderWindow(\(mode))")
            await user.press(.escape)

            // 2. New Alert (rest, focused, error)
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            await user.settle()
            let alertBody = user.controller.alertWindowSheetController.bodyView
            let alertToken = try #require(findViews(of: AlertNumberTokenView.self, in: alertBody.form.sentence).first)
            let alertRest = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(alertRest, view: alertBody.form, in: root, name: "a148-alert-rest-\(mode).png")

            try await user.click(.view(alertToken.input))
            await user.settle()
            let alertFocus = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(alertFocus, view: alertBody.form, in: root, name: "a148-alert-focus-\(mode).png")
            assertWholeFocusRing(around: alertToken.fieldGlass, in: root, unfocused: alertRest, focused: alertFocus, label: "AlertLevel(\(mode))")

            await user.press("a", .command)
            await user.type("0")
            await user.settle()
            let alertError = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(alertError, view: alertBody.form, in: root, name: "a148-alert-error-\(mode).png")
            assertRedErrorRim(on: alertToken.fieldGlass, in: root, pixels: alertError, label: "AlertLevel(\(mode))")
            await user.press(.escape)

            // 3. Strategy Builder (rest, focused, error)
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            await user.settle()
            let strategy = try #require(findViews(of: StrategyBuilderView.self, in: root).first)
            #expect(await picks(.bullCallSpread, in: strategy, user), "The strategy template never became available")
            let netInput = try #require(findViews(of: NSTextField.self, in: strategy).first)
            let netGlass = try #require(backingFieldGlass(for: netInput, in: strategy))
            let stratRest = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(stratRest, view: strategy, in: root, name: "a148-strategy-rest-\(mode).png")

            try await user.click(.view(netInput))
            await user.settle()
            let stratFocus = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(stratFocus, view: strategy, in: root, name: "a148-strategy-focus-\(mode).png")
            assertWholeFocusRing(around: netGlass, in: root, unfocused: stratRest, focused: stratFocus, label: "StrategyNet(\(mode))")

            await user.press("a", .command)
            await user.type("abc")
            await user.settle()
            let stratError = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(stratError, view: strategy, in: root, name: "a148-strategy-error-\(mode).png")
            assertRedErrorRim(on: netGlass, in: root, pixels: stratError, label: "StrategyNet(\(mode))")

            // 4. Portfolio Inline Cell Editor on selected blue row
            try await user.chooses("View", "Portfolio")
            await user.settle()
            if let pos = user.store.livePositions.first(where: { $0.contract.kind == .stock }) {
                try await user.click(.row(pos.contract.symbol, in: PortfolioTableView.self))
                _ = user.store.beginPortfolioCellEdit(positionId: pos.id, column: .quantity)
                await user.settle()
                let pf = user.controller.portfolioPageViewController.tableView
                let inlineShot = try #require(GlassCamera.photo(root, scale: 3))
                try Self.saveCropped(inlineShot, view: pf, in: root, name: "a148-portfolio-inline-\(mode).png")
                await user.press(.escape)
            }

            // 5. History Date Pickers (rest & focused)
            try await user.chooses("View", "History")
            user.store.tradeHistory.choose(.dates(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31)))
            await user.settle()
            let history = user.controller.historyPageViewController.historyView
            let histRest = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(histRest, view: history, in: root, name: "a148-history-rest-\(mode).png")
            try await user.click(.view(history.firstDay))
            await user.settle()
            let histFocus = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(histFocus, view: history, in: root, name: "a148-history-focus-\(mode).png")
            assertWholeFocusRing(around: history.firstDayGlass, in: root, unfocused: histRest, focused: histFocus, label: "HistoryFirstDay(\(mode))")

            // 6. Note a Problem (focused, corner 14)
            try await user.chooses("Help", "Note a Problem\u{2026}")
            await user.settle()
            let prob = try #require(findViews(of: ProblemSheet.self, in: root).first)
            await user.type("First line inside corner 14 glass")
            await user.settle()
            let probShot = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(probShot, view: prob.body, in: root, name: "a148-problem-\(mode).png")
            await user.press(.escape)

            // 7. Lock Screen PIN cells (2 dots + focused waiting cell + wrong red ring)
            await user.press("l", .command)
            await user.settle()
            let cover = user.controller.lockScreenCoverView
            await user.type("12")
            await user.settle()
            let lockShot = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(lockShot, view: cover.pinCellsView, in: root, pad: 24, name: "a148-lock-pin-\(mode).png")
            await user.type("0000")
            await user.settle()
            let lockErrShot = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(lockErrShot, view: cover.pinCellsView, in: root, pad: 24, name: "a148-lock-pin-error-\(mode).png")
            assertRedErrorRim(on: cover.pinCellsView.cellGlasses[0], in: root, pixels: lockErrShot, label: "LockPinError(\(mode))")
            await user.type("123456")
            await user.settle()

            // 8. Change PIN Sheet (rest, focused, error)
            let mainWin = user.window
            user.store.openSettings(pane: .privacyAndSecurity)
            let settingsWin = try #require(await user.opensWindow("settings"))
            settingsWin.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            await user.turns(to: settingsWin)
            try await user.click("Change PIN\u{2026}")
            await user.settle()
            let settingsContent = try #require(settingsWin.contentView)
            settingsContent.wantsLayer = true
            let pinSheet = try #require(findViews(of: ChangePinSheet.self, in: settingsContent).first)
            try await user.click(.view(pinSheet.newPinField))
            await user.settle()
            let pinFocus = try #require(GlassCamera.photo(settingsContent, scale: 3))
            try Self.saveCropped(pinFocus, view: pinSheet, in: settingsContent, name: "a148-changepin-focus-\(mode).png")
            pinSheet.currentPinField.stringValue = "000000"
            pinSheet.newPinField.stringValue = "654321"
            pinSheet.repeatPinField.stringValue = "654321"
            _ = await pinSheet.submitNow()
            await user.settle()
            let pinErr = try #require(GlassCamera.photo(settingsContent, scale: 3))
            try Self.saveCropped(pinErr, view: pinSheet, in: settingsContent, name: "a148-changepin-error-\(mode).png")
            await user.press(.escape)
            await user.press(.escape)
            await user.turns(to: mainWin)
        }

        // B. Isolated 3x strip for disabled, inactive window behind, Reduce Transparency, Increase Contrast, and Chart buttons
        try GlassStage.withActiveStage {
            let size = NSSize(width: 620, height: 240)
            let win = GlassHiddenWindow(size: size, dark: dark)
            defer { win.finish() }

            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                KeelTheme.default.panel.setFill()
                rect.fill()
            }
            win.contentView = bg

            let restField = KeelTextField(text: "12,345.67", size: .medium, alignment: .right, theme: .default)
            restField.frame = CGRect(x: 20, y: 20, width: 120, height: 24)
            let errField = KeelTextField(text: "0.00", errorText: " ", size: .medium, alignment: .right, theme: .default)
            errField.frame = CGRect(x: 160, y: 20, width: 120, height: 24)
            let offField = KeelTextField(text: "184.19", size: .medium, alignment: .right, isEnabled: false, theme: .default)
            offField.frame = CGRect(x: 300, y: 20, width: 120, height: 24)

            let reducedTheme = KeelTheme(reduceTransparency: true)
            let reducedField = KeelTextField(text: "184.19", size: .medium, alignment: .right, theme: reducedTheme)
            reducedField.frame = CGRect(x: 20, y: 74, width: 120, height: 24)

            let contrastTheme = KeelTheme(increaseContrast: true)
            let contrastField = KeelTextField(text: "184.19", size: .medium, alignment: .right, theme: contrastTheme)
            contrastField.frame = CGRect(x: 160, y: 74, width: 120, height: 24)

            let inactiveTheme = KeelTheme(isWindowInactive: true)
            let inactiveField = KeelTextField(text: "184.19", size: .medium, alignment: .right, theme: inactiveTheme)
            inactiveField.frame = CGRect(x: 300, y: 74, width: 120, height: 24)

            let clearBtn = ChartOverlayGlassButton(theme: .default)
            clearBtn.show(title: "Clear", fontSize: 10, toolTip: "Clear", theme: .default)
            clearBtn.frame = CGRect(x: 20, y: 136, width: 44, height: 16)

            let emptyBtn = ChartOverlayGlassButton(theme: .default)
            emptyBtn.show(title: "Reset Filter", fontSize: 11, toolTip: nil, theme: .default)
            emptyBtn.frame = CGRect(x: 84, y: 134, width: 92, height: 20)

            for v in [restField, errField, offField, reducedField, contrastField, inactiveField, clearBtn, emptyBtn] as [NSView] {
                bg.addSubview(v)
            }
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.3)

            #expect(offField.fieldGlass.glassBody.isPlain)
            #expect(reducedField.fieldGlass.glassBody.isPlain)
            #expect(contrastField.fieldGlass.glassBody.isPlain)
            #expect(!clearBtn.glassBody.isPlain && !emptyBtn.glassBody.isPlain)

            let shot = try #require(GlassCamera.photo(bg, scale: 3))
            try Self.saveCamera(shot, name: "a148-states-and-chart-buttons-\(mode).png")
        }
    }

    // MARK: - 11. Point 5: Order Window Glass Body Count, Open Timing, and Zero Tick Churn

    @Test("A148-11: Measure Order Window glass body count, open time, and verify zero glass churn on price ticks")
    func measureOrderWindowCostAndZeroChurn() async throws {
        func physicalMemoryMB() -> Double {
            var info = rusage_info_v4()
            let rc = withUnsafeMutablePointer(to: &info) { ptr in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
            }
            return rc == 0 ? Double(info.ri_phys_footprint) / (1024.0 * 1024.0) : 0
        }
        func durationMS(_ d: Duration) -> Double {
            Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
        }
        @MainActor func countGlass(in root: NSView) -> (bodies: Int, liveBodies: Int, effects: Int, fieldGlass: Int) {
            var bodies = 0, liveBodies = 0, effects = 0, fieldGlass = 0
            @MainActor func walk(_ v: NSView) {
                guard !v.isHidden else { return }
                if let b = v as? KeelGlassBody {
                    bodies += 1
                    if !b.isPlain { liveBodies += 1 }
                }
                if v is NSGlassEffectView { effects += 1 }
                if v is KeelFieldGlassView { fieldGlass += 1 }
                for sub in v.subviews { walk(sub) }
            }
            walk(root)
            return (bodies, liveBodies, effects, fieldGlass)
        }

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.store.market.settled()

            let t0 = ContinuousClock.now
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.settle()
            let root = user.controller.workspaceRootView
            root.wantsLayer = true
            root.layoutSubtreeIfNeeded()
            root.window?.displayIfNeeded()
            CATransaction.flush()
            _ = GlassCamera.photo(root, scale: 2)
            let openMS = durationMS(ContinuousClock.now - t0)

            let wholeCounts = countGlass(in: root)
            let sheetCounts = countGlass(in: user.controller.orderWindowSheetController.view)

            // Warm up 1 tick, then measure 5 ticks for zero churn on every glass body.
            await user.marketMovesOnce()
            root.layoutSubtreeIfNeeded()
            root.window?.displayIfNeeded()
            CATransaction.flush()

            let bodies = glassBodies(in: root).filter { !$0.isHiddenOrHasHiddenAncestor }
            for b in bodies { b.resetActivityCounters() }

            var appTicks: [Double] = []
            for _ in 0..<5 {
                let tickStart = ContinuousClock.now
                await user.marketMovesOnce()
                root.layoutSubtreeIfNeeded()
                root.window?.displayIfNeeded()
                CATransaction.flush()
                appTicks.append(durationMS(ContinuousClock.now - tickStart))
            }
            let churned = bodies.filter { $0.layoutCount > 0 || $0.moveCount > 0 || $0.drawCount > 0 }.map { b in
                let owner = b.superview.map { String(describing: type(of: $0)) } ?? "nil"
                return "\(owner)(L=\(b.layoutCount),M=\(b.moveCount),D=\(b.drawCount))"
            }
            let avgTick = appTicks.reduce(0, +) / Double(appTicks.count)
            let mem = physicalMemoryMB()
            print(
                "A148-BENCH | OrderWindow-Whole | bodies=\(wholeCounts.bodies) (live=\(wholeCounts.liveBodies), fieldGlass=\(wholeCounts.fieldGlass)) effects=\(wholeCounts.effects) | sheetBodies=\(sheetCounts.bodies) (fieldGlass=\(sheetCounts.fieldGlass)) | open=\(String(format: "%.1f", openMS))ms | appTick=\(String(format: "%.1f", avgTick))ms | mem=\(String(format: "%.1f", mem))MB | churn=\(churned.isEmpty ? "0" : churned.joined(separator: ","))"
            )
            #expect(churned.isEmpty, "OrderWindow glass bodies churned on price ticks: \(churned.joined(separator: ", "))")
            #expect(sheetCounts.fieldGlass >= 2, "OrderWindow sheet should have KeelFieldGlassView behind qty & limit fields")

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
        }
    }

    // MARK: - Second Look (2026-12-25) Tests — Written First, Verified Failing Before Repair

    /// Measures the vertical center of rendered glyph/dot/caret ink inside `glass` in a 3x `GlassCamera` photo.
    /// Computes the median per-column ink midpoint across columns containing ink so tall punctuation (like `/` in a date)
    /// cannot mask a vertical shift of the digits themselves.
    private func measuredInkCenterY(
        inside glass: NSView,
        in container: NSView,
        pixels: GlassPixels,
        horizontalInset: CGFloat = 10,
        verticalRimGuard: CGFloat = 2.5,
        threshold: Double = 32.0
    ) -> (inkCenterY: CGFloat, capsuleMidY: CGFloat, inkMinY: CGFloat, inkMaxY: CGFloat)? {
        let f = glass.convert(glass.bounds, to: container)
        let x0 = max(0, Int(((f.minX + horizontalInset) * pixels.scale).rounded(.up)))
        let x1 = min(pixels.width, Int(((f.maxX - horizontalInset) * pixels.scale).rounded(.down)))
        let y0 = max(0, Int(((f.minY + verticalRimGuard) * pixels.scale).rounded(.up)))
        let y1 = min(pixels.height, Int(((f.maxY - verticalRimGuard) * pixels.scale).rounded(.down)))
        guard x1 > x0, y1 > y0 else { return nil }

        // Estimate capsule glass interior fill using the median pixel of a horizontal band right inside the top/bottom guard.
        var bgR: [Double] = [], bgG: [Double] = [], bgB: [Double] = []
        for y in [y0, y1 - 1] {
            for x in stride(from: x0, to: x1, by: max(1, (x1 - x0) / 30)) {
                let c = pixels.pixelColor(x: x, y: y)
                bgR.append(c.r); bgG.append(c.g); bgB.append(c.b)
            }
        }
        guard !bgR.isEmpty else { return nil }
        bgR.sort(); bgG.sort(); bgB.sort()
        let base = (r: bgR[bgR.count / 2], g: bgG[bgG.count / 2], b: bgB[bgB.count / 2])

        var minInkPx = Int.max
        var maxInkPx = Int.min
        var colMids: [CGFloat] = []
        for x in x0..<x1 {
            var cMin = Int.max
            var cMax = Int.min
            for y in y0..<y1 {
                let c = pixels.pixelColor(x: x, y: y)
                let dist = max(abs(c.r - base.r), abs(c.g - base.g), abs(c.b - base.b))
                if dist >= threshold {
                    if y < cMin { cMin = y }
                    if y > cMax { cMax = y }
                }
            }
            if cMin <= cMax {
                if cMin < minInkPx { minInkPx = cMin }
                if cMax > maxInkPx { maxInkPx = cMax }
                colMids.append((CGFloat(cMin + cMax) * 0.5 + 0.5) / pixels.scale)
            }
        }
        guard !colMids.isEmpty else { return nil }
        colMids.sort()
        let medianMid = colMids[colMids.count / 2]
        let inkMinY = (CGFloat(minInkPx) + 0.5) / pixels.scale
        let inkMaxY = (CGFloat(maxInkPx) + 0.5) / pixels.scale
        return (medianMid, f.midY, inkMinY, inkMaxY)
    }

    @Test("A148-12 (SL-1): Portfolio inline cell editor focus ring stands out against the blue chosen row in dark AND light, and toggling isOnSelectedRow redraws overlayView",
          arguments: [true, false])
    func portfolioInlineFocusRingOnChosenRow(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.store.setTheme(dark ? .dark : .light)
            await user.settle()
            let root = user.controller.workspaceRootView
            root.wantsLayer = true
            user.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

            try await user.chooses("View", "Portfolio")
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            let firstPos = try #require(user.store.livePositions.first { $0.contract.kind == .stock })
            try await user.click(.row(firstPos.contract.symbol, in: PortfolioTableView.self))
            await user.settle()

            let unfocused = try #require(GlassCamera.photo(root, scale: 3))

            #expect(user.store.beginPortfolioCellEdit(positionId: firstPos.id, column: .quantity))
            await user.settle()
            let cellInput = try #require(findViews(of: NSTextField.self, in: table).first { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor })
            let cellGlass = try #require(backingFieldGlass(for: cellInput, in: table))
            #expect(cellGlass.isOnSelectedRow && cellGlass.isFocused)

            let focused = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(focused, view: table, in: root, name: "a148-sl1-portfolio-inline-\(mode).png")
            assertWholeFocusRing(around: cellGlass, in: root, unfocused: unfocused, focused: focused, label: "PortfolioInlineChosenRow(\(mode))")

            // Toggling `isOnSelectedRow` while focused must redraw `overlayView` so the ring visibly switches color.
            cellGlass.isOnSelectedRow = false
            await user.settle()
            let toggled = try #require(GlassCamera.photo(root, scale: 3))
            let boxInRoot = cellGlass.convert(cellGlass.bounds, to: root)
            let topRing = CGRect(x: boxInRoot.minX + 10, y: boxInRoot.minY - 4, width: max(8, boxInRoot.width - 20), height: 3)
            let toggleDiff = focused.maxDifference(from: toggled, in: topRing)
            #expect(toggleDiff >= 15.0, "Changing isOnSelectedRow must redraw overlayView focus ring (diff=\(toggleDiff))")
            cellGlass.isOnSelectedRow = true

            await user.press(.escape)
            await user.settle()
        }
    }

    @Test("A148-13 (SL-2): Clicking chart Clear glass button does not steal keyboard focus from the chart and arrow keys keep working")
    func chartClearGlassButtonKeepsKeyboardOnChart() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.settle()

            let canvas = try #require(findViews(of: ChartCanvasView.self, in: user.controller.tradePageViewController.view).first)
            // Draw a ruler so Clear button appears.
            try await user.click("Measure")
            try await user.click(.row("Ruler"))
            let plot = canvas.currentLayout.frame.plot
            let start = Spot.view(canvas).part(
                CGFloat(plot.minX + 60) / canvas.bounds.width,
                CGFloat((plot.minY + plot.maxY) * 0.5) / canvas.bounds.height
            )
            try await user.holdMouse(on: start)
            await user.dragPointer(by: CGVector(dx: 120, dy: 40))
            await user.letGo()
            await user.settle()

            let clearBtn = try #require(findViews(of: ChartOverlayGlassButton.self, in: canvas).first)
            #expect(!clearBtn.isHidden)

            // Give the chart keyboard focus and verify arrow keys move its crosshair before clicking Clear.
            canvas.takeKeyboard()
            await user.settle()
            #expect(user.keyboardOwner.responder === canvas, "Chart must own the keyboard before clicking Clear")
            await user.press(.left)
            await user.settle()
            let crosshairBefore = try #require(canvas.model.crosshair, "Arrow key must move chart crosshair while chart has keyboard")

            // During real click delivery (`KeelPointer.deliverClick`), ChartOverlayGlassButton must refuse first responder
            // (`!isBeingClicked`), just like KeelButton, while still accepting Tab when not being clicked.
            let clearCenterInWin = clearBtn.convert(CGPoint(x: clearBtn.bounds.midX, y: clearBtn.bounds.midY), to: nil)
            if let downEv = NSEvent.mouseEvent(
                with: .leftMouseDown, location: clearCenterInWin, modifierFlags: [], timestamp: 0,
                windowNumber: user.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) {
                var acceptedDuringClick = true
                KeelPointer.deliverClick(downEv, in: user.window) {
                    acceptedDuringClick = clearBtn.acceptsFirstResponder
                }
                #expect(!acceptedDuringClick, "ChartOverlayGlassButton.acceptsFirstResponder must be false while isBeingClicked")
            }

            // Real mouse press + release on Clear: must NEVER steal first responder even while mouse is held down,
            // removes the ruler on release, leaves the keyboard on the chart, and arrow keys still work.
            try await user.holdMouse(on: .view(clearBtn))
            #expect(user.keyboardOwner.responder === canvas, "Pressing Clear must not steal first responder from the chart (got \(String(describing: user.keyboardOwner.responder)))")
            await user.letGo()
            await user.settle()
            #expect(canvas.model.toolOverlay == nil && clearBtn.isHidden)
            #expect(user.keyboardOwner.responder === canvas, "Clicking Clear must leave the keyboard on the chart (got \(String(describing: user.keyboardOwner.responder)))")

            await user.press(.left)
            await user.settle()
            let crosshairAfter = try #require(canvas.model.crosshair, "Arrow key must still work on the chart after clicking Clear")
            #expect(crosshairAfter != crosshairBefore, "Arrow key after clicking Clear must advance the chart crosshair")

            // Empty-chart glass button (both live glass and Reduce Transparency, where hitTest lands directly on ChartOverlayGlassButton)
            // must NEVER steal keyboard focus when clicked via KeelPointer.deliverClick.
            let win = user.window
            let saved = win.firstResponder
            for reduced in [false, true] {
                var emptyModel = ChartCanvasModel()
                emptyModel.emptyState = ChartEmptyStateSpec(message: "No bars.", actionTitle: "Reset")
                let emptyTheme = KeelTheme(reduceTransparency: reduced)
                let emptyCanvas = ChartCanvasView(frame: CGRect(x: 20, y: 20, width: 320, height: 180), model: emptyModel, style: .full, theme: emptyTheme)
                var emptyClicked = false
                emptyCanvas.onEmptyStateAction = { emptyClicked = true }
                user.controller.workspaceRootView.addSubview(emptyCanvas)
                defer { emptyCanvas.removeFromSuperview() }
                emptyCanvas.layoutSubtreeIfNeeded()
                await user.settle()
                let emptyBtn = try #require(findViews(of: ChartOverlayGlassButton.self, in: emptyCanvas).first)
                emptyCanvas.takeKeyboard()
                await user.settle()
                #expect(user.keyboardOwner.responder === emptyCanvas)
                try await user.click(.view(emptyBtn))
                await user.settle()
                #expect(emptyClicked)
                #expect(user.keyboardOwner.responder === emptyCanvas, "Clicking empty-chart glass button (reduceTransparency=\(reduced)) must not steal keyboard from chart (got \(String(describing: user.keyboardOwner.responder)))")
                #expect(emptyBtn.acceptsFirstResponder, "Tab must still be able to reach ChartOverlayGlassButton when not being clicked")
            }
            if let saved { win.makeFirstResponder(saved) }
        }
    }

    @Test("A148-14 (SL-3): Focus ring and typed text survive theme transitions (window inactive/active, dark/light, Increase Contrast) and card growth across Change PIN and all page-drawn fields")
    func focusRingAndTextSurviveThemeAndResize() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let mainWin = user.window

            // 1. Change PIN (3 secure fields)
            user.store.openSettings(pane: .privacyAndSecurity)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            try await user.click("Change PIN\u{2026}")
            await user.settle()
            let settingsContent = try #require(settingsWin.contentView)
            let pinSheet = try #require(findViews(of: ChangePinSheet.self, in: settingsContent).first)

            try await user.click(.view(pinSheet.newPinField))
            await user.type("6543")
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543")

            // Window goes behind and comes back
            pinSheet.theme = KeelTheme(isWindowInactive: true)
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text when window went inactive")
            pinSheet.theme = .default
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text when window returned active")

            // Dark -> Light -> Dark
            try await user.store.setTheme(.light)
            settingsWin.appearance = NSAppearance(named: .aqua)
            pinSheet.theme = KeelTheme(increaseContrast: false)
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text on dark->light")
            try await user.store.setTheme(.dark)
            settingsWin.appearance = NSAppearance(named: .darkAqua)
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text on light->dark")

            // Increase Contrast on & off, plus text-size / width change that calls setFrameSize & font update on the secure field
            pinSheet.theme = KeelTheme(increaseContrast: true)
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text on Increase Contrast")
            pinSheet.theme = .default
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text after Increase Contrast off")

            // Window goes behind (another window becomes key) and comes back
            await user.turns(to: mainWin)
            await user.settle()
            await user.turns(to: settingsWin)
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text when Settings window returned to front")

            // Text-size change (updates font & field height while editing)
            try await user.store.changeSetting(.textSize(.large))
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text on text-size change")
            try await user.store.changeSetting(.textSize(.default))
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text after returning text-size")

            // Field size / font change while editing (e.g. text-size step change)
            let savedFieldSize = pinSheet.newPinField.frame.size
            pinSheet.newPinField.setFrameSize(CGSize(width: savedFieldSize.width - 6, height: savedFieldSize.height))
            pinSheet.newPinField.setFrameSize(savedFieldSize)
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text on setFrameSize")

            // Card grows by its error message while focused, then typing one more character must append without losing "6543"!
            var grownForm = pinSheet.form
            grownForm.message = "PIN must be 6 characters."
            pinSheet.form = grownForm
            pinSheet.layoutSubtreeIfNeeded()
            await user.settle()
            #expect(pinSheet.newPinGlass.isFocused && pinSheet.newPinField.stringValue == "6543", "Change PIN lost focus ring or text when card grew for error message")
            #expect(!pinSheet.currentPinGlass.isFocused && !pinSheet.repeatPinGlass.isFocused)
            await user.type("9")
            await user.settle()
            #expect(pinSheet.newPinField.stringValue == "65439", "Change PIN reset selection during theme/resize and overwrote typed digits (got '\(pinSheet.newPinField.stringValue)')")
            #expect(pinSheet.newPinGlass.isFocused)

            // Tabbing away clears ring on newPinField and moves it to repeatPinField
            await user.press(.tab)
            await user.settle()
            #expect(!pinSheet.newPinGlass.isFocused && pinSheet.repeatPinGlass.isFocused, "Tab must move focus ring cleanly to repeatPinField")

            await user.press(.escape)
            await user.press(.escape)
            await user.turns(to: mainWin)

            // Helper to exercise inactive/active, dark/light, Increase Contrast on any page-drawn field
            @MainActor func verifyThemeSurvival(
                field: NSTextField,
                glass: KeelFieldGlassView,
                expectedText: String,
                applyTheme: (KeelTheme) -> Void,
                label: String
            ) async throws {
                #expect(glass.isFocused && field.stringValue == expectedText, "\(label): precondition failed")
                applyTheme(KeelTheme(isWindowInactive: true))
                await user.settle()
                #expect(glass.isFocused && field.stringValue == expectedText, "\(label): failed on window inactive")
                applyTheme(.default)
                await user.settle()
                #expect(glass.isFocused && field.stringValue == expectedText, "\(label): failed on window active")
                try await user.store.setTheme(.light)
                mainWin.appearance = NSAppearance(named: .aqua)
                applyTheme(KeelTheme(increaseContrast: false))
                await user.settle()
                #expect(glass.isFocused && field.stringValue == expectedText, "\(label): failed on dark->light")
                try await user.store.setTheme(.dark)
                mainWin.appearance = NSAppearance(named: .darkAqua)
                applyTheme(KeelTheme(increaseContrast: true))
                await user.settle()
                #expect(glass.isFocused && field.stringValue == expectedText, "\(label): failed on Increase Contrast")
                applyTheme(.default)
                await user.settle()
                #expect(glass.isFocused && field.stringValue == expectedText, "\(label): failed after Increase Contrast off")
                // Typing one more character must append at the caret rather than replacing selected-all text.
                await user.type("1")
                await user.settle()
                #expect(field.stringValue == expectedText + "1", "\(label): theme transitions reset selection and lost typed characters (got '\(field.stringValue)')")
                #expect(glass.isFocused, "\(label): ring lost after continuing to type")
            }

            // 2. Order window field
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let orderForm = user.controller.orderWindowSheetController.formView
            let limitInput = try #require(orderForm.priceField as? NSTextField)
            let limitGlass = try #require(backingFieldGlass(for: limitInput, in: orderForm))
            try await user.click(.view(limitInput))
            await user.press("a", .command)
            await user.type("185.2")
            await user.settle()
            try await verifyThemeSurvival(field: limitInput, glass: limitGlass, expectedText: "185.2", applyTheme: { orderForm.theme = $0 }, label: "OrderWindow")
            await user.press(.escape)

            // 3. New Alert sentence level
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            await user.settle()
            let alertBody = user.controller.alertWindowSheetController.bodyView
            let alertToken = try #require(findViews(of: AlertNumberTokenView.self, in: alertBody.form.sentence).first)
            try await user.click(.view(alertToken.input))
            await user.press("a", .command)
            await user.type("192.5")
            await user.settle()
            try await verifyThemeSurvival(field: alertToken.input, glass: alertToken.fieldGlass, expectedText: "192.5", applyTheme: { alertBody.theme = $0 }, label: "AlertLevel")
            await user.press(.escape)

            // 4. Strategy builder net price
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            await user.settle()
            let strategy = try #require(findViews(of: StrategyBuilderView.self, in: user.controller.workspaceRootView).first)
            #expect(await picks(.bullCallSpread, in: strategy, user), "The strategy template never became available")
            let netInput = try #require(findViews(of: NSTextField.self, in: strategy).first)
            let netGlass = try #require(backingFieldGlass(for: netInput, in: strategy))
            try await user.click(.view(netInput))
            await user.press("a", .command)
            await user.type("2.45")
            await user.settle()
            try await verifyThemeSurvival(field: netInput, glass: netGlass, expectedText: "2.45", applyTheme: { strategy.theme = $0 }, label: "StrategyNet")

            // 5. Portfolio inline cell editor
            try await user.chooses("View", "Portfolio")
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            let pos = try #require(user.store.livePositions.first { $0.contract.kind == .stock })
            try await user.click(.row(pos.contract.symbol, in: PortfolioTableView.self))
            #expect(user.store.beginPortfolioCellEdit(positionId: pos.id, column: .quantity))
            await user.settle()
            let cellInput = try #require(findViews(of: NSTextField.self, in: table).first { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor })
            let cellGlass = try #require(backingFieldGlass(for: cellInput, in: table))
            await user.press("a", .command)
            await user.type("750")
            await user.settle()
            try await verifyThemeSurvival(field: cellInput, glass: cellGlass, expectedText: "750", applyTheme: { table.theme = $0 }, label: "PortfolioInline")
            await user.press(.escape)
        }
    }

    @Test("A148-15 (SL-4): History date digits and Change PIN dots & caret are vertically centered within 0.5 pt of their capsule midlines at 3x GlassCamera",
          arguments: [true, false])
    func verticalCenteringOfHistoryDatesAndChangePin(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.store.setTheme(dark ? .dark : .light)
            await user.settle()
            let mainWin = user.window
            mainWin.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let root = user.controller.workspaceRootView
            root.wantsLayer = true

            // 1. History date pickers (firstDay & lastDay)
            try await user.chooses("View", "History")
            user.store.tradeHistory.choose(.dates(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31)))
            await user.settle()
            let history = user.controller.historyPageViewController.historyView
            let histShot = try #require(GlassCamera.photo(root, scale: 3))
            try Self.saveCropped(histShot, view: history.firstDayGlass, in: root, pad: 16, name: "a148-sl4-history-date-\(mode).png")

            // Also measure the neighboring "Chosen Dates" button so History date ink matches the buttons beside it.
            if let btnM = measuredInkCenterY(inside: history.periodButton, in: root, pixels: histShot, horizontalInset: 10, verticalRimGuard: 3.0) {
                let btnDelta = btnM.inkCenterY - btnM.capsuleMidY
                print("A148-SL4 | History.periodButton(\(mode)) | inkCenterY=\(String(format: "%.2f", btnM.inkCenterY)) capsuleMidY=\(String(format: "%.2f", btnM.capsuleMidY)) delta=\(String(format: "%+.2f", btnDelta))pt")
            }

            for (name, glass) in [("History.firstDay", history.firstDayGlass), ("History.lastDay", history.lastDayGlass)] {
                let m = try #require(measuredInkCenterY(inside: glass, in: root, pixels: histShot), "\(name)(\(mode)): no ink pixels detected")
                let delta = m.inkCenterY - m.capsuleMidY
                print("A148-SL4 | \(name)(\(mode)) | inkCenterY=\(String(format: "%.2f", m.inkCenterY)) capsuleMidY=\(String(format: "%.2f", m.capsuleMidY)) delta=\(String(format: "%+.2f", delta))pt")
                #expect(abs(delta) <= 0.5, "\(name)(\(mode)) ink off-center by \(String(format: "%+.2f", delta)) pt (limit ±0.5 pt)")
            }

            // 2. Change PIN dots (filled secure field) and caret (focused empty secure field)
            user.store.openSettings(pane: .privacyAndSecurity)
            let settingsWin = try #require(await user.opensWindow("settings"))
            settingsWin.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            await user.turns(to: settingsWin)
            try await user.click("Change PIN\u{2026}")
            await user.settle()
            let settingsContent = try #require(settingsWin.contentView)
            settingsContent.wantsLayer = true
            let pinSheet = try #require(findViews(of: ChangePinSheet.self, in: settingsContent).first)

            pinSheet.newPinField.stringValue = "123456"
            try await user.click(.view(pinSheet.currentPinField))
            await user.settle()
            let pinShot = try #require(GlassCamera.photo(settingsContent, scale: 3))
            try Self.saveCropped(pinShot, view: pinSheet, in: settingsContent, pad: 8, name: "a148-sl4-changepin-\(mode).png")

            let dotsM = try #require(measuredInkCenterY(inside: pinSheet.newPinGlass, in: settingsContent, pixels: pinShot), "ChangePin.dots(\(mode)): no dot ink detected")
            let dotsDelta = dotsM.inkCenterY - dotsM.capsuleMidY
            print("A148-SL4 | ChangePin.dots(\(mode)) | inkCenterY=\(String(format: "%.2f", dotsM.inkCenterY)) capsuleMidY=\(String(format: "%.2f", dotsM.capsuleMidY)) delta=\(String(format: "%+.2f", dotsDelta))pt")
            #expect(abs(dotsDelta) <= 0.5, "ChangePin.dots(\(mode)) off-center by \(String(format: "%+.2f", dotsDelta)) pt (limit ±0.5 pt)")

            let caretM = try #require(measuredInkCenterY(inside: pinSheet.currentPinGlass, in: settingsContent, pixels: pinShot, horizontalInset: 8, verticalRimGuard: 2.0, threshold: 25.0), "ChangePin.caret(\(mode)): no caret ink detected")
            let caretDelta = caretM.inkCenterY - caretM.capsuleMidY
            print("A148-SL4 | ChangePin.caret(\(mode)) | inkCenterY=\(String(format: "%.2f", caretM.inkCenterY)) capsuleMidY=\(String(format: "%.2f", caretM.capsuleMidY)) delta=\(String(format: "%+.2f", caretDelta))pt")
            #expect(abs(caretDelta) <= 0.5, "ChangePin.caret(\(mode)) off-center by \(String(format: "%+.2f", caretDelta)) pt (limit ±0.5 pt)")

            await user.press(.escape)
            await user.press(.escape)
            await user.turns(to: mainWin)
        }
    }

    @Test("A148-16 (SL-5): Strategy builder in English and Chinese at narrowest width with an always-showing scroller cuts no name and keeps every control inside the card",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func strategyNarrowAlwaysScrollerNoTruncation(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        let langTag = language == .english ? "en" : "zh"

        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            try await user.click(.named(user.store.localizer.string("trade.options")))
            await user.settle()

            let strategy = try #require(findViews(of: StrategyBuilderView.self, in: user.controller.workspaceRootView).first)
            // Iron condor shows "Net credit" / "\u{51C0}\u{6536}\u{5165}" (longest net label) and "Time in force" / "\u{6709}\u{6548}\u{671F}".
            #expect(await picks(.ironCondor, in: strategy, user))

            // Force a short pane height so footView scrolls inside scrollView, AND force legacy always-showing vertical scroller (15 pt).
            if let sv = findViews(of: NSScrollView.self, in: strategy).first {
                sv.scrollerStyle = .legacy
                sv.autohidesScrollers = false
                sv.hasVerticalScroller = true
            }
            let savedFrame = strategy.frame
            defer {
                strategy.frame = savedFrame
                strategy.layoutSubtreeIfNeeded()
            }
            strategy.frame = CGRect(x: savedFrame.minX, y: savedFrame.minY, width: StrategyBuilderView.paneWidth, height: 320)
            strategy.needsLayout = true
            strategy.layoutSubtreeIfNeeded()
            await user.settle()

            let netField = try #require(findViews(of: NSTextField.self, in: strategy).first)
            let netGlass = try #require(backingFieldGlass(for: netField, in: strategy))
            let foot = try #require(strategy.pricePickControl.superview)

            // Scroll foot into view so the 3x GlassCamera photograph shows the live narrow Strategy card.
            foot.scrollToVisible(foot.bounds)
            strategy.layoutSubtreeIfNeeded()
            await user.settle()
            let root = user.controller.workspaceRootView
            root.wantsLayer = true
            if let shot = GlassCamera.photo(root, scale: 3) {
                try Self.saveCropped(shot, view: foot, in: root, pad: 8, name: "a148-sl5-strategy-narrow-\(langTag).png")
            }

            // Verify every control fits completely inside the net card (card = foot.bounds inset by 10, inner = inset by 20)
            // without shrinking pricePickControl or netGlass below their needed widths.
            let cardInnerMinX: CGFloat = 20
            let cardInnerMaxX = foot.bounds.width - 20
            let picksFrame = strategy.pricePickControl.frame
            let tifFrame = strategy.tifControl.frame
            let netFrame = netGlass.convert(netGlass.bounds, to: foot)

            #expect(netFrame.width >= 92.0 - 0.5, "Strategy(\(langTag)): net field shrunk to \(netFrame.width) < 92")
            #expect(netFrame.minX >= cardInnerMinX - 0.5 && netFrame.maxX <= cardInnerMaxX + 0.5,
                    "Strategy(\(langTag)): net field \(netFrame) leaves card inner [\(cardInnerMinX), \(cardInnerMaxX)]")
            #expect(picksFrame.width >= strategy.pricePickControl.intrinsicContentSize.width - 0.5,
                    "Strategy(\(langTag)): Bid|Mid|Ask shrunk to \(picksFrame.width) < intrinsic \(strategy.pricePickControl.intrinsicContentSize.width)")
            #expect(picksFrame.minX >= cardInnerMinX - 0.5 && picksFrame.maxX <= cardInnerMaxX + 0.5,
                    "Strategy(\(langTag)): Bid|Mid|Ask \(picksFrame) leaves card inner [\(cardInnerMinX), \(cardInnerMaxX)]")
            #expect(tifFrame.minX >= cardInnerMinX - 0.5 && tifFrame.maxX <= cardInnerMaxX + 0.5,
                    "Strategy(\(langTag)): TIF \(tifFrame) leaves card inner [\(cardInnerMinX), \(cardInnerMaxX)]")
            #expect(!netFrame.intersects(picksFrame) && !netFrame.intersects(tifFrame),
                    "Strategy(\(langTag)): controls overlap (net=\(netFrame), picks=\(picksFrame), tif=\(tifFrame))")

            // Verify neither Net credit/debit nor Time in force is cut in drawn output.
            let tifTitle = user.store.localizer.string("options.ui.timeInForce")
            let netTitle = strategy.builder.net.label
            let drawn = user.drawnTexts(in: foot)
            for expected in [netTitle, tifTitle] {
                let match = try #require(drawn.first { $0.text == expected }, "Strategy(\(langTag)): label '\(expected)' was not drawn (got \(drawn.map(\.text)))")
                print("A148-SL5 | \(langTag) | '\(expected)' needed=\(String(format: "%.1f", match.neededSize.width))pt avail=\(String(format: "%.1f", match.availableSize.width))pt (footW=\(foot.bounds.width), picksW=\(picksFrame.width)/\(strategy.pricePickControl.intrinsicContentSize.width))")
                #expect(match.availableSize.width >= match.neededSize.width - 0.5, "Strategy(\(langTag)): label '\(expected)' cut (avail=\(match.availableSize.width) < needed=\(match.neededSize.width))")
            }
        }
    }
}
