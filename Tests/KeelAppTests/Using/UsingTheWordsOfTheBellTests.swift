import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A124: what Keel says comes out of the bell and goes by itself, in the real window.
@Suite("Using the app: the words that come out of the bell")
@MainActor
struct UsingTheWordsOfTheBellTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func said(_ user: AppUser) -> String { user.store.toldNotices.map(\.spoken).joined(separator: " | ") }

    /// It stands in the free room between the search field and the bell, whole, and over nothing.
    private func standsWell(_ user: AppUser, in width: CGFloat) throws {
        let capsule = try #require(user.capsule), place = user.place(of: capsule)
        #expect(place.width <= (width < 1440 ? 268.5 : 400.5), "\(place)")
        #expect(!place.intersects(user.place(of: user.bar.searchField)), "\(place) over \(user.place(of: user.bar.searchField))")
        #expect(place.maxY <= user.place(of: user.controller.marketStripView).minY + 0.5)
        #expect(place.maxX <= user.window.frame.width)
        for text in user.drawnTexts(in: capsule) {
            #expect(!text.isCutOff, "\(text)")
        }
    }

    @Test("Narrow, ordinary and wide window, light and dark: it takes the free room and moves nothing", arguments: [960.0, 1440, 1900], [AppearanceThemeChoice.light, .dark])
    func widths(_ width: Double, _ theme: AppearanceThemeChoice) async throws {
        try await AppUser.opensKeel(width: width, height: 700, settings: KeelSettings(theme: theme)) { user in
            let page = user.place(of: user.controller.portfolioPageViewController.view)
            user.store.tell(.warning, "exclamationmark.triangle", "Order waits for its cancel", "Sell 600 NVDA, limit 230.00", goal: .orders)
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            try standsWell(user, in: width)
            #expect(user.place(of: user.controller.portfolioPageViewController.view) == page)
            await user.waits(.seconds(12))
            #expect(await user.waits { user.capsule == nil })
            #expect(user.place(of: user.controller.portfolioPageViewController.view) == page)
        }
    }

    @Test("Connection cut and back: it stays out with Reconnect, its number is at the bell, and it says that it is back", arguments: languages, [960.0, 1440])
    func outage(_ language: AppLanguageChoice, _ width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: 640, settings: KeelSettings(language: language)) { user in
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { user.capsule?.notice?.stays == true })
            await user.settle()
            try standsWell(user, in: width)
            let capsule = try #require(user.capsule)
            #expect(await user.waits { user.sight.views(of: KeelButton.self, in: capsule).count == 1 })
            await user.waits(.seconds(20))
            #expect(user.capsule?.notice?.stays == true, "\(said(user))")
            await user.broker.setConnectionUp(true)
            #expect(await user.waits { user.store.connectionState.isConnected })
            #expect(await user.waits { user.store.toldNotices.contains { $0.title == user.store.localizer.string("notice.back.title") } }, "\(said(user))")
            // Lost once more while it says that it is back.
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected && user.capsule?.notice?.stays == true }, "\(said(user))")
            await user.broker.setConnectionUp(true)
            #expect(await user.waits { user.store.connectionState.isConnected })
            await user.waits(.seconds(20))
            #expect(await user.waits { user.capsule == nil })
        }
    }

    /// An order below the market from the order window, as a person sends it.
    private func sends(_ user: AppUser) async throws {
        try await user.click(.row("NVDA", in: PortfolioTableView.self))
        await user.press("b")
        try await user.click(.named("Limit price", in: OrderFormView.self))
        await user.type("170.5")
        await user.press(.tab)
        try await user.click(.named("Review\u{2026}"))
        #expect(await user.nowSees(.kind(OrderReviewView.self)))
        #expect(await user.waits { !user.isReviewYoung })
        await user.press(.return)
    }

    @Test("An order that is sent is told once, with what it is")
    func sent() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            try await sends(user)
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.limitPrice == 170.5 } })
            #expect(await user.waits { user.store.toldNotices.contains { $0.fact == "sent" } }, "\(said(user))")
            await user.waits(.seconds(3))
            let told = user.store.toldNotices.filter { $0.key != nil }
            #expect(told.count == 1 && told[0].title.hasPrefix("Sent: Buy ") && told[0].text.contains("170.50"), "\(said(user))")
        }
    }

    @Test("A rejected order is told as an error and stands unread at the bell; a click on the capsule opens the orders")
    func rejected() async throws {
        try await AppUser.opensKeel(likeGateway: true) { user in
            try await sends(user)
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.limitPrice == 170.5 } })
            let order = try #require(user.store.liveOpenOrders.first { $0.limitPrice == 170.5 })
            await user.broker.say([.orderRejected(accountId: order.accountId, orderId: order.id, code: 201, reason: "No buying power.")])
            #expect(await user.waits { user.store.toldNotices.contains { $0.tone == .error } }, "\(said(user))")
            #expect(user.store.notificationEntries.contains { $0.item.isUnread && ($0.item.title + $0.item.body).lowercased().contains("reject") })
            #expect(await user.waits { user.capsule?.notice?.tone == .error })
            await user.settle()
            try await user.click(.view(try #require(user.capsule)))
            // The order itself says why, in the list of the orders.
            #expect(await user.waits { user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == .orders })
        }
    }

    @Test("A list that is deleted and a setting that is changed say nothing, and no word in the window offers Undo")
    func quiet() async throws {
        try await AppUser.opensKeel { user in
            let list = try #require(user.store.watchlists.first { !$0.isAutomatic })
            if await user.store.requestDeleteWatchlist(id: list.id) { _ = await user.store.confirmPendingWatchlistDeletion() }
            try await user.store.changeSetting(.lockSound(!user.store.settings.lockSoundEnabled))
            await user.settle()
            #expect(user.capsule?.notice.map { $0.title == user.store.localizer.string("notice.tip.title") } != false, "\(said(user))")
            #expect(!user.drawnTexts().contains { $0.text.contains("Undo") } && !user.sees("Undo"))
        }
    }

    @Test("The pointer over it holds it, and it goes after the pointer has left")
    func pointer() async throws {
        try await AppUser.opensKeel { user in
            user.store.tell(.info, "checkmark", "Alert added", "NVDA rises above 190.00")
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            try await user.hover(over: .view(try #require(user.capsule)))
            await user.waits(.seconds(20))
            #expect(user.capsule != nil)
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            await user.waits(.seconds(3))
            #expect(await user.waits { user.capsule == nil })
        }
    }

    @Test("The bell is opened with the pointer while a word is out: when its list is closed the word comes back, and still goes by itself")
    func bellOpened() async throws {
        try await AppUser.opensKeel { user in
            user.store.tell(.warning, "exclamationmark.triangle", "Change refused", "Buy 100 NVDA", goal: .orders)
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            #expect(await user.waits { user.capsule == nil })
            await user.press(.escape)
            #expect(await user.waits { user.capsule != nil })
            await user.waits(.seconds(20))
            #expect(await user.waits { user.capsule == nil })
        }
    }

    @Test("The next one that comes under the pointer is held as well, and the number of an attempt that goes up is no new arrival")
    func pointerAndAttempts() async throws {
        try await AppUser.opensKeel { user in
            user.store.tell(.info, "checkmark", "Alert added", "NVDA rises above 190.00")
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            try await user.hover(over: .view(try #require(user.capsule)))
            user.store.endNotice(try #require(user.store.notice?.id))
            user.store.tell(.info, "checkmark", "Alert changed", "NVDA rises above 191.00")
            await user.waits(.seconds(20))
            #expect(user.capsule?.notice?.title == "Alert changed", "\(said(user))")

            let capsule = NoticeCapsuleView(theme: user.controller.theme)
            var arrivals = 0
            capsule.onArrival = { _ in arrivals += 1 }
            func lost(_ text: String) -> Notice { Notice(id: "connection", tone: .warning, symbolName: "wifi.slash", title: "Not connected", text: text, stays: true) }
            capsule.show(lost("attempt 1"), isAnimated: false)
            capsule.show(lost("attempt 2"), isAnimated: false)
            #expect(arrivals == 1 && capsule.notice?.text == "attempt 2")
        }
    }

    @Test("With Reduce Motion it has its whole size at once, fades, and goes as well")
    func reducedMotion() async throws {
        try await AppUser.opensKeel { user in
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            await user.settle()
            user.store.tell(.warning, "exclamationmark.triangle", "Change refused", "Buy 100 NVDA", goal: .orders)
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            try standsWell(user, in: 1440)
            #expect(user.capsule?.theme.reduceMotion == true && user.bar.bellGroup.layer?.animation(forKey: "swing") == nil)
            await user.waits(.seconds(12))
            #expect(await user.waits { user.capsule == nil })
        }
    }

    @Test("A marketable order fills: the bell says how much at which price, once, and a click opens what filled", arguments: languages)
    func filled(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: try Contract.stock("NVDA"), side: .buy, orderType: "MKT", quantity: 7))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(await user.waits { user.store.toldNotices.contains { $0.tone == .good } }, "\(said(user))")
            let fill = try #require(user.store.liveExecutions.first), told = user.store.toldNotices.filter { $0.tone == .good }
            #expect(told.count == 1 && told[0].title.contains("7") && told[0].title.contains("NVDA"), "\(said(user))")
            #expect(told[0].text == user.store.localizer.format("notice.order.inFull", KeelFormat.price(fill.price)), "\(said(user))")
            #expect(told[0].key?.hasPrefix("order-fill") == false, "a later word about the order finds it")
            #expect(await user.waits { user.capsule?.notice?.tone == .good })
            await user.settle()
            try await user.click(.view(try #require(user.capsule)))
            #expect(await user.waits { user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == .filled })
        }
    }

    @Test("The name of an option is not cut: a head that is too long goes on in the second line, and what follows stands behind it")
    func longHead() async throws {
        try await AppUser.opensKeel(width: 1280, height: 700) { user in
            user.store.tell(.good, "checkmark", "Bought 2 of 10 TSLA Dec 18 340 Put", "the last 1 at 9.07", goal: .filled)
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            try standsWell(user, in: 1280)
            let capsule = try #require(user.capsule), texts = user.drawnTexts(in: capsule).map(\.text)
            #expect(texts.contains { $0.contains("Dec 18 340 Put") && $0.contains("9.07") }, "\(texts)")
        }
    }

    @Test("VoiceOver hears it with one name, and it can be pressed")
    func spoken() async throws {
        try await AppUser.opensKeel { user in
            user.store.tell(.error, "xmark.octagon", "Order rejected", "No buying power", goal: .orders)
            #expect(await user.waits { user.capsule != nil })
            let capsule = try #require(user.capsule)
            #expect(capsule.isAccessibilityElement())
            #expect(capsule.accessibilityLabel()?.contains("Order rejected") == true && capsule.accessibilityLabel()?.contains("No buying power") == true)
            #expect(capsule.accessibilityPerformPress())
            #expect(await user.waits { user.store.navigation.page == .portfolio && user.store.portfolioState.activeTab == .orders })
        }
    }
}
