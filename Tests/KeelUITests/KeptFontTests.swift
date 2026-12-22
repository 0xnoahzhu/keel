import AppKit
import ObjectiveC
import Synchronization
import Testing
@testable import KeelUI

/// AppKit may answer a request for a system font with nothing, although it declares that it never does
/// (`KeelTypography.keptFont`). The sizes used here are used nowhere in Keel, so no other test has asked for them.
@Suite("KeelUI: System Fonts Are Kept and Never Missing", .serialized)
struct KeptFontTests {
    @Test("A font is asked for once and stays the same object")
    func fontIsKept() {
        for style in KeelTextStyle.allCases {
            #expect(KeelTypography.font(style) === KeelTypography.font(style))
        }
        let bold = KeelTypography.systemFont(ofSize: 41.5, weight: .bold, tabularDigits: false)
        #expect(bold === KeelTypography.systemFont(ofSize: 41.5, weight: .bold, tabularDigits: false))
        #expect(bold !== KeelTypography.systemFont(ofSize: 41.5, weight: .bold, tabularDigits: true))
        #expect(bold !== KeelTypography.systemFont(ofSize: 41.5, weight: .regular, tabularDigits: false))
    }

    @Test("The kept fonts are the ones AppKit gives")
    func fontsAreAppKits() {
        #expect(KeelTypography.font(.monospaced) == NSFont.monospacedSystemFont(ofSize: 12, weight: .regular))
        #expect(KeelTypography.systemFont(ofSize: 42.5, weight: .medium) == NSFont.monospacedDigitSystemFont(ofSize: 42.5, weight: .medium))
        #expect(KeelTypography.systemFont(ofSize: 42.5, weight: .medium, tabularDigits: false) == NSFont.systemFont(ofSize: 42.5, weight: .medium))
    }

    @Test("When AppKit answers with nothing, Keel asks again and still has a font")
    func missingAnswerIsAskedAgain() throws {
        let size: CGFloat = 43.5
        let selector = #selector(NSFont.monospacedDigitSystemFont(ofSize:weight:))
        let method = try #require(class_getClassMethod(NSFont.self, selector))
        typealias Request = @convention(c) (AnyClass, Selector, CGFloat, CGFloat) -> NSFont?
        let original = method_getImplementation(method)
        let request = unsafeBitCast(original, to: Request.self)
        let refusals = Mutex(0)
        let answer: @convention(block) (AnyClass, CGFloat, CGFloat) -> NSFont? = { owner, askedSize, weight in
            if askedSize == size, refusals.withLock({ count in count += 1; return count <= 3 }) { return nil }
            return request(owner, selector, askedSize, weight)
        }
        method_setImplementation(method, imp_implementationWithBlock(answer))
        defer { method_setImplementation(method, original) }

        let font = KeelTypography.systemFont(ofSize: size, weight: .semibold)
        #expect(font.pointSize == size)
        #expect(refusals.withLock { $0 } == 4)
        #expect(KeelTypography.systemFont(ofSize: size, weight: .semibold) === font)
        #expect(refusals.withLock { $0 } == 4)
    }

    @Test("Many threads that ask at the same time get one font")
    func manyThreads() async {
        let fonts = await withTaskGroup(of: ObjectIdentifier.self) { group in
            for _ in 0..<64 {
                group.addTask { ObjectIdentifier(KeelTypography.systemFont(ofSize: 44.5, weight: .heavy)) }
            }
            return await group.reduce(into: Set<ObjectIdentifier>()) { $0.insert($1) }
        }
        #expect(fonts.count == 1)
    }
}
