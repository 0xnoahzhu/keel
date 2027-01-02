import Foundation
import KeelDomain
import KeelMock

/// What happens in a rehearsal, one line each: `docs/dev/hand/gateway.sh NAME <words>`.
package enum RehearsalCommands {
    package static let help = """
        quiet | lively                      no prices any more, prices again
        drop                                the socket ends; a new one is taken
        server off | on | on lost           1100; 1102; 1101
        server on nohistory                 1102 that names ushmds as missing: no question for history is answered until `history on`
        server silent [nohistory]           1100, price farms break and return with standing figures, 1102; old lines stay silent
        data off | on                       2103; 2104
        history off | on                    2105 and every question fails; 2106
        profit off | on                     the profit of the account does not come; it comes
        restart                             the nightly restart: away for twenty seconds
        sleep | wake                        nothing answers; what was asked meanwhile is answered
        fill SYMBOL PRICE [SHARES]          fills the working order of this symbol
        price SYMBOL PRICE                  the stock jumps there and goes on from there
        foreign BUY|SELL SHARES SYMBOL LIMIT|MKT      an order of TWS
        refuse CODE TEXT                    the next order or preview is refused
        lose | tell                         the next order arrives and its answer is lost (a list that is asked for has it); it is told now
        refusecancel CODE TEXT              the next cancel is refused: 135, 161, 10147 or 10148; 202 says it is gone and leaves it at work
        losecancel                          the next cancel is heard, and nothing answers it: the order stays at work
        gone NUMBER                         the order with this permanent number (see `orders`) is cancelled, as by somebody at TWS
        compete on | off                    10197
        halt SYMBOL [off]                   trading stops, and goes on
        openorders off | on                 who asks for the open orders hears nothing; the list comes late
        earlierprints off | on              a tape that is opened begins without the prints of before
        untraded SYMBOL                     no trade today: only the close, for every line that is opened from now on
        news SYMBOL HEADLINE
        bulletin TEXT
        account KEY VALUE                   a figure of the account, for example ExcessLiquidity -500
        messages | orders | faults          what came in; the orders; what the mock could not read and the rules of IB that were broken
        """

    private struct Misunderstood: Error {}

    /// Does one line and says what came of it.
    package static func run(_ line: String, on gateway: MockGateway) async -> String {
        let words = line.split(separator: " ").map(String.init)
        guard let first = words.first else { return "" }
        do { return try await act(first, Array(words.dropFirst()), on: gateway) } catch { return "not understood: \(line)\n\(help)" }
    }

    private static func isOn(_ words: [String]) throws -> Bool {
        switch words.first {
        case "on": true
        case "off": false
        default: throw Misunderstood()
        }
    }

    private static func price(_ text: String?) throws -> Double {
        guard let price = text.flatMap({ Double($0) }), price.isFinite, price > 0 else { throw Misunderstood() }
        return price
    }

    private static func act(_ word: String, _ rest: [String], on gateway: MockGateway) async throws -> String {
        let text = rest.dropFirst().joined(separator: " ")
        switch word {
        case "help": return help
        case "quiet", "lively":
            await gateway.setQuiet(word == "quiet")
        case "drop":
            await gateway.dropConnections()
        case "server":
            if rest.first == "silent" {
                await gateway.outageWithSilentOldLines(withoutHistory: rest.dropFirst().first == "nohistory")
                break
            }
            let isOn = try isOn(rest)
            let how = rest.dropFirst().first
            guard isOn else {
                await gateway.loseServer()
                break
            }
            await gateway.restoreServer(keepingData: how != "lost", withoutHistory: how == "nohistory")
        case "data": await gateway.setPriceFarm(isConnected: try isOn(rest))
        case "history": await gateway.setHistoryFarm(isConnected: try isOn(rest))
        case "profit": await gateway.holdBackProfit(try !isOn(rest))
        case "restart": await gateway.restart()
        case "sleep": await gateway.hang()
        case "wake": await gateway.resume()
        case "fill": return try await fill(rest, on: gateway)
        case "price":
            guard rest.count == 2 else { throw Misunderstood() }
            guard await gateway.jump(rest[0].uppercased(), to: try price(rest[1])) else { return "no such stock: \(rest[0])" }
        case "foreign":
            guard rest.count == 4, ["BUY", "SELL"].contains(rest[0].uppercased()), let shares = Decimal(string: rest[1]), shares > 0 else { throw Misunderstood() }
            let isMarket = rest[3].uppercased() == "MKT"
            let limit = isMarket ? nil : try price(rest[3])
            let number = await gateway.addForeignOrder(
                rest[2].uppercased(), rest[0].uppercased(), shares, isMarket ? "MKT" : "LMT", limit: limit, tif: "DAY", outside: true
            )
            guard let number else { return "no such stock: \(rest[2])" }
            return "ok, its permanent number is \(number); IB tells nobody of it, one has to ask"
        case "refuse":
            guard let code = rest.first.flatMap({ Int($0) }), !text.isEmpty else { throw Misunderstood() }
            await gateway.refuseNextOrder(code: code, text: text)
        case "lose": await gateway.loseNextAnswer()
        case "tell": await gateway.tellLostAnswers()
        case "refusecancel":
            guard let code = rest.first.flatMap({ Int($0) }), !text.isEmpty else { throw Misunderstood() }
            await gateway.refuseNextCancel(code: code, text: text)
        case "losecancel": await gateway.interruptNext("CancelOrderRequest", .silence)
        case "gone":
            guard let number = rest.first.flatMap({ Int64($0) }), await gateway.book.working.contains(where: { $0.permId == number }) else {
                return "no such working order"
            }
            await gateway.cancelFromOutside(permId: number)
        case "compete": await gateway.compete(try isOn(rest))
        case "halt":
            guard let symbol = rest.first?.uppercased() else { throw Misunderstood() }
            guard await gateway.market.instrument(symbol) != nil else { return "no such stock: \(symbol)" }
            await gateway.halt(symbol, rest.dropFirst().first != "off")
        case "openorders": await gateway.holdBackOrders(try !isOn(rest))
        case "earlierprints": await gateway.setPartsOfEarlierPrints(try isOn(rest) ? 1 : 0)
        case "untraded":
            guard let symbol = rest.first?.uppercased() else { throw Misunderstood() }
            guard await gateway.leaveUntraded(symbol) else { return "no such stock: \(symbol)" }
        case "news": try await news(rest.first, text, on: gateway)
        case "bulletin":
            guard !rest.isEmpty else { throw Misunderstood() }
            let number = (await gateway.market.bulletins.map(\.number).max() ?? 0) + 1
            await gateway.publish(WireBulletin(number: number, text: rest.joined(separator: " "), exchange: ""))
        case "account":
            guard let key = rest.first, !text.isEmpty else { throw Misunderstood() }
            if await gateway.market.account.money[key] != nil {
                guard let amount = Double(text) else { throw Misunderstood() }
                await gateway.setAccount(money: [key: amount])
            } else {
                await gateway.setAccount(plain: [key: text])
            }
        case "messages": return await messages(gateway)
        case "orders": return await orders(gateway)
        case "faults": return await faults(gateway)
        default: throw Misunderstood()
        }
        return "ok"
    }

    private static func fill(_ rest: [String], on gateway: MockGateway) async throws -> String {
        guard rest.count == 2 || rest.count == 3 else { throw Misunderstood() }
        let shares = rest.count == 3 ? Decimal(string: rest[2]) : nil
        if rest.count == 3, shares ?? 0 <= 0 { throw Misunderstood() }
        let price = try price(rest[1])
        guard let order = await gateway.workingOrder(of: rest[0].uppercased()) else { return "no working order in \(rest[0].uppercased())" }
        let wanted = min(shares ?? order.remaining, order.remaining)
        await gateway.fill(permId: order.permId, shares: wanted, price: price)
        return "ok, \(order.order.text("action")) \(wanted) at \(WireNumber.text(price))"
    }

    private static func news(_ symbol: String?, _ text: String, on gateway: MockGateway) async throws {
        guard let symbol = symbol?.uppercased(), !text.isEmpty else { throw Misunderstood() }
        let count = await gateway.market.headlines.count
        await gateway.publish(WireHeadline(
            at: gateway.clock.now, provider: "BRFG", article: "BRFG$\(String(format: "%08x", 0x2b3c_0000 + count))", text: text, symbols: [symbol],
            body: "<html><body><p>\(text).</p></body></html>"
        ))
    }

    private static func messages(_ gateway: MockGateway) async -> String {
        let counts = await gateway.messageCounts
        let changes = counts.filter(\.isChange).reduce(0) { $0 + $1.count }
        return (["changing: \(changes)"] + counts.filter(\.isChange).map { "  \($0.count) \($0.name)" } + ["reading:"]
            + counts.filter { !$0.isChange }.map { "  \($0.count) \($0.name)" }
            + ["most in one second: \(await gateway.mostMessagesInASecond)"]).joined(separator: "\n")
    }

    private static func orders(_ gateway: MockGateway) async -> String {
        let book = await gateway.book
        func line(_ order: WireBookedOrder) -> String {
            let price = order.order.real("lmtPrice").map { " " + WireNumber.text($0) } ?? ""
            let stop = order.order.real("auxPrice").map { " stop " + WireNumber.text($0) } ?? ""
            return "  \(order.permId) client \(order.clientId.map(String.init) ?? "-") \(order.contract.text("localSymbol")) \(order.order.text("action")) "
                + "\(order.quantity) \(order.type)\(price)\(stop) \(order.order.text("tif")) \(order.status), filled \(order.filled)"
        }
        return (["working:"] + book.working.map(line) + ["finished:"] + book.finished.map(line)).joined(separator: "\n")
    }

    private static func faults(_ gateway: MockGateway) async -> String {
        func list(_ title: String, _ lines: [String]) -> [String] { ["\(title): \(lines.count)"] + lines.suffix(30).map { "  " + $0 } }
        return (list("could not be read", await gateway.wireFaults) + list("rules of IB broken", await gateway.brokenRules)
            + list("refused otherwise", await gateway.otherRefusals)).joined(separator: "\n")
    }
}
