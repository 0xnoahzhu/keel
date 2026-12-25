import AppKit
import QuartzCore
import Testing
@testable import KeelUI

/// Step A133 unit & hidden-window tests for the shared Step 2 Liquid Glass controls:
/// `KeelTabBar`, `KeelSegmentedControl` (`.content` & `.tabs`), `KeelSwitch`, `KeelPullDownButton`,
/// `KeelButton` / `KeelIconButton` glass stub, and `ChartFitButton`.
@Suite("KeelUI A133: Glass of Tabs, Segments, Switches, Pull-Downs and Fit", .serialized)
@MainActor
struct GlassControlsStep2Tests {
    private func makeWindow(hosting view: NSView, size: CGSize = CGSize(width: 520, height: 140)) -> NSWindow {
        OffscreenRenderer.prepareHeadlessApplication()
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSView(frame: CGRect(origin: .zero, size: size))
        window.contentView = host
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func glassBodies(in view: NSView) -> [KeelGlassBody] {
        var found: [KeelGlassBody] = []
        if let body = view as? KeelGlassBody { found.append(body) }
        for child in view.subviews { found.append(contentsOf: glassBodies(in: child)) }
        return found
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at pointInView: CGPoint,
        in view: NSView,
        window: NSWindow
    ) throws -> NSEvent {
        let loc = view.convert(pointInView, to: nil)
        return try #require(NSEvent.mouseEvent(
            with: type,
            location: loc,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }

    private func keyEvent(keyCode: UInt16, window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    // MARK: - KeelTabBar

    @Test("KeelTabBar uses live glass in a window, turns plain in all plain cases, glides like a drop, respects Reduce Motion, and puts without flying in after view switch")
    func tabBarGlassPlainAndMotion() throws {
        var selected: [String] = []
        let tabs = KeelTabBar(
            tabs: [
                KeelTabItem(id: "positions", title: "Positions", countText: "8"),
                KeelTabItem(id: "orders", title: "Orders", countText: "4"),
                KeelTabItem(id: "filled", title: "Filled", countText: "3"),
                KeelTabItem(id: "cancelled", title: "Cancelled", countText: "2")
            ],
            selectedTabId: "positions",
            style: .content,
            theme: .default
        ) { selected.append($0) }
        tabs.frame = CGRect(origin: CGPoint(x: 20, y: 40), size: tabs.intrinsicContentSize)
        tabs.layoutSubtreeIfNeeded()

        // Plain when detached from a window.
        #expect(tabs.bar.isPlain)
        #expect(tabs.lens.isPlain)
        #expect(tabs.bar.cornerRadius == nil)
        #expect(tabs.bar.frame == tabs.bounds)

        // Renders cleanly offscreen without a window.
        let offscreen = try OffscreenRenderer.renderBitmap(view: tabs, size: tabs.bounds.size, appearance: .darkAqua, scale: 2)
        #expect(!OffscreenRenderer.inspect(bitmap: offscreen).isBlank)

        // Live glass inside a hidden window.
        let window = makeWindow(hosting: tabs)
        defer { window.close() }
        tabs.layoutSubtreeIfNeeded()
        #expect(!tabs.bar.isPlain)
        #expect(!tabs.lens.isPlain)
        #expect(tabs.bar.frame == tabs.bounds)

        let frames = tabs.tabFrames()
        #expect(abs(tabs.lens.place.middle - frames[0].midX) < 0.5)
        #expect(abs(tabs.lens.place.width - frames[0].width) < 0.5)

        // Plain in the remaining plain states: onGlass, reduceTransparency, increaseContrast.
        tabs.theme = KeelTheme.default.onGlass
        #expect(tabs.bar.isPlain && tabs.lens.isPlain)
        tabs.theme = KeelTheme(reduceTransparency: true)
        #expect(tabs.bar.isPlain && tabs.lens.isPlain)
        tabs.theme = KeelTheme(increaseContrast: true)
        #expect(tabs.bar.isPlain && tabs.lens.isPlain)

        // Restore live glass with motion enabled.
        tabs.theme = KeelTheme(reduceMotion: false)
        #expect(!tabs.bar.isPlain && !tabs.lens.isPlain)

        // Clicking the middle of tab 2 hits KeelTabBar, fires onSelectTab, and glides the lens there.
        let mid2 = CGPoint(x: frames[2].midX, y: frames[2].midY)
        let hit = tabs.hitTest(tabs.convert(mid2, to: tabs.superview))
        #expect(hit === tabs)
        tabs.mouseDown(with: try mouseEvent(.leftMouseDown, at: mid2, in: tabs, window: window))
        tabs.mouseUp(with: try mouseEvent(.leftMouseUp, at: mid2, in: tabs, window: window))
        #expect(tabs.selectedTabId == "filled")
        #expect(selected == ["filled"])
        #expect(abs(tabs.lens.place.middle - frames[2].midX) < 0.5)
        #expect(tabs.lens.layer?.animation(forKey: "keel.drop") != nil)

        // Arrow key moves lens to the next tab.
        tabs.keyDown(with: try keyEvent(keyCode: 124, window: window))
        #expect(tabs.selectedTabId == "cancelled")
        #expect(abs(tabs.lens.place.middle - frames[3].midX) < 0.5)

        // Reduce Motion puts the lens down immediately with no glide animation.
        tabs.theme = KeelTheme(reduceMotion: true)
        _ = tabs.selectTab(id: "orders")
        #expect(abs(tabs.lens.place.middle - frames[1].midX) < 0.5)
        #expect(tabs.lens.placeNow == tabs.lens.place)
        #expect(tabs.lens.layer?.animation(forKey: "keel.drop") == nil)

        // Switching between hidden/revealed views showing the same tab row sets the lens via `put` without flying in.
        tabs.theme = KeelTheme(reduceMotion: false)
        tabs.isHidden = true
        tabs.viewDidHide()
        tabs.selectedTabId = "positions"
        tabs.isHidden = false
        tabs.layoutSubtreeIfNeeded()
        #expect(abs(tabs.lens.place.middle - frames[0].midX) < 0.5)
        #expect(tabs.lens.layer?.animation(forKey: "keel.drop") == nil)
    }

    // MARK: - KeelSegmentedControl (.content & .tabs)

    @Test("KeelSegmentedControl chooses on release, follows drag, cancels beyond 32 pt vertically, keeps keyboard immediate, and supports .tabs glass")
    func segmentedControlDragCancelAndTabsStyle() throws {
        var picked: [String] = []
        let seg = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "all", title: "All"),
                KeelSegmentItem(id: "stocks", title: "Stocks"),
                KeelSegmentItem(id: "options", title: "Options")
            ],
            selectedId: "all",
            visualStyle: .content,
            size: .small,
            theme: .default
        ) { picked.append($0) }
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 50), size: seg.intrinsicContentSize)
        let window = makeWindow(hosting: seg)
        defer { window.close() }
        seg.layoutSubtreeIfNeeded()

        let rects = seg.cellRects()
        #expect(rects.count == 3)
        #expect(seg.lens.alphaValue == 0)
        #expect(!seg.lens.isPlain)

        // Press on segment 1 does NOT choose yet; lens becomes visible while held.
        let p1 = CGPoint(x: rects[1].midX, y: rects[1].midY)
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: p1, in: seg, window: window))
        #expect(seg.selectedId == "all")
        #expect(picked.isEmpty)
        #expect(seg.lens.alphaValue > 0.9)

        // Drag to segment 2 and release -> chooses "options".
        let p2 = CGPoint(x: rects[2].midX, y: rects[2].midY)
        seg.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: p2, in: seg, window: window))
        #expect(abs(seg.lens.place.middle - rects[2].midX) < 2)
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: p2, in: seg, window: window))
        #expect(seg.selectedId == "options")
        #expect(picked == ["options"])
        #expect(seg.lens.alphaValue == 0)

        // Drag from segment 2 to segment 0, then release 40 pt above (> 32 pt) -> returns home, nothing changes.
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: p2, in: seg, window: window))
        seg.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: CGPoint(x: rects[0].midX, y: rects[0].midY), in: seg, window: window))
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: CGPoint(x: rects[0].midX, y: seg.bounds.minY - 40), in: seg, window: window))
        #expect(seg.selectedId == "options")
        #expect(picked == ["options"])
        #expect(abs(seg.lens.place.middle - rects[2].midX) < 1)

        // Same when releasing 40 pt below (> 32 pt).
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: p2, in: seg, window: window))
        seg.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: CGPoint(x: rects[0].midX, y: rects[0].midY), in: seg, window: window))
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: CGPoint(x: rects[0].midX, y: seg.bounds.maxY + 40), in: seg, window: window))
        #expect(seg.selectedId == "options")
        #expect(picked == ["options"])

        // Keyboard arrow still chooses immediately.
        seg.keyDown(with: try keyEvent(keyCode: 123, window: window))
        #expect(seg.selectedId == "stocks")
        #expect(picked == ["options", "stocks"])

        // `.tabs` look: glass bar + live glass lens at rest, plain in plain states and when disabled.
        var tfPicked: [String] = []
        let tf = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "1m", title: "1m"),
                KeelSegmentItem(id: "5m", title: "5m"),
                KeelSegmentItem(id: "1d", title: "1D")
            ],
            selectedId: "5m",
            visualStyle: .tabs,
            size: .small,
            theme: .default
        ) { tfPicked.append($0) }
        tf.frame = CGRect(origin: CGPoint(x: 20, y: 10), size: tf.intrinsicContentSize)
        #expect(tf.glassBar.isPlain && tf.lens.isPlain)
        window.contentView?.addSubview(tf)
        tf.layoutSubtreeIfNeeded()
        #expect(!tf.glassBar.isPlain && !tf.lens.isPlain)
        #expect(tf.lens.alphaValue == 1)

        let tfRects = tf.cellRects()
        tf.mouseDown(with: try mouseEvent(.leftMouseDown, at: CGPoint(x: tfRects[1].midX, y: tfRects[1].midY), in: tf, window: window))
        tf.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: CGPoint(x: tfRects[2].midX, y: tfRects[2].midY), in: tf, window: window))
        tf.mouseUp(with: try mouseEvent(.leftMouseUp, at: CGPoint(x: tfRects[2].midX, y: tfRects[2].midY), in: tf, window: window))
        #expect(tf.selectedId == "1d" && tfPicked == ["1d"])

        // Plain when disabled, onGlass, reduceTransparency, increaseContrast.
        tf.isEnabled = false
        #expect(tf.glassBar.isPlain)
        tf.isEnabled = true
        tf.theme = KeelTheme.default.onGlass
        #expect(tf.glassBar.isPlain && tf.lens.isPlain)
        tf.theme = KeelTheme(reduceTransparency: true)
        #expect(tf.glassBar.isPlain && tf.lens.isPlain)
        tf.theme = KeelTheme(increaseContrast: true)
        #expect(tf.glassBar.isPlain && tf.lens.isPlain)
    }

    // MARK: - KeelSwitch

    @Test("KeelSwitch keeps 36x16 size, shows clear glass lens knob while held unless plain, and supports dragging")
    func switchKnobLensAndDrag() throws {
        var toggles: [Bool] = []
        let sw = KeelSwitch(isOn: false, labelText: nil, theme: .default) { toggles.append($0) }
        #expect(sw.intrinsicContentSize == CGSize(width: KeelMetrics.switchSize.width, height: 20))
        sw.frame = CGRect(origin: CGPoint(x: 20, y: 40), size: sw.intrinsicContentSize)
        let window = makeWindow(hosting: sw)
        defer { window.close() }
        sw.layoutSubtreeIfNeeded()

        #expect(sw.knobLens.isHidden && sw.knobLens.superview == nil)

        // Press mounts and shows the clear glass lens knob without toggling yet.
        let leftPt = CGPoint(x: 8, y: 10)
        sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: leftPt, in: sw, window: window))
        #expect(!sw.knobLens.isHidden && !sw.knobLens.isPlain)
        #expect(!sw.isOn)

        // Drag past midpoint updates knobPlace and turns ON on release.
        let rightPt = CGPoint(x: 30, y: 8)
        sw.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: rightPt, in: sw, window: window))
        #expect(sw.knobPlace > 0.7)
        sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: rightPt, in: sw, window: window))
        #expect(sw.knobLens.isHidden)
        #expect(sw.isOn)
        #expect(sw.knobPlace == 1)
        #expect(toggles == [true])

        // Drag only slightly left (still >= 0.5) keeps switch ON.
        sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: rightPt, in: sw, window: window))
        sw.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: CGPoint(x: 24, y: 8), in: sw, window: window))
        sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: CGPoint(x: 24, y: 8), in: sw, window: window))
        #expect(sw.isOn)
        #expect(toggles == [true])

        // Drag past midpoint left turns switch OFF.
        sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: rightPt, in: sw, window: window))
        sw.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: CGPoint(x: 4, y: 8), in: sw, window: window))
        sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: CGPoint(x: 4, y: 8), in: sw, window: window))
        #expect(!sw.isOn)
        #expect(sw.knobPlace == 0)
        #expect(toggles == [true, false])

        // Plain states hide the lens knob while held.
        for plainTheme in [KeelTheme.default.onGlass, KeelTheme(reduceTransparency: true), KeelTheme(increaseContrast: true)] {
            sw.theme = plainTheme
            sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: leftPt, in: sw, window: window))
            #expect(sw.knobLens.isHidden)
            sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: leftPt, in: sw, window: window))
        }
    }

    // MARK: - KeelPullDownButton, KeelButton, KeelIconButton & ChartFitButton

    @Test("KeelPullDownButton, KeelButton and KeelIconButton mount interactive capsule glass bodies that turn plain in every plain case")
    func pullDownButtonAndButtonsGlass() throws {
        var fired: [String] = []
        let pull = KeelPullDownButton(title: "Sync", size: .small, theme: .default) { _ in fired.append("pull") }
        #expect(glassBodies(in: pull).isEmpty)
        pull.glass = .regular
        let pullBody = try #require(glassBodies(in: pull).first)
        pull.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: pull.intrinsicContentSize)

        let btn = KeelButton(title: "Columns\u{2026}", role: .standard, size: .small, theme: .default) { fired.append("btn") }
        btn.glass = .regular
        let btnBody = try #require(glassBodies(in: btn).first)
        btn.frame = CGRect(origin: CGPoint(x: 120, y: 20), size: btn.intrinsicContentSize)

        let icon = KeelIconButton(symbolName: "eye", accessibilityTitle: "Quick Look", sizeStyle: .compact20, isBordered: true, theme: .default) {
            fired.append("icon")
        }
        icon.glass = .regular
        let iconBody = try #require(glassBodies(in: icon).first)
        icon.frame = CGRect(origin: CGPoint(x: 240, y: 20), size: icon.intrinsicContentSize)

        // Plain without window.
        #expect(pullBody.isPlain && btnBody.isPlain && iconBody.isPlain)

        let container = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 80))
        container.addSubview(pull)
        container.addSubview(btn)
        container.addSubview(icon)
        let window = makeWindow(hosting: container)
        defer { window.close() }
        container.layoutSubtreeIfNeeded()

        #expect(!pullBody.isPlain && pullBody.isInteractive && pullBody.cornerRadius == nil)
        #expect(!btnBody.isPlain && btnBody.isInteractive && btnBody.cornerRadius == nil)
        #expect(!iconBody.isPlain && iconBody.isInteractive && iconBody.cornerRadius == nil)

        // Clicking the middle of the glass hits the control via responder chain and triggers actions.
        for control in [pull, btn, icon] as [NSView] {
            let center = CGPoint(x: control.bounds.midX, y: control.bounds.midY)
            control.mouseDown(with: try mouseEvent(.leftMouseDown, at: center, in: control, window: window))
            control.mouseUp(with: try mouseEvent(.leftMouseUp, at: center, in: control, window: window))
        }
        #expect(fired == ["pull", "btn", "icon"])

        // Plain when disabled, onGlass, reduceTransparency, increaseContrast.
        pull.isEnabled = false; btn.isEnabled = false; icon.isEnabled = false
        #expect(pullBody.isPlain && btnBody.isPlain && iconBody.isPlain)
        pull.isEnabled = true; btn.isEnabled = true; icon.isEnabled = true
        for theme in [KeelTheme.default.onGlass, KeelTheme(reduceTransparency: true), KeelTheme(increaseContrast: true)] {
            pull.theme = theme; btn.theme = theme; icon.theme = theme
            #expect(pullBody.isPlain && btnBody.isPlain && iconBody.isPlain)
        }
    }

    @Test("ChartFitButton uses a live glass capsule only on a full Trade chart and stays plain on a tile chart")
    func chartFitButtonFullVsTile() throws {
        let fullCanvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 420, height: 240), style: .full, theme: .default)
        let tileCanvas = ChartCanvasView(frame: CGRect(x: 0, y: 260, width: 220, height: 140), style: .tile, theme: .default)
        let fullFit = ChartFitButton()
        let tileFit = ChartFitButton()
        fullFit.frame = CGRect(x: 340, y: 210, width: 44, height: 18)
        tileFit.frame = CGRect(x: 160, y: 110, width: 44, height: 18)
        fullCanvas.addSubview(fullFit)
        tileCanvas.addSubview(tileFit)

        let host = NSView(frame: CGRect(x: 0, y: 0, width: 440, height: 420))
        host.addSubview(fullCanvas)
        host.addSubview(tileCanvas)
        let window = makeWindow(hosting: host, size: host.bounds.size)
        defer { window.close() }

        fullFit.show(title: "Auto", toolTip: "Fit prices", theme: .default)
        tileFit.show(title: "Auto", toolTip: "Fit prices", theme: .default)
        host.layoutSubtreeIfNeeded()

        let fullBody = try #require(glassBodies(in: fullFit).first)
        #expect(!fullBody.isPlain && fullBody.cornerRadius == nil)
        #expect(glassBodies(in: tileFit).isEmpty)

        // Plain with Reduce Transparency on full chart too.
        fullFit.show(title: "Auto", toolTip: "Fit prices", theme: KeelTheme(reduceTransparency: true))
        #expect(fullBody.isPlain)
    }
}
