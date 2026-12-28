import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Whole windows with their real glass beside the photographs of the prototype, at the same size: 1440 by 876 below its menu bar.
/// They need the folder of samples beside the repository and are left out where it is missing.
@MainActor
@Suite(.serialized)
struct WholeWindowPicturesTests {
    nonisolated private static let room = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    nonisolated private static let photographs = room.deletingLastPathComponent().appendingPathComponent("sample/icons/proto")
    nonisolated private static var hasPhotographs: Bool {
        FileManager.default.fileExists(atPath: photographs.appendingPathComponent("positions-dark.png").path)
    }

    enum Scene: String, CaseIterable, Sendable {
        case positions, settings, bell
        case orderWindow = "order-window"
    }

    private static let window = CGSize(width: 1440, height: 876)
    private static let menuBar: CGFloat = 24

    @Test("The prototype's window beside Keel's", .enabled(if: hasPhotographs), arguments: Scene.allCases, [true, false])
    func windows(scene: Scene, dark: Bool) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        try await store.setTheme(dark ? .dark : .light)
        // The window counts as the one in front from the beginning: what is chosen and what Return presses shows only there. Behind
        // Settings it is not, as in the prototype.
        GlassStage.prepare()
        GlassStage.isActive = scene != .settings
        defer { GlassStage.isActive = false }
        let controller = MainWindowController(store: store, createLiveWindow: false)
        controller.syncFromStore()
        let root = controller.workspaceRootView, main = GlassHiddenWindow(size: Self.window, dark: dark)
        defer { main.finish() }
        root.frame = CGRect(origin: .zero, size: Self.window)
        main.contentView = root
        root.layoutSubtreeIfNeeded()
        switch scene {
        case .positions: break
        case .settings: main.pretendsActive = false
        case .bell:
            let bell = controller.toolbarController.bellButtonAnchor(in: root), notifications = controller.alertsCoordinator.notifications
            notifications.chooseTab(.notifications)
            notifications.togglePopover(anchor: OverlayAnchorRect(
                x: Double(bell.minX), y: Double(bell.minY), width: Double(bell.width), height: Double(bell.height)
            ))
        case .orderWindow:
            #expect(await store.dispatchCommand(.trade))
            #expect(await store.dispatchCommand(.buy))
            controller.syncFromStore()
            controller.orderWindowSheetController.applyTicketMutation { $0.setBracket(false) }
        }
        // The candles and the order book come a moment later.
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(40))
            controller.syncFromStore()
            root.layoutSubtreeIfNeeded()
        }

        if scene == .settings {
            // What the controller hands on when another window comes to the front.
            var behind = controller.theme
            behind.isWindowInactive = true
            root.applyKeelTheme(behind)
        }

        var pictures: [(CGImage, CGPoint)] = []
        GlassStage.pass(0.6)
        pictures.append((try Self.image(try #require(GlassCamera.photo(root, scale: 2))), .zero))
        if scene == .settings {
            GlassStage.isActive = true
            let settings = SettingsWindowController(store: store, theme: controller.theme)
            let size = SettingsWindowController.preferredWindowSize, window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            settings.embeddedCardView.frame = CGRect(origin: .zero, size: size)
            window.contentView = settings.embeddedCardView
            settings.embeddedCardView.layoutSubtreeIfNeeded()
            GlassStage.pass(0.5)
            // The prototype's stands 360 from the left and 176 below its menu bar; Keel's is a window of its own.
            pictures.append((try Self.image(try #require(GlassCamera.photo(settings.embeddedCardView, scale: 2))), CGPoint(x: 360, y: 176)))
        }
        #expect(pictures[0].0.width == Int(Self.window.width * 2) && pictures[0].0.height == Int(Self.window.height * 2))
        try Self.write(scene, dark: dark, pictures)
        await store.shutdown()
    }

    private static func image(_ shot: GlassPixels) throws -> CGImage {
        let provider = try #require(CGDataProvider(data: Data(shot.bytes) as CFData)), space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(CGImage(
            width: shot.width, height: shot.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: shot.width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private static func write(_ scene: Scene, dark: Bool, _ pictures: [(CGImage, CGPoint)]) throws {
        let mode = dark ? "dark" : "light", head: CGFloat = 32, gap: CGFloat = 16
        let size = CGSize(width: window.width * 2 + gap, height: head + menuBar + window.height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.scaleBy(x: 2, y: 2)
        context.setFillColor(gray: dark ? 0.16 : 0.88, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let photograph = try #require(CGImageSourceCreateWithURL(photographs.appendingPathComponent("\(scene.rawValue)-\(mode).png") as CFURL, nil))
        let prototype = try #require(CGImageSourceCreateImageAtIndex(photograph, 0, nil))
        context.draw(prototype, in: CGRect(x: 0, y: 0, width: window.width, height: window.height + menuBar))
        for (picture, place) in pictures {
            let side = CGSize(width: CGFloat(picture.width) / 2, height: CGFloat(picture.height) / 2)
            context.draw(picture, in: CGRect(x: window.width + gap + place.x, y: window.height - place.y - side.height, width: side.width, height: side.height))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: dark ? NSColor.white : NSColor.black]
        ("Prototype" as NSString).draw(at: CGPoint(x: 12, y: size.height - 25), withAttributes: look)
        ("Keel, simulated data" as NSString).draw(at: CGPoint(x: window.width + gap + 12, y: size.height - 25), withAttributes: look)
        NSGraphicsContext.restoreGraphicsState()
        let folder = room.appendingPathComponent(".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("a209-window-\(scene.rawValue)-\(mode).png")
        let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)), result = try #require(context.makeImage())
        CGImageDestinationAddImage(target, result, nil)
        #expect(CGImageDestinationFinalize(target))
    }
}
