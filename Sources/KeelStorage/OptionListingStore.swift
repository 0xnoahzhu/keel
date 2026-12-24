import Foundation
import KeelDomain

/// The strikes and contract numbers learnt today, one small file for each expiry in `caches/option-listings/` (`PLAN.md` `A113`).
///
/// It is a cache. What cannot be read is thrown away and asked for again, and the files of another trade date go: IBKR lists new
/// strikes every day.
public actor OptionListingStore: OptionListingKeeper {
    private let diskStore: DiskStore
    private var log: KeelLog { diskStore.log }
    /// The trade date whose files are the only ones left.
    private var cleaned: TradeDate?

    public init(diskStore: DiskStore) {
        self.diskStore = diskStore
    }

    static func folder(in diskStore: DiskStore) -> URL {
        diskStore.cachesDirectory.appendingPathComponent("option-listings", isDirectory: true)
    }

    /// `AAPL-20270115-20261224.json`: the expiry and then the trade date. Nil for a name that is no plain symbol.
    private func file(_ symbol: String, _ expiry: String, _ day: TradeDate) -> URL? {
        let name = symbol.replacingOccurrences(of: " ", with: "_")
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }), expiry.allSatisfy(\.isNumber) else {
            return nil
        }
        return Self.folder(in: diskStore).appendingPathComponent("\(name)-\(expiry)-\(day.yyyymmdd).json", isDirectory: false)
    }

    public func listing(of symbol: String, expiry: String, on tradeDate: TradeDate) async -> OptionListing? {
        removeOthers(than: tradeDate)
        guard let file = file(symbol, expiry, tradeDate),
              let found = try? await diskStore.readJSON(OptionListing.self, at: file),
              found.symbol == symbol, found.expiry == expiry, found.tradeDate == tradeDate else { return nil }
        return found
    }

    public func keep(_ listing: OptionListing) async {
        removeOthers(than: listing.tradeDate)
        guard let file = file(listing.symbol, listing.expiry, listing.tradeDate) else { return }
        do { try await diskStore.writeJSON(listing, to: file) } catch {
            log.write(.data, "listing-not-kept", ["symbol": listing.symbol, "expiry": listing.expiry, "error": LogFields(error: error)])
        }
    }

    private func removeOthers(than day: TradeDate) {
        guard cleaned != day else { return }
        cleaned = day
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder(in: diskStore), includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" && !file.lastPathComponent.hasSuffix("-\(day.yyyymmdd).json") {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
