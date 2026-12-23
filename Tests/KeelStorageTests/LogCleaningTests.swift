import Foundation
import Testing
import KeelDomain
@testable import KeelStorage

@Suite("What does not stand in the log")
struct LogCleaningTests {
    private func cleaner(_ bench: LogBench) -> LogCleaner {
        LogCleaner(accountsFile: bench.root.appending(path: "data/log-accounts.json"), homeDirectory: bench.home)
    }

    @Test("An invented word in each forbidden field, in every kind and every way of writing, is in no file")
    func forbiddenFields() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let log = writer.log
        let keys = [
            "pin", "newPIN", "pin_code", "password", "passcode", "salt", "checkValue", "derivedKey", "secret", "note",
            "orderNote", "alert-note", "notes", "headline", "headlines", "article", "articleBody", "bulletin", "typedText",
            "characters", "pattern", "query", "search", "comment", "host", "address", "gatewayName", "trustedIPs", "ip", "customerAccount",
            "submitter", "model", "modelCode", "accountAlias"
        ]
        var words: [String] = []
        func word() -> LogValue {
            words.append("Zebra\(["fish", "wood", "crossing"][words.count % 3])\(String(words.count, radix: 36))q")
            return .text(words[words.count - 1])
        }
        for kind in LogKind.allCases {
            for key in keys {
                log.write(kind, "said", LogFields([.init(key: key, value: word())]))
                log.write(kind, "deeper", ["inside": LogFields([.init(key: key, value: .list([word(), .fields([ "a": word()])]))])])
            }
        }
        for key in keys {
            log.count(.broker, "counted \(key)", of: "NVDA", LogFields([.init(key: key, value: word())]))
            log.count(.broker, "counted \(key)", of: "NVDA", LogFields([.init(key: key, value: word())]))
            log.writeWhenChanged(.state, "changed", of: key, LogFields([.init(key: key, value: word())]))
        }
        log.write(.press, "key", ["typed": word(), "text": word()])
        log.write(.gateway, "connected", ["name": word()])
        log.write(.view, "search", ["typed": word()])
        writer.end(why: "test")

        let everything = bench.everything()
        #expect(bench.reader.lines(kind: .press, event: "said").count == keys.count)
        #expect(everything.contains("\"note\":\"(hidden)\""))
        #expect(everything.contains("\"host\":\"gateway\""))
        #expect(words.count > 1_000)
        // Every one of them begins with it.
        let lowercased = everything.lowercased()
        if lowercased.contains("zebra") {
            Issue.record("\(words.filter { lowercased.contains($0.lowercased()) }.prefix(5))")
        }
    }

    @Test("A PIN is not written as a number either, but whether there is one may be said")
    func numbersAndFlags() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.app, "lock", ["pin": 483_920, "hasPin": true, "articleId": 99, "noteLength": 12, "note": 77_001])
        writer.writeWhatWaits()
        let line = try #require(bench.reader.lines(kind: .app).first)
        #expect(line["pin"]?.text == "(hidden)")
        #expect(line["hasPin"]?.flag == true)
        #expect(line["articleId"]?.integer == 99)
        #expect(line["noteLength"]?.integer == 12)
        #expect(line["note"]?.text == "(hidden)")
        #expect(!bench.everything().contains("483920"))
    }

    @Test("What was typed into an order and which symbol it was stand there")
    func allowed() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        writer.log.write(.order, "typed", ["typed": "184.35", "symbol": "NVDA", "note": "secret plan", "pinned": "bar"])
        let line = try #require(bench.reader.lines(kind: .order).first)
        #expect(line["typed"]?.text == "184.35")
        #expect(line["symbol"]?.text == "NVDA")
        #expect(line["pinned"]?.text == "bar")
        #expect(line["note"]?.text == "(hidden)")
    }

    @Test("Account numbers, addresses and the home folder are found in keys, events and free texts")
    func freeTexts() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let log = writer.log
        log.learn(.gateway("Trading-Mac.fritz.box"))
        log.learn(.account("XQ55AB12"))
        log.write(.error, "Order of DU7654321 refused", [
            "text": "Account DU7654321, not U1234567; see /Homes/somebody/Library/Keel and file:///Homes/somebody/x",
            "other": "du7654321,DF7654322:NVDA_xU1234567y and XQ55AB12",
            "byAccount": ["DU7654321": 5],
            "accountId": 8_765_432,
            "error": ["text": "No answer from trading-mac.fritz.box:4242, 192.168.1.23:4242, fe80::1c2a:3bff, ::1 or Mac-Studio.local."],
            "beginning": LogValue.bytes(Array("\u{0}9\u{0}DU7654321\u{0}".utf8)),
            "unreadable": LogValue.bytes([0, 1, 255])
        ])
        writer.writeWhatWaits()

        let everything = bench.everything().lowercased()
        for word in ["7654321", "7654322", "1234567", "xq55ab12", "8765432", "somebody", "fritz", "192.168", "fe80", "::1", "mac-studio"] {
            #expect(!everything.contains(word), "\(word)")
        }
        let line = try #require(bench.reader.lines(kind: .error).first)
        #expect(line.event == "Order of DU0000000 refused")
        #expect(line["text"]?.text == "Account DU0000000, not U0000000; see ~/Library/Keel and file://~/x")
        #expect(line["other"]?.text == "DU0000000,DF0000000:NVDA_XU0000000Y and XQ0000000")
        #expect(line["byAccount"]?.fields?["DU0000000"]?.integer == 5)
        #expect(line["error"]?.fields?["text"]?.text == "No answer from gateway:4242, gateway:4242, gateway, gateway or gateway.")
        #expect(line["beginning"]?.text == "|9|DU0000000|")
        #expect(line["unreadable"]?.text == "0x0001ff")
        // In the table, outside `logs/`, they do stand.
        let table = try String(contentsOf: bench.root.appending(path: "data/log-accounts.json"), encoding: .utf8)
        #expect(table.contains("DU7654321"))
    }

    @Test("What only looks a little like a number of an account or an address stays", arguments: [
        "TSLA-20261218-340-P", "F 250117C00012000", "stock:NVDA", "10:31:02", "2026-12-23T10:00:01.250-05:00", "184.35",
        "KeelCore/MarketHub.swift:311", "0000e0d5.65a1b2c3.01.01", "error::none", "U12", "10.50.1l", "/Homes/somebodyelse/x",
        "a.b.c", "1.5:2.5", "MU 125000 shares"
    ])
    func staysAsItIs(_ text: String) throws {
        let bench = try LogBench()
        #expect(cleaner(bench).cleaned(text) == text)
    }

    @Test("Cleaned twice is cleaned once, and the account of the simulated market keeps its number")
    func twice() throws {
        let bench = try LogBench()
        let cleaner = cleaner(bench)
        #expect(cleaner.cleaned("DU0000000") == "DU0000000")
        // The number of the simulated market is taken now.
        #expect(cleaner.cleaned("DU7654321") == "DU0000001")
        #expect(cleaner.cleaned("DU7654322") == "DU0000002")
        #expect(cleaner.cleaned(cleaner.cleaned("DU7654321 and DU7654322")) == "DU0000001 and DU0000002")
        #expect(cleaner.cleaned("U7654321") == "U0000000")
    }

    @Test("A masked number has four digits of the real one: the invented one takes its place, in a text and under a key")
    func maskedNumbers() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let paper: AccountNumber = "DU7654321"
        let live: AccountNumber = "U7654321"
        writer.log.write(.gateway, "account-shown", ["account": paper, "formerAccount": live])
        writer.log.write(.error, "said", [
            "text": "The order is for \(paper), not \(live). IBKR writes DU***4321, and U\u{2022}\u{2022}\u{2022}9876 is not known.",
            "why": String(describing: BrokerError.accountNotReachable(paper)), "account": paper.masked
        ])
        writer.writeWhatWaits()
        #expect(!bench.everything().contains("4321") && !bench.everything().contains("9876"))
        let shown = try #require(bench.reader.lines(kind: .gateway).first)
        #expect(shown["account"]?.text == "DU0000000" && shown["formerAccount"]?.text == "U0000000")
        let said = try #require(bench.reader.lines(kind: .error).first)
        #expect(said["text"]?.text == "The order is for DU0000000, not U0000000. IBKR writes DU0000000, and U\u{2022}\u{2022}\u{2022} is not known.")
        #expect(said["why"]?.text?.contains("DU0000000") == true && said["account"]?.text == "DU0000000")
        #expect(cleaner(bench).cleaned("2 ** 1234 and \u{2022}\u{2022}\u{2022}") == "2 ** 1234 and \u{2022}\u{2022}\u{2022}")
    }

    @Test("An account has the same number in every run, and in two copies at once")
    func table() throws {
        let bench = try LogBench()
        let first = cleaner(bench)
        let second = cleaner(bench)
        #expect(first.cleaned("DU7654321") == "DU0000000")
        #expect(second.cleaned("DU7654322") == "DU0000001")
        #expect(second.cleaned("DU7654321") == "DU0000000")
        #expect(first.cleaned("DU7654322") == "DU0000001")
        #expect(cleaner(bench).cleaned("DU7654322 DU7654321") == "DU0000001 DU0000000")
    }

    @Test("When the table is damaged no number is given a second time")
    func damagedTable() throws {
        let bench = try LogBench()
        #expect(cleaner(bench).cleaned("DU7654321") == "DU0000000")
        let file = bench.root.appending(path: "data/log-accounts.json")
        try Data("{\"acc".utf8).write(to: file)
        #expect(cleaner(bench).cleaned("DU7654322") == "DU0000100")
        #expect(cleaner(bench).cleaned("DU7654323") == "DU0000101")
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false) + ".damaged"))
    }

    @Test("A very long text is cut off, never in the middle of an account number or a character")
    func longTexts() throws {
        let bench = try LogBench()
        let writer = bench.writer()
        let start = String(repeating: "x ", count: 8_190)
        writer.log.write(.do, "long", ["text": start + "DU7654321" + String(repeating: "\u{2026}", count: 9_000)])
        let text = try #require(bench.reader.lines(kind: .do).first?["text"]?.text)
        #expect(text.utf8.count < 17_000)
        #expect(!bench.everything().contains("DU765"))
        #expect(text.hasSuffix("bytes)"))
    }

    @Test("Words of a key")
    func words() {
        #expect(LogCleaner.words(of: "orderNote") == ["order", "note"])
        #expect(LogCleaner.words(of: "order_note-2") == ["order", "note", "2"])
        #expect(LogCleaner.words(of: "newPIN") == ["new", "pin"])
        #expect(LogCleaner.words(of: "trustedIPs") == ["trusted", "ips"])
        #expect(LogCleaner.words(of: "pinnedBar") == ["pinned", "bar"])
    }
}
