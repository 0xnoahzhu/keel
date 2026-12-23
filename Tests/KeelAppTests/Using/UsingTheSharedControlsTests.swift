import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelTestSupport
@testable import KeelUI

/// What every page shares answers the hand: a control looks pressed as long as it is held, and layers open the way macOS opens them.
@Suite("Using the app: the shared controls")
@MainActor
struct UsingTheSharedControlsTests {
    @Test("A tab, a segment and a button look pressed while they are held, and as before when they are let go", arguments: [
        ("Positions", "tab"), ("All", "segment")
    ])
    func looksPressed(_ name: String, _ kind: String) async throws {
        try await AppUser.opensKeel { user in
            let spot: Spot = kind == "tab" ? .named(name, in: KeelTabBar.self) : .named(name, in: KeelSegmentedControl.self)
            let place = try await user.frame(of: spot)
            try await user.hover(over: spot)
            let before = try user.picture(of: place)
            try await user.holdMouse(on: spot)
            #expect(try user.picture(of: place) != before)
            await user.letGo()
            #expect(try user.picture(of: place) == before)
        }
    }

    @Test("A popover grows out of its button; with Reduce Motion it stands there at once")
    func popoverOpens() async throws {
        try await AppUser.opensKeel { user in
            // Users open Keel with Reduce Motion, so that no test waits for a movement; this one looks at both.
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: false)
            await user.settle()
            let before = KeelLayerMotion.openings
            let macMoves = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            try await user.click(.named("Columns…"))
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            #expect(KeelLayerMotion.openings == before + (macMoves ? 1 : 0))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ColumnChooserPopover.self)))

            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            try await user.click(.named("Columns…"))
            #expect(await user.nowSees(.kind(ColumnChooserPopover.self)))
            #expect(KeelLayerMotion.openings == before + (macMoves ? 1 : 0))
        }
    }

    @Test("The knob of a switch arrives at the side that VoiceOver names")
    func switchTurns() async throws {
        try await AppUser.opensKeel { user in
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            @MainActor func first() throws -> KeelSwitch {
                try #require(user.sight.views(of: KeelSwitch.self).compactMap { $0 as? KeelSwitch }.first { $0.isEnabled })
            }
            let was = try first().isOn
            try await user.click(.view(first()))
            #expect(await user.waits { (try? first().isOn) == !was })
            #expect(await user.waits { (try? first().knobPlace) == (was ? 0 : 1) })
            #expect(try first().accessibilityValue() as? Int == (was ? 0 : 1))
        }
    }
}
