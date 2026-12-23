import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// File › Make Card… and its 30 styles (`PLAN.md` `A61`).
public enum CardSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "card-window") { ctx in try await open(ctx, .english) },
        SnapshotCase(name: "card-window-zh") { ctx in try await open(ctx, .simplifiedChinese) },
        SnapshotCase(name: "card-styles", size: stylesSize) { ctx in try await showStyles(ctx, .english) },
        SnapshotCase(name: "card-styles-zh", size: stylesSize) { ctx in try await showStyles(ctx, .simplifiedChinese) }
    ]

    /// Six beside each other, in five rows.
    fileprivate static let stylesSize = CGSize(width: 6 * 230, height: 5 * 322)

    @MainActor
    private static func showStyles(_ ctx: SnapshotContext, _ language: AppLanguageChoice) async throws {
        try await open(ctx, language)
        let sheet = CardContactSheet()
        try await sheet.fill(from: ctx.store)
        ctx.store.cards.close()
        ctx.windowController.workspaceRootView.addSubview(sheet)
    }

    /// The card of the last sale in the history of the sample day.
    @MainActor
    private static func open(_ ctx: SnapshotContext, _ language: AppLanguageChoice) async throws {
        try await ctx.store.setLanguage(language)
        await ctx.store.navigate(to: .portfolio)
        for _ in 0..<100 where ctx.store.tradeHistory.content.trades.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let sale = ctx.store.tradeHistory.content.trades.first { ctx.store.cards.hasCard($0.id) }
        ctx.store.cards.open(about: sale.map { .trade($0.id) })
        await ctx.settle()
    }
}

extension MakeCardSheet {
    func standsForItsPicture() async throws {
        try await body.page.holdStill()
    }
}

/// All styles beside each other, as they are saved: only for the pictures of the acceptance.
@MainActor
final class CardContactSheet: KeelFlippedView {
    private static let columns = 6, card = CGSize(width: 230, height: 322)

    init() {
        super.init(frame: CGRect(origin: .zero, size: CardSnapshots.stylesSize))
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The ground of the window between the cards.
    override func draw(_ dirtyRect: NSRect) {
        KeelTheme.default.background.setFill()
        bounds.fill()
    }

    func fill(from store: KeelStore) async throws {
        let page = CardPageView(log: store.log), window = CardPageView.hiddenWindow(CardPageView.paneSize)
        window.contentView = page
        defer {
            page.end()
            window.close()
        }
        let first = store.settings.cardChoices.style
        for (place, style) in CardStyle.all.enumerated() {
            await store.cards.choose(style)
            guard let model = store.cards.model() else { continue }
            page.show(model.page)
            let view = NSImageView(image: NSImage(data: try await page.picture()) ?? NSImage())
            view.imageScaling = .scaleProportionallyUpOrDown
            view.frame = CGRect(x: CGFloat(place % Self.columns) * Self.card.width, y: CGFloat(place / Self.columns) * Self.card.height, width: Self.card.width, height: Self.card.height).insetBy(dx: 10, dy: 14)
            addSubview(view)
        }
        await store.cards.choose(first)
    }
}
