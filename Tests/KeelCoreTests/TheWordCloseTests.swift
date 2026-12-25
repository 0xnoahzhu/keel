import Foundation
import Testing
@testable import KeelCore

/// Close is said of positions only (the owner, 2026-12-24; `PLAN.md` `A125`, 1).
@Suite("KeelCore A125: the word Close")
struct TheWordCloseTests {
    /// What says Close and speaks of no position, order, market or price.
    private static let exceptions: Set<String> = [
        // The entry of the menu File that every program of the Mac has.
        "menu.item.closeWindow",
        // Read aloud only: the round button of a panel.
        "panel.close",
        // Keel itself was not running, or a connection ended.
        "notifications.missed.closed.many", "notifications.missed.closed.one",
        "notifications.missed.closed.body", "settings.alerts.missed", "alerts.status.crossedWhileClosed", "alerts.status.whileClosed",
        "alerts.status.crossedSoundsAfter",
        "gateway.problem.notPaper", "gateway.fact.notPaper",
        "phrase.makeOrderCondition", "notifications.fact.sample.levelGuide", "notifications.text.closedInOutage",
    ]

    /// Words beside which Close is that of a position, an order, a market, a session or a price.
    private static let subjects = [
        "position", "order", "market", "trade", "trading", "auction", "hours", "price", "previous", "prev.", "regular", " et", "buy", "sell",
        "assigned", "exercised", "roll", "minutes before", "today", "tomorrow", "%@ close", "cancels", "leaves", "to close", "earnings",
    ]

    /// Texts of one or two words, and sentences that name their subject only by a gap: what each of them closes.
    private static let looked: [String: String] = [
        "session.closed": "market", "strip.closedTag": "market", "peek.fact.w.closed": "market", "quote.close": "price",
        "portfolio.action.close": "position", "portfolio.priceCell.atClose": "price",
        "portfolio.column.prev": "price", "portfolio.cell.closed": "market",
        "ticket.typeGroup.auction": "auction", "ticket.type.limitOnClose": "order",
        "ticket.what.limitOnClose": "order", "ticket.fact.footClose": "auction",
        "ticket.fact.footLimitOnClose": "order", "peek.fact.t.wordLimitOnClose": "order",
        "peek.fact.t.kindLimitOnClose": "order", "trade.extendedCloseLine": "price",
        "replayBar.closedHalfDay": "market", "session.toolbar.closedNext": "market",
        "ticket.hours.closesEarly": "market", "tradeDetail.earn.afterClose": "market", "peek.term.afterClose": "market",
        "options.net.dayHelp.weekday": "market",
        "tradeDetail.tip.auctionFrom": "market", "peek.range.1yTip": "price",
        "peek.fact.p.closeCost": "position", "peek.fact.p.closeBring": "position", "cards.about.open": "position",
        "portfolio.figure.help.netLiq": "position",
    ]

    @Test("English: a text that says Close speaks of a position, an order, a market or a price")
    func english() {
        let localizer = Localizer.english
        for key in Localizer.allKeys(for: .english) {
            let text = localizer.string(key)
            guard text.lowercased().firstMatch(of: #/\bclos(e|es|ed|ing)\b/#) != nil else { continue }
            let speaksOfIt = Self.subjects.contains { text.lowercased().contains($0) } || Self.looked[key] != nil
            #expect(speaksOfIt || Self.exceptions.contains(key), "\(key): \(text)")
        }
        for key in ["portfolio.action.close", "peek.fact.b.close", "menu.item.closePosition"] {
            #expect(localizer.string(key).hasPrefix("Close"), "a position is still closed: \(key)")
        }
    }

    @Test("Chinese: the word for shutting is said of a thing that is switched off, and of what stands on the list")
    func chinese() {
        let localizer = Localizer(language: .simplifiedChinese)
        let shutting = "\u{5173}\u{95ED}"
        for key in Localizer.allKeys(for: .simplifiedChinese) where localizer.string(key).contains(shutting) {
            // An alert, a switch or a tool is off: Chinese has the same word for it, English says Off.
            let isOff = Localizer.english.string(key).lowercased().firstMatch(of: #/\boff\b/#) != nil
            #expect(isOff || Self.exceptions.contains(key), "\(key): \(localizer.string(key))")
        }
    }

    @Test("The exceptions are needed: each still says it")
    func exceptionsStand() {
        for key in Self.exceptions {
            #expect(Localizer.english.string(key).lowercased().contains("clos"), "\(key)")
        }
    }

    @Test("What the owner named", arguments: [
        ("menu.item.closeQuickLook", "Hide Quick Look"), ("a11y.quickLookCloseHelp", "Hide the preview"),
        ("peek.fact.t.closePreview", "Hide the preview"), ("portfolio.whatif.close", "Done"), ("portfolio.whatif.tip.close", "End What If (Esc)"),
        ("mac.import.close", "Done"), ("alertwin.cancel.tip", "Leave without adding (Esc)"),
        ("chartsPage.backTip", "Show this set on the Charts page"), ("shortcuts.pointer.escape", "Cancel, leave or unpin"),
        ("shortcuts.lists.quickLook", "Show or hide Quick Look"), ("panel.close", "Close this panel"),
        ("peek.fact.b.close", "Close Position\u{2026}"),
    ])
    func words(key: String, text: String) {
        #expect(Localizer.english.string(key) == text)
        #expect(Localizer(language: .simplifiedChinese).string(key) != text)
    }
}
