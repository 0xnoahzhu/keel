import AppKit
import QuartzCore
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A137 failing-first refutation and regression tests for `KeelUI` glass controls:
/// pointer press/drag/hover lifecycle, second press on segments, focus rings on glass,
/// keyboard repeat/arrows/Esc, `acceptsFirstMouse`, and VoiceOver tree & `accessibilityHitTest`.
@Suite("KeelUI A137: The hand, the keyboard and the voice", .serialized)
@MainActor
struct GlassInteractionA137Tests {
    private func makeWindow(hosting view: NSView, size: CGSize = CGSize(width: 560, height: 180)) -> NSWindow {
        OffscreenRenderer.prepareHeadlessApplication()
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = KeelFlippedView(frame: CGRect(origin: .zero, size: size))
        window.contentView = host
        host.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at pointInView: CGPoint,
        in view: NSView,
        window: NSWindow,
        clickCount: Int = 1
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
            clickCount: clickCount,
            pressure: (type == .leftMouseUp || type == .rightMouseUp) ? 0 : 1
        ))
    }

    private func enterExitEvent(
        _ type: NSEvent.EventType,
        at pointInView: CGPoint,
        in view: NSView,
        window: NSWindow
    ) throws -> NSEvent {
        let loc = view.convert(pointInView, to: nil)
        return try #require(NSEvent.enterExitEvent(
            with: type,
            location: loc,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            trackingNumber: 0,
            userData: nil
        ))
    }

    private func keyEvent(keyCode: UInt16, isARepeat: Bool = false, window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: isARepeat,
            keyCode: keyCode
        ))
    }

    private func screenPoint(for pointInView: CGPoint, in view: NSView, window: NSWindow) -> CGPoint {
        window.convertPoint(toScreen: view.convert(pointInView, to: nil))
    }

    private static let forbiddenGlassClassNames: Set<String> = [
        "KeelGlassBody",
        "KeelGlassContentView",
        "KeelGlassLens",
        "KeelPaintView",
        "KeelLayerSurfaceView",
        "KeelPressEnd",
        "NSGlassEffectView",
        "NSGlassEffectContainerView"
    ]

    private func collectAccessibilityTree(from root: AnyObject, depth: Int = 0, seen: inout Set<ObjectIdentifier>) -> [AnyObject] {
        guard depth < 40, seen.insert(ObjectIdentifier(root)).inserted else { return [] }
        var out: [AnyObject] = [root]
        if let obj = root as? NSObject,
           obj.responds(to: NSSelectorFromString("accessibilityChildren")),
           let kids = obj.value(forKey: "accessibilityChildren") as? [AnyObject] {
            for kid in kids {
                out.append(contentsOf: collectAccessibilityTree(from: kid, depth: depth + 1, seen: &seen))
            }
        }
        return out
    }

    private func assertNoGlassInternalsInAccessibilityTree(of root: NSView) {
        var seen = Set<ObjectIdentifier>()
        let nodes = collectAccessibilityTree(from: root, seen: &seen)
        for node in nodes {
            let typeName = String(describing: type(of: node))
            #expect(!Self.forbiddenGlassClassNames.contains(typeName), "VoiceOver exposed internal glass view: \(typeName)")
            #expect(!typeName.contains("GlassEffect"), "VoiceOver exposed internal AppKit glass view: \(typeName)")
        }
    }

    // MARK: - K1: KeelSegmentedControl & KeelSwitch stuck press when leaving window / hiding / quotes arriving

    @Test("K1: KeelSegmentedControl ends its press and drag when leaving the window or hiding while held")
    func segmentedControlEndsPressOnWindowDepartureAndHide() throws {
        var picked: [String] = []
        let seg = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "a", title: "Alpha"),
                KeelSegmentItem(id: "b", title: "Beta"),
                KeelSegmentItem(id: "c", title: "Gamma")
            ],
            selectedId: "a",
            visualStyle: .content,
            size: .small,
            theme: .default
        ) { picked.append($0) }
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 50), size: seg.intrinsicContentSize)
        let window = makeWindow(hosting: seg)
        defer { window.close() }

        let cells = seg.cellRects()
        let mid0 = CGPoint(x: cells[0].midX, y: cells[0].midY)
        let mid2 = CGPoint(x: cells[2].midX, y: cells[2].midY)

        // Hold and drag toward segment 2, then detach from window (page rebuilt while held).
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: mid0, in: seg, window: window))
        seg.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: mid2, in: seg, window: window))
        #expect(seg.isHeld)

        let host = try #require(window.contentView)
        seg.removeFromSuperview()
        #expect(!seg.isHeld, "KeelSegmentedControl stayed pressed after leaving the window")

        // Re-attach and verify a stray mouseUp does not act and lens sits at rest on original segment.
        host.addSubview(seg)
        seg.layoutSubtreeIfNeeded()
        #expect(!seg.isHeld)
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: mid2, in: seg, window: window))
        #expect(picked.isEmpty)
        #expect(seg.selectedId == "a")
        #expect(abs(seg.lens.place.middle - cells[0].midX) < 1)

        // Also test hiding while held.
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: mid0, in: seg, window: window))
        #expect(seg.isHeld)
        seg.isHidden = true
        seg.viewDidHide()
        #expect(!seg.isHeld, "KeelSegmentedControl stayed pressed after viewDidHide")
        seg.isHidden = false
    }

    @Test("K1: KeelSwitch ends its drag and hides its glass lens when leaving the window or hiding while held")
    func switchEndsPressOnWindowDepartureAndHide() throws {
        var toggles: [Bool] = []
        let sw = KeelSwitch(isOn: false, labelText: "Lens", theme: .default) { toggles.append($0) }
        sw.frame = CGRect(origin: CGPoint(x: 20, y: 50), size: sw.intrinsicContentSize)
        let window = makeWindow(hosting: sw)
        defer { window.close() }

        let start = CGPoint(x: 8, y: sw.bounds.midY)
        let dragged = CGPoint(x: 24, y: sw.bounds.midY)
        sw.mouseDown(with: try mouseEvent(.leftMouseDown, at: start, in: sw, window: window))
        sw.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: dragged, in: sw, window: window))
        #expect(sw.knobLens.superview === sw)
        #expect(sw.knobPlace > 0.3)

        let host = try #require(window.contentView)
        sw.removeFromSuperview()
        #expect(sw.knobLens.superview == nil)
        #expect(sw.knobPlace == 0, "KeelSwitch kept dragged knobPlace after leaving window")

        // Re-attach: must not look pressed or toggle on stray mouseUp.
        host.addSubview(sw)
        sw.layoutSubtreeIfNeeded()
        #expect(sw.knobLens.superview == nil, "KeelSwitch looked pressed forever after returning to window")
        sw.mouseUp(with: try mouseEvent(.leftMouseUp, at: dragged, in: sw, window: window))
        #expect(toggles.isEmpty)
        #expect(!sw.isOn)
    }

    @Test("Dragging KeelSegmentedControl while quotes update segment tooltips keeps the lens under the pointer")
    func segmentedControlDragSurvivesQuoteUpdate() throws {
        let seg = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "bid", title: "Bid", toolTip: "Bid 1.00"),
                KeelSegmentItem(id: "mid", title: "Mid", toolTip: "Mid 1.05"),
                KeelSegmentItem(id: "ask", title: "Ask", toolTip: "Ask 1.10")
            ],
            selectedId: "bid",
            visualStyle: .content,
            size: .small,
            theme: .default
        )
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 50), size: seg.intrinsicContentSize)
        let window = makeWindow(hosting: seg)
        defer { window.close() }

        let cells = seg.cellRects()
        let start = CGPoint(x: cells[0].midX, y: cells[0].midY)
        let target = CGPoint(x: cells[2].midX, y: cells[2].midY)
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: start, in: seg, window: window))
        seg.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: target, in: seg, window: window))
        #expect(abs(seg.lens.place.middle - cells[2].midX) < 1)

        // Quote tick updates segment tooltips while the user is still dragging.
        seg.segments = [
            KeelSegmentItem(id: "bid", title: "Bid", toolTip: "Bid 1.02"),
            KeelSegmentItem(id: "mid", title: "Mid", toolTip: "Mid 1.07"),
            KeelSegmentItem(id: "ask", title: "Ask", toolTip: "Ask 1.12")
        ]
        seg.layoutSubtreeIfNeeded()
        #expect(abs(seg.lens.place.middle - cells[2].midX) < 1, "Quote update snapped the dragged lens back to old segment")
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: target, in: seg, window: window))
        #expect(seg.selectedId == "ask")
    }

    // MARK: - K2: Pressing already-chosen segment fires onSelect

    @Test("K2: Clicking the already-chosen segment of KeelSegmentedControl still calls onSelect")
    func segmentedControlSecondPressCallsOnSelect() throws {
        var picked: [String] = []
        let seg = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(id: "5m", title: "5m"),
                KeelSegmentItem(id: "15m", title: "15m"),
                KeelSegmentItem(id: "1h", title: "1h")
            ],
            selectedId: "5m",
            visualStyle: .content,
            size: .small,
            theme: .default
        ) { picked.append($0) }
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 50), size: seg.intrinsicContentSize)
        let window = makeWindow(hosting: seg)
        defer { window.close() }

        let cells = seg.cellRects()
        let mid0 = CGPoint(x: cells[0].midX, y: cells[0].midY)
        seg.mouseDown(with: try mouseEvent(.leftMouseDown, at: mid0, in: seg, window: window))
        seg.mouseUp(with: try mouseEvent(.leftMouseUp, at: mid0, in: seg, window: window))
        #expect(picked == ["5m"], "Pressing already-chosen segment must still invoke onSelect")
    }

    // MARK: - K3: KeelGlassCapsuleGroup single-item stuck press & VoiceOver rim hitTest

    @Test("K3: Single-item KeelGlassCapsuleGroup clears press when leaving window or hiding and reports the button on VoiceOver hitTest at center and rim")
    func singleItemCapsuleGroupPressLifecycleAndVoiceOverHitTest() throws {
        var clicks = 0
        let group = KeelGlassCapsuleGroup(
            items: [KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications")],
            theme: .default
        ) { _ in clicks += 1 }
        group.frame = CGRect(origin: CGPoint(x: 40, y: 40), size: group.intrinsicContentSize)
        let window = makeWindow(hosting: group)
        defer { window.close() }
        let host = try #require(window.contentView)

        // VoiceOver hitTest at BOTH center and 2 pt rim must return the button ("Notifications"), never unlabeled AXGroup or glass view.
        for pt in [CGPoint(x: 18, y: 18), CGPoint(x: 2, y: 18), CGPoint(x: 18, y: 2), CGPoint(x: 34, y: 18)] {
            let hit = window.accessibilityHitTest(screenPoint(for: pt, in: group, window: window)) as? NSObject
            let role = hit?.value(forKey: "accessibilityRole") as? String
            let label = hit?.value(forKey: "accessibilityLabel") as? String
            #expect(role == NSAccessibility.Role.button.rawValue, "At \(pt): expected AXButton, got \(String(describing: hit)) role=\(String(describing: role))")
            #expect(label == "Notifications", "At \(pt): expected Notifications, got \(String(describing: label))")
        }
        assertNoGlassInternalsInAccessibilityTree(of: group)

        // Press on rim, detach from window while held -> re-attach -> stray mouseUp must NOT act!
        let rim = CGPoint(x: 2, y: 18)
        group.mouseDown(with: try mouseEvent(.leftMouseDown, at: rim, in: group, window: window))
        group.removeFromSuperview()
        host.addSubview(group)
        group.layoutSubtreeIfNeeded()
        group.mouseUp(with: try mouseEvent(.leftMouseUp, at: rim, in: group, window: window))
        #expect(clicks == 0, "Stale single-item press fired after leaving window")

        // Press on rim, hide while held -> show -> stray mouseUp must NOT act!
        group.mouseDown(with: try mouseEvent(.leftMouseDown, at: rim, in: group, window: window))
        group.isHidden = true
        group.viewDidHide()
        group.isHidden = false
        group.mouseUp(with: try mouseEvent(.leftMouseUp, at: rim, in: group, window: window))
        #expect(clicks == 0, "Stale single-item press fired after hiding")

        // Press on rim, disable item while held -> re-enable -> stray mouseUp must NOT act!
        group.mouseDown(with: try mouseEvent(.leftMouseDown, at: rim, in: group, window: window))
        group.items = [KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications", isEnabled: false)]
        group.items = [KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications", isEnabled: true)]
        group.mouseUp(with: try mouseEvent(.leftMouseUp, at: rim, in: group, window: window))
        #expect(clicks == 0, "Stale single-item press fired after disabling")
    }

    // MARK: - Pointer: press, leave, come back, release on KeelButton & KeelIconButton

    @Test("KeelButton and KeelIconButton: press, leave, come back, release still acts; release outside or on neighbour does nothing; repeat keys do not repeat")
    func buttonPressLeaveReturnReleaseAndRepeatKeys() throws {
        var btnClicks = 0
        var iconClicks = 0
        let btn = KeelButton(title: "Columns\u{2026}", role: .standard, size: .small, theme: .default, glass: .regular) {
            btnClicks += 1
        }
        let icon = KeelIconButton(symbolName: "eye", accessibilityTitle: "Quick Look", sizeStyle: .compact20, theme: .default, glass: .regular) {
            iconClicks += 1
        }
        btn.frame = CGRect(origin: CGPoint(x: 20, y: 40), size: btn.intrinsicContentSize)
        icon.frame = CGRect(origin: CGPoint(x: btn.frame.maxX + 12, y: 40), size: icon.intrinsicContentSize)
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        host.addSubview(btn)
        host.addSubview(icon)
        let window = makeWindow(hosting: host, size: host.frame.size)
        defer { window.close() }

        let midBtn = CGPoint(x: btn.bounds.midX, y: btn.bounds.midY)
        let outsideBtn = CGPoint(x: btn.bounds.maxX + 20, y: btn.bounds.midY)

        // Press -> leave -> come back -> release on KeelButton
        btn.mouseDown(with: try mouseEvent(.leftMouseDown, at: midBtn, in: btn, window: window))
        btn.mouseExited(with: try enterExitEvent(.mouseExited, at: outsideBtn, in: btn, window: window))
        btn.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: outsideBtn, in: btn, window: window))
        btn.mouseEntered(with: try enterExitEvent(.mouseEntered, at: midBtn, in: btn, window: window))
        btn.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: midBtn, in: btn, window: window))
        btn.mouseUp(with: try mouseEvent(.leftMouseUp, at: midBtn, in: btn, window: window))
        #expect(btnClicks == 1, "KeelButton press-leave-come-back-release must fire")

        // Press on btn -> release on neighbour icon -> neither fires
        let overIconInBtn = btn.convert(CGPoint(x: icon.bounds.midX, y: icon.bounds.midY), from: icon)
        btn.mouseDown(with: try mouseEvent(.leftMouseDown, at: midBtn, in: btn, window: window))
        btn.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: overIconInBtn, in: btn, window: window))
        btn.mouseUp(with: try mouseEvent(.leftMouseUp, at: overIconInBtn, in: btn, window: window))
        #expect(btnClicks == 1 && iconClicks == 0)

        // Press -> leave -> come back -> release on KeelIconButton
        let midIcon = CGPoint(x: icon.bounds.midX, y: icon.bounds.midY)
        let outsideIcon = CGPoint(x: -20, y: icon.bounds.midY)
        icon.mouseDown(with: try mouseEvent(.leftMouseDown, at: midIcon, in: icon, window: window))
        icon.mouseExited(with: try enterExitEvent(.mouseExited, at: outsideIcon, in: icon, window: window))
        icon.mouseEntered(with: try enterExitEvent(.mouseEntered, at: midIcon, in: icon, window: window))
        icon.mouseUp(with: try mouseEvent(.leftMouseUp, at: midIcon, in: icon, window: window))
        #expect(iconClicks == 1, "KeelIconButton press-leave-come-back-release must fire")

        // Repeated Space keyDown on KeelIconButton must not repeat-fire
        icon.keyDown(with: try keyEvent(keyCode: 49, isARepeat: true, window: window))
        #expect(iconClicks == 1, "Held Space key must not repeat on KeelIconButton")
    }

    // MARK: - Focus ring layer setup on glass controls

    @Test("Glass controls with padded focus overlays mark those overlays layer-backed so Core Animation does not clip them")
    func paddedFocusOverlaysAreLayerBacked() throws {
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 560, height: 280))
        let window = makeWindow(hosting: host, size: host.frame.size)
        defer { window.close() }

        let btn = KeelButton(title: "Save", role: .primary, size: .small, theme: .default, glass: .tinted)
        btn.frame = CGRect(origin: CGPoint(x: 24, y: 20), size: btn.intrinsicContentSize)

        let icon = KeelIconButton(symbolName: "eye", accessibilityTitle: "Quick Look", sizeStyle: .compact20, theme: .default, glass: .regular)
        icon.frame = CGRect(origin: CGPoint(x: 24, y: 64), size: icon.intrinsicContentSize)

        let group = KeelGlassCapsuleGroup(
            items: [KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications")],
            theme: .default
        )
        group.frame = CGRect(origin: CGPoint(x: 24, y: 108), size: group.intrinsicContentSize)

        let search = KeelSearchField(placeholder: "Search", surfaceStyle: .toolbar, theme: .default)
        search.frame = CGRect(origin: CGPoint(x: 24, y: 160), size: CGSize(width: 180, height: 36))

        let textField = KeelTextField(text: "184.35", size: .medium, theme: .default)
        textField.frame = CGRect(origin: CGPoint(x: 24, y: 208), size: CGSize(width: 140, height: 24))

        let numField = KeelNumberField(value: 100, size: .medium, theme: .default)
        numField.frame = CGRect(origin: CGPoint(x: 200, y: 208), size: CGSize(width: 160, height: 24))

        for v in [btn, icon, group, search, textField, numField] as [NSView] { host.addSubview(v) }
        host.layoutSubtreeIfNeeded()

        @MainActor func allDescendants(of root: NSView) -> [NSView] {
            var out: [NSView] = []
            for sub in root.subviews {
                out.append(sub)
                out.append(contentsOf: allDescendants(of: sub))
            }
            return out
        }

        let cases: [(String, NSView, CGRect)] = [
            ("KeelButton", btn, btn.bounds),
            ("KeelIconButton", icon, icon.bounds),
            ("KeelGlassCapsuleGroup", group, group.bounds),
            ("KeelSearchField", search, search.bounds),
            ("KeelTextField", textField, textField.fieldGlass.frame),
            ("KeelNumberField", numField, numField.fieldGlass.frame)
        ]
        for (name, view, box) in cases {
            let hasLayerBackedOverlay = allDescendants(of: view).contains { sub in
                let frameInView = sub.convert(sub.bounds, to: view)
                return sub.wantsLayer
                    && frameInView.minX <= box.minX - 4 && frameInView.minY <= box.minY - 4
                    && frameInView.maxX >= box.maxX + 4 && frameInView.maxY >= box.maxY + 4
            }
            #expect(hasLayerBackedOverlay, "\(name) lacks a layer-backed padded focus overlay")
        }
    }

    // MARK: - VoiceOver: ChartFitButton, KeelTabBar, KeelSegmentedControl, KeelMenuView, KeelButton

    @Test("VoiceOver: accessibilityHitTest returns the exact control or choice element and exposes no internal glass views")
    func voiceOverHitTestAndTreeAcrossGlassControls() throws {
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 560, height: 260))
        let window = makeWindow(hosting: host, size: host.frame.size)
        defer { window.close() }

        let btn = KeelButton(title: "Buy", role: .buy, size: .small, theme: .default, glass: .tinted)
        btn.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: btn.intrinsicContentSize)

        let tabs = KeelTabBar(
            tabs: [KeelTabItem(id: "pos", title: "Positions"), KeelTabItem(id: "ord", title: "Orders")],
            selectedTabId: "pos",
            theme: .default
        )
        tabs.frame = CGRect(origin: CGPoint(x: 20, y: 60), size: tabs.intrinsicContentSize)

        let seg = KeelSegmentedControl(
            segments: [KeelSegmentItem(id: "5m", title: "5m"), KeelSegmentItem(id: "15m", title: "15m")],
            selectedId: "5m",
            visualStyle: .content,
            size: .small,
            theme: .default
        )
        seg.frame = CGRect(origin: CGPoint(x: 20, y: 110), size: seg.intrinsicContentSize)

        let pull = KeelPullDownButton(title: "Sync", style: .bordered, size: .small, theme: .default)
        pull.glass = .regular
        pull.frame = CGRect(origin: CGPoint(x: 20, y: 156), size: pull.intrinsicContentSize)

        let sw = KeelSwitch(isOn: false, labelText: "Lens", theme: .default)
        sw.frame = CGRect(origin: CGPoint(x: 20, y: 200), size: sw.intrinsicContentSize)

        for v in [btn, tabs, seg, pull, sw] as [NSView] { host.addSubview(v) }
        host.layoutSubtreeIfNeeded()

        assertNoGlassInternalsInAccessibilityTree(of: host)

        // Button hitTest
        let btnHit = window.accessibilityHitTest(screenPoint(for: CGPoint(x: btn.bounds.midX, y: btn.bounds.midY), in: btn, window: window)) as? NSObject
        #expect(btnHit === btn, "Expected KeelButton, got \(String(describing: btnHit))")

        // TabBar hitTest on second tab returns the "Orders" choice element
        let tabFrame1 = tabs.tabFrames()[1]
        let tabHit = window.accessibilityHitTest(screenPoint(for: CGPoint(x: tabFrame1.midX, y: tabFrame1.midY), in: tabs, window: window)) as? NSObject
        #expect((tabHit?.value(forKey: "accessibilityLabel") as? String) == "Orders", "Expected Orders tab element, got \(String(describing: tabHit))")

        // Segmented control hitTest on second segment returns the "15m" choice element
        let segCell1 = seg.cellRects()[1]
        let segHit = window.accessibilityHitTest(screenPoint(for: CGPoint(x: segCell1.midX, y: segCell1.midY), in: seg, window: window)) as? NSObject
        #expect((segHit?.value(forKey: "accessibilityLabel") as? String) == "15m", "Expected 15m segment element, got \(String(describing: segHit))")

        // PullDown hitTest
        let pullHit = window.accessibilityHitTest(screenPoint(for: CGPoint(x: pull.bounds.midX, y: pull.bounds.midY), in: pull, window: window)) as? NSObject
        #expect(pullHit === pull, "Expected KeelPullDownButton, got \(String(describing: pullHit))")

        // Switch hitTest
        let swHit = window.accessibilityHitTest(screenPoint(for: CGPoint(x: 18, y: sw.bounds.midY), in: sw, window: window)) as? NSObject
        #expect(swHit === sw, "Expected KeelSwitch, got \(String(describing: swHit))")
    }

    @Test("KeelTabBar arrow keys skip disabled tabs")
    func tabBarArrowKeysSkipDisabledTabs() throws {
        var picked: [String] = []
        let tabs = KeelTabBar(
            tabs: [
                KeelTabItem(id: "a", title: "One"),
                KeelTabItem(id: "b", title: "Two", isEnabled: false),
                KeelTabItem(id: "c", title: "Three")
            ],
            selectedTabId: "a",
            theme: .default
        ) { picked.append($0) }
        tabs.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: tabs.intrinsicContentSize)
        let window = makeWindow(hosting: tabs)
        defer { window.close() }

        tabs.keyDown(with: try keyEvent(keyCode: 124, window: window))
        #expect(tabs.selectedTabId == "c")
        #expect(picked == ["c"])
    }

    @Test("KeelButton with glass does not accept first mouse in an inactive window")
    func glassButtonDoesNotAcceptFirstMouseInBehindWindow() throws {
        let btn = KeelButton(title: "Confirm", role: .primary, size: .largeCapsule, theme: .default, glass: .tinted)
        btn.frame = CGRect(x: 20, y: 20, width: 120, height: 28)
        let window = makeWindow(hosting: btn)
        defer { window.close() }
        let hit = try #require(btn.hitTest(btn.convert(CGPoint(x: btn.bounds.midX, y: btn.bounds.midY), to: btn.superview)))
        #expect(!hit.acceptsFirstMouse(for: nil), "Tinted glass button accepted first mouse in an inactive window")
    }

    @Test("ChartFitButton on full chart exposes no inner glass views to VoiceOver")
    func chartFitButtonAccessibilityHidesGlassInternals() throws {
        let model = ChartCanvasModel(bars: [], interval: .minute5, decimals: 2, priceStep: 0.01)
        let canvas = ChartCanvasView(model: model, style: .full, theme: .default)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 240)
        let window = makeWindow(hosting: canvas, size: CGSize(width: 400, height: 240))
        defer { window.close() }
        canvas.layoutSubtreeIfNeeded()
        assertNoGlassInternalsInAccessibilityTree(of: canvas)
    }

    @Test("KeelMenuView accessibilityHitTest returns the menu item under the point")
    func menuViewVoiceOverHitTest() throws {
        let menu = KeelMenuView(
            rows: [
                .header("Actions"),
                .item(KeelMenuView.Item(id: "buy", title: "Buy")),
                .item(KeelMenuView.Item(id: "sell", title: "Sell"))
            ],
            theme: .default
        )
        menu.frame = CGRect(origin: CGPoint(x: 20, y: 20), size: menu.intrinsicContentSize)
        let window = makeWindow(hosting: menu)
        defer { window.close() }
        // First item sits right below padding (6) + header (22) = y 28..50
        let pt = screenPoint(for: CGPoint(x: menu.bounds.midX, y: 38), in: menu, window: window)
        let hit = window.accessibilityHitTest(pt) as? NSObject
        #expect((hit?.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.menuItem.rawValue,
                "KeelMenuView hitTest got \(String(describing: hit))")
        #expect((hit?.value(forKey: "accessibilityLabel") as? String) == "Buy")
        assertNoGlassInternalsInAccessibilityTree(of: menu)
    }

    @Test("KeelSwitch, KeelCheckbox, and KeelPullDownButton ignore held repeat Space keyDown")
    func switchAndPullDownIgnoreRepeatKeyDown() throws {
        var toggles = 0
        var pulls = 0
        var checks = 0
        let sw = KeelSwitch(isOn: false, labelText: "Lens", theme: .default) { _ in toggles += 1 }
        let pull = KeelPullDownButton(title: "Sync", style: .bordered, size: .small, theme: .default) { _ in pulls += 1 }
        pull.glass = .regular
        let chk = KeelCheckbox(labelText: "Remember", theme: .default) { _ in checks += 1 }
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 240, height: 140))
        sw.frame = CGRect(origin: CGPoint(x: 16, y: 16), size: sw.intrinsicContentSize)
        pull.frame = CGRect(origin: CGPoint(x: 16, y: 52), size: pull.intrinsicContentSize)
        chk.frame = CGRect(origin: CGPoint(x: 16, y: 92), size: chk.intrinsicContentSize)
        host.addSubview(sw)
        host.addSubview(pull)
        host.addSubview(chk)
        let window = makeWindow(hosting: host, size: host.frame.size)
        defer { window.close() }

        sw.keyDown(with: try keyEvent(keyCode: 49, isARepeat: true, window: window))
        pull.keyDown(with: try keyEvent(keyCode: 49, isARepeat: true, window: window))
        chk.keyDown(with: try keyEvent(keyCode: 49, isARepeat: true, window: window))
        #expect(toggles == 0, "Held Space key repeated on KeelSwitch")
        #expect(pulls == 0, "Held Space key repeated on KeelPullDownButton")
        #expect(checks == 0, "Held Space key repeated on KeelCheckbox")
    }
}
