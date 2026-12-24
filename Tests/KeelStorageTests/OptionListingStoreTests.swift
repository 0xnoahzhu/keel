import Foundation
import Testing
import KeelDomain
import KeelStorage

/// What is learnt of the strikes stays for the trade date (`PLAN.md` `A113`).
@Suite("A113: the strikes that are kept")
struct OptionListingStoreTests {
    private static let day = TradeDate(yyyymmdd: "20261224")!
    private static let next = TradeDate(yyyymmdd: "20261228")!

    private static func listing(_ symbol: String = "XYZ", on day: TradeDate = day) throws -> OptionListing {
        var listing = OptionListing(symbol: symbol, expiry: "20270115", tradeDate: day, strikes: [95, 97.5, 100])
        listing.learn([], at: 97.5)
        try listing.learn([OptionRight.call, .put].enumerated().map { place, right in
            try Contract(conId: 700 + place, symbol: symbol, kind: .option, option: OptionSpec(expiry: "20270115", strike: 100, right: right))
        }, at: 100)
        return listing
    }

    @Test("A strike without a contract does not exist, one without an answer is open")
    func learns() throws {
        let listing = try Self.listing()
        #expect(listing.open == [95] && !listing.isWhole)
        #expect(listing.lacks(try .option(underlying: "XYZ", expiry: "20270115", strike: 97.5, right: .call)))
        #expect(!listing.lacks(try .option(underlying: "XYZ", expiry: "20270115", strike: 95, right: .call)))
        #expect(!listing.lacks(try .option(underlying: "XYZ", expiry: "20270115", strike: 100, right: .put)))
        let copy = try JSONDecoder().decode(OptionListing.self, from: JSONEncoder().encode(listing))
        #expect(copy == listing && copy.contracts.map(\.conId) == [700, 701])
    }

    @Test("It is there after a new start, for its trade date alone, and the files of other days go")
    func kept() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-listings")
        defer { try? FileManager.default.removeItem(at: folder) }
        let listing = try Self.listing()
        await OptionListingStore(diskStore: try DiskStore(rootDirectory: folder)).keep(listing)
        let store = OptionListingStore(diskStore: try DiskStore(rootDirectory: folder))
        #expect(await store.listing(of: "XYZ", expiry: "20270115", on: Self.day) == listing)
        #expect(await store.listing(of: "XYZ", expiry: "20270115", on: Self.next) == nil)
        #expect(await store.listing(of: "ABC", expiry: "20270115", on: Self.day) == nil)
        await store.keep(try Self.listing("ABC", on: Self.next))
        let files = try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.contains("XYZ") }
        #expect(files.isEmpty, "\(files)")
    }
}
