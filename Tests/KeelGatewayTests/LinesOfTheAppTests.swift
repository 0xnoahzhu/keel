import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelMock
@testable import KeelStorage

/// The whole app over a socket of this Mac with the fifty lines that TWS leaves to it, whose own list holds the other fifty of the
/// login (`A201`): a list, the strip, the positions, a chain and a strategy want more than that (`PLAN.md` `A97`).
@Suite("A97: fifty lines for the whole app", .serialized)
@MainActor
struct LinesOfTheAppTests {
    private func comes(_ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ isTrue: () async -> Bool) async {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            guard ContinuousClock.now < end else {
                Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// What VoiceOver reads in the drawn parts of a page, with its place on the screen.
    private func spoken(in view: NSView) -> [(label: String, help: String, frame: CGRect)] {
        guard !view.isHidden else { return [] }
        let own = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.map {
            (label: $0.accessibilityLabel() ?? "", help: $0.accessibilityHelp() ?? "", frame: $0.accessibilityFrame())
        }
        return own + view.subviews.flatMap { spoken(in: $0) }
    }

    private func opens(orders: Bool = false, linesOfTWS: Int? = nil, _ work: @MainActor (KeelStore, MainWindowController, MockGateway) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a97-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded
        )
        if let linesOfTWS { await gateway.setProgram(.tws(listLines: linesOfTWS)) }
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: !orders)
        )
        var words = ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port)\(orders ? " orders" : "")", "KEEL_TEST_CLOCK": Rehearsal.word(for: start)]
        if !orders { words["KEEL_READ_ONLY"] = "1" }
        let environment = words
        let app = AppDelegate(
            isHeadless: true, customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log,
                    rehearsal: Rehearsal(environment: environment)
                )
            },
            environment: environment
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        // The app without a screen has pages of its own: two chains would declare what they read in the same place.
        await app.mainWindowController?.shutdown()
        let controller = MainWindowController(store: store, createLiveWindow: true)
        var failure: (any Error)?
        do { try await work(store, controller, gateway) } catch { failure = error }
        controller.window?.close()
        await app.performGracefulQuit()
        life.cancel()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    @Test("The stock, the strip, the positions and the legs go on moving while the chain is scrolled, another expiry is chosen and after an outage")
    func fiftyLines() async throws {
        try await opens(linesOfTWS: 50) { store, controller, gateway in
            let content = try #require(controller.window?.contentView)
            let chain = controller.tradePageViewController.optionChainViewController
            @MainActor func drawn() {
                controller.tradePageViewController.view.needsLayout = true
                content.layoutSubtreeIfNeeded()
            }
            @MainActor func id(_ symbol: String) -> String { store.knownContract(forSymbol: symbol)?.id ?? symbol }
            /// Nobody has taken the line of any of them, and a new price has come for those that trade all the time.
            @MainActor func stillMove(_ when: String, legs: [Contract], sourceLocation: SourceLocation = #_sourceLocation) async {
                let kept = [id("NVDA")] + ["SPX", "NDX", "RUT", "VIX"].map(id) + store.effectivePositions.map(\.contract.id) + legs.map(\.id)
                await comes("\(when): all have a line", sourceLocation: sourceLocation) {
                    drawn()
                    return Set(kept).isDisjoint(with: store.market.contractIdsWithoutLine[.quote] ?? [])
                        && kept.allSatisfy { store.market.linePlan.lined.contains($0) }
                }
                let before = store.clock.now
                await comes("\(when): new prices", sourceLocation: sourceLocation) {
                    drawn()
                    return ["NVDA", "AAPL", "SPX"].allSatisfy { symbol in
                        if case .ready(let quote, let asOf) = store.market.quote(symbol: symbol) { asOf > before && !quote.feedKind.isFrozen } else { false }
                    }
                }
                // Settled at what the login has left: neither far below it, nor above it.
                var held: [Int] = []
                await comes("\(when): the lines that are free are used", sourceLocation: sourceLocation) {
                    drawn()
                    held.append(await gateway.openLines.filter { $0.hasPrefix("quotes") }.count)
                    return (46...50).contains(held.last ?? 0)
                }
                #expect(held.allSatisfy { $0 <= 50 }, "\(when): \(held.suffix(20))", sourceLocation: sourceLocation)
            }

            await comes("positions") { store.connectionState.isConnected && store.effectivePositions.count == 12 }
            #expect(await store.selectWatchlist(id: "mine") || store.selectedWatchlistId == "mine")
            for symbol in ["NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ", "AVGO", "TSM", "IWM", "GOOGL", "NFLX", "INTC", "KO", "TLT", "SMCI"] {
                _ = await store.commitWatchlistAddSymbol(symbol)
            }
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await comes("the strikes") { drawn(); return chain.viewModel.snapshot?.rows.isEmpty == false }
            await comes("a price at the money") {
                drawn()
                guard let chain = chain.viewModel.snapshot?.chain else { return false }
                return chain.rows[chain.atmIndex].call.ask != nil && chain.rows[chain.atmIndex].call.standingSince == nil
            }
            await stillMove("the chain is open", legs: [])

            // More strikes than lines: the nearest are live, the page says how many, and the others have figures too.
            // IBKR has refused the lines beyond those (101): Keel has settled below its 95, and tries five more once a minute.
            await comes("the ceiling settled") {
                drawn()
                guard let lines = store.market.strikeLines else { return false }
                return (45...56).contains(lines.ceiling) && lines.live < lines.wanted
            }
            await comes("the page says how many are live") {
                drawn()
                guard let lines = store.market.strikeLines else { return false }
                return chain.viewModel.header.notices.contains { $0.text == "\(lines.live) of \(lines.wanted) contracts live" }
            }
            // A narrow window says it too, inside the window, though the first line has no room beside the buttons.
            let window = try #require(controller.window)
            let wide = window.frame.size
            window.setContentSize(NSSize(width: 1100, height: 900))
            var seen = ""
            await comes("the narrow page says it") {
                drawn()
                guard let lines = store.market.strikeLines else { return false }
                let said = spoken(in: chain.view).filter { $0.label.contains("contracts live") }
                let page = window.convertToScreen(chain.view.convert(chain.view.bounds, to: nil))
                seen = "\(lines) \(said) in \(page)"
                return !said.isEmpty && said.allSatisfy {
                    $0.label.contains("\(lines.live) of \(lines.wanted) contracts live") && $0.help.contains("\(lines.ceiling)") && page.contains($0.frame)
                }
            }
            #expect(seen.contains("Greeks"), "\(seen)")
            window.setContentSize(wide)

            await comes("the strikes without a line have a price that says its time") {
                drawn()
                let without = Set(store.market.linePlan.strikesWithoutLine.compactMap { $0.option?.strike })
                let rows = chain.viewModel.snapshot?.rows.filter { without.contains($0.strike) } ?? []
                return !rows.isEmpty && rows.allSatisfy { $0.put.hasFigures || $0.call.hasFigures }
            }

            #expect(await chain.applyStrategyTemplate(.straddle))
            let legs = chain.viewModel.builder.legContracts
            #expect(legs.count == 2)
            await stillMove("a strategy", legs: legs)

            let first = try #require(chain.viewModel.expiryId)
            let other = try #require(chain.viewModel.environment.expirations.last { $0.id != first }?.id)
            Task { await chain.selectExpiry(other) }
            await comes("the other expiry") { drawn(); return chain.viewModel.expiryId == other && chain.viewModel.phase == .chain }
            let strikes = chain.viewModel.snapshot?.rows.map(\.strike) ?? []
            chain.chainTableView.scrollStrikeIntoView(try #require(strikes.first))
            await stillMove("another expiry, scrolled", legs: legs)

            // The price of a leg follows its stock, though the page shows another expiry.
            @MainActor func debit() -> Double? { legs.first.flatMap { store.market.quote($0).value?.midpoint } }
            let before = try #require(debit())
            #expect(await gateway.jump("NVDA", to: 195))
            await comes("the leg follows") { drawn(); return abs((debit() ?? before) - before) > 1 }

            await gateway.dropConnections()
            await comes("the outage") { !store.connectionState.isConnected }
            await comes("connected again") { store.connectionState.isConnected }
            await stillMove("after the outage", legs: legs)
            // No rule was broken but the number of lines, which nobody can know before the first 101; and Keel does not ask again and again.
            let refused = await gateway.brokenRules
            #expect(refused.allSatisfy { $0.contains(" 101 ") }, "\(refused.filter { !$0.contains(" 101 ") })")
            #expect(!refused.isEmpty && refused.count <= 150, "\(refused.count) refusals")
        }
    }

    @Test("While the strikes are on their way the expiries stay, every key counts, and the question for an expiry that was left goes back")
    func anotherExpiry() async throws {
        try await opens(orders: true) { store, controller, gateway in
            let window = try #require(controller.window)
            let chain = controller.tradePageViewController.optionChainViewController
            @MainActor func drawn() {
                controller.tradePageViewController.view.needsLayout = true
                window.contentView?.layoutSubtreeIfNeeded()
            }
            @MainActor func presses(_ character: Int, code: UInt16) throws {
                let text = String(try #require(UnicodeScalar(character)))
                window.sendEvent(try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
                )))
            }
            await comes("positions") { store.connectionState.isConnected && store.effectivePositions.count == 12 }
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await comes("the strikes") { drawn(); return chain.viewModel.phase == .chain }
            let expiries = chain.viewModel.environment.expirations.map(\.id)
            let shown = try #require(chain.viewModel.expiryId)
            let start = try #require(expiries.firstIndex(of: shown))
            let steps = min(4, expiries.count - 1 - start)
            #expect(steps > 1)
            chain.chainTableView.keyboardView.takeKeyboard()
            await comes("the figures of the head") { drawn(); return chain.viewModel.header.impliedVolatilityText != nil }
            let place = chain.expiryStripView.frame
            /// The strikes for which a line was asked, of the expiries chosen from here on.
            @MainActor func strikesAsked() async -> Set<Double> {
                Set(await gateway.requests(named: "MarketDataRequest").filter { !$0.flag("snapshot") }.compactMap { $0.group("contract") }.filter { contract in
                    let day = contract.text("lastTradeDateOrContractMonth")
                    return !day.isEmpty && expiries[(start + 1)...].contains { $0.hasPrefix(day) }
                }.compactMap { Double($0.text("strike")) })
            }
            let before = await strikesAsked()

            await gateway.hang()
            for step in 1...steps {
                try presses(NSRightArrowFunctionKey, code: 124)
                #expect(chain.viewModel.expiryId == expiries[start + step], "Key \(step)")
            }
            drawn()
            #expect(chain.viewModel.isWaitingForStrikes && !chain.expiryStripView.isHidden && chain.viewModel.header.lastText != "\u{2014}")
            #expect(chain.expiryStripView.strip.chips.contains { $0.isSelected && $0.id == expiries[start + steps] })
            #expect(window.firstResponder === chain.chainTableView.keyboardView)
            #expect(chain.expiryStripView.frame == place, "The expiries stay where they are.")
            await gateway.resume()
            await comes("the strikes of the last one") { drawn(); return chain.viewModel.phase == .chain }
            await comes("a price at the money of it") {
                drawn()
                guard let chain = chain.viewModel.snapshot?.chain else { return false }
                return chain.rows[chain.atmIndex].call.ask != nil
            }
            let seen = Set(chain.chainTableView.visibleStrikes)
            let far = await strikesAsked().subtracting(before).filter { strike in !seen.contains { abs($0 - strike) <= 10 } }
            #expect(far.isEmpty, "Nothing was asked for where the table stood for a moment: \(far.sorted())")
            #expect(chain.viewModel.expiryId == expiries[start + steps])

            // The way back is there at once: the chain was seen a moment ago.
            for _ in 1...steps { try presses(NSLeftArrowFunctionKey, code: 123) }
            #expect(chain.viewModel.expiryId == expiries[start] && chain.viewModel.phase == .chain)

            // One template, one preview.
            await comes("prices") {
                drawn()
                guard let chain = chain.viewModel.snapshot?.chain else { return false }
                return chain.rows[chain.atmIndex].call.ask != nil && chain.rows[chain.atmIndex].put.ask != nil
            }
            // It is asked for as soon as both legs have a price of now: those of a moment ago stand still.
            #expect(await chain.applyStrategyTemplate(.straddle))
            await comes("the margin") { drawn(); return chain.viewModel.builder.preview != nil }
            try? await Task.sleep(for: .seconds(1))
            var previews = await gateway.requests(named: "PlaceOrderRequest").count
            #expect(previews == 1, "\(previews)")

            // One that IBKR refuses is not asked for again at every price: its words stand there. Another strategy is asked for at once.
            await gateway.refuseNext("PlaceOrderRequest", code: 201, text: "Order rejected - reason:margin unknown")
            #expect(await chain.applyStrategyTemplate(.ironCondor))
            let refused = store.clock.now
            await comes("prices for some seconds") { drawn(); return store.clock.now.timeIntervalSince(refused) > 5 }
            #expect(chain.viewModel.builder.previewSubject == nil)
            previews = await gateway.requests(named: "PlaceOrderRequest").count
            #expect(previews == 2, "\(previews)")
            #expect(await chain.applyStrategyTemplate(.longCall))
            await comes("the margin of the next one") { drawn(); return chain.viewModel.builder.preview != nil }
            previews = await gateway.requests(named: "PlaceOrderRequest").count
            #expect(previews == 3, "\(previews)")

            // Six clicks into the chain make one strategy, and one question when they have come to rest (`A121`).
            let rows = try #require(chain.viewModel.snapshot?.chain)
            let strike = rows.rows[rows.atmIndex].strike
            for _ in 0..<6 {
                #expect(chain.clickOptionCell(strike: strike, right: .put, side: .buy))
                try? await Task.sleep(for: .milliseconds(40))
            }
            await comes("one more question") { drawn(); return await gateway.requests(named: "PlaceOrderRequest").count > 3 }
            try? await Task.sleep(for: .seconds(1))
            previews = await gateway.requests(named: "PlaceOrderRequest").count
            #expect(previews == 4, "\(previews)")
        }
    }
}
