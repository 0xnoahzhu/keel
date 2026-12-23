/// The one order in which every field for a symbol shows what it finds (`PLAN.md` G08): the exact symbol, the beginning of a symbol,
/// the beginning of the name, the beginning of a word of the name, and from three letters on anywhere in the name. Last comes what only
/// IBKR knows to belong to the text. Within one rank the items keep the order they came in.
public enum SymbolRanking {
    private static let onlyIBKRSeesIt = 5

    /// - Parameter keepsUnmatched: false for a list that is searched here, true for one that IBKR has searched.
    public static func ranked<Item>(
        _ items: [Item], typed: String, keepsUnmatched: Bool, symbol: (Item) -> String, name: (Item) -> String
    ) -> [Item] {
        let query = SymbolSearchMatch.normalizeQuery(typed).uppercased()
        guard !query.isEmpty else { return [] }
        return items.enumerated()
            .compactMap { place, item -> (item: Item, rank: Int, place: Int)? in
                let rank = SymbolSearchMatch.matchRank(symbol: symbol(item), name: name(item), normalizedUpperQuery: query)
                guard let rank = rank ?? (keepsUnmatched ? onlyIBKRSeesIt : nil) else { return nil }
                return (item, rank, place)
            }
            .sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }
            .map(\.item)
    }
}
