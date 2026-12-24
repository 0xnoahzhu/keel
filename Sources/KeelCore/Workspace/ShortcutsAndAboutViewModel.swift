import Foundation
import KeelDomain
import KeelStorage

// MARK: - Keyboard Shortcuts

/// The searchable window with every shortcut of the menus (`?`), in columns.
@MainActor
public final class ShortcutsViewModel {
    public static let width: Double = 800
    public static let height: Double = 600
    public static let columnCount = 3

    public let store: KeelStore
    public var onChange: (@MainActor () -> Void)?
    public private(set) var searchText = ""

    public init(store: KeelStore) {
        self.store = store
    }

    private var localizer: Localizer { store.localizer }

    public var title: String { localizer.string("menu.item.keyboardShortcuts") }
    public var searchPlaceholder: String { localizer.string("shortcuts.search") }
    public var emptyText: String { localizer.string("shortcuts.none") }

    public func type(_ text: String) {
        searchText = text
        onChange?()
    }

    /// The menus' shortcuts and the keys of lists and previews. A group whose title matches the search stays whole.
    public var groups: [ShortcutCheatSheetGroup] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        func matches(_ text: String) -> Bool { query.isEmpty || text.localizedStandardContains(query) }
        return translatedGroups.compactMap { group in
            let rows = matches(group.title) ? group.rows : group.rows.filter { matches($0.actionDescription) }
            return rows.isEmpty ? nil : ShortcutCheatSheetGroup(title: group.title, rows: rows)
        }
    }

    private var translatedGroups: [ShortcutCheatSheetGroup] {
        CommandRouter.shortcutCheatSheet(from: store.menus(), localizer: localizer)
    }

    /// The groups in columns of about the same height. Their order runs down the columns, and no group is broken.
    public func columns(_ count: Int = ShortcutsViewModel.columnCount) -> [[ShortcutCheatSheetGroup]] {
        let groups = self.groups
        // A group takes one line for its title and one for the space below it.
        let heights = groups.map { $0.rows.count + 2 }
        var limit = heights.max() ?? 0
        while true {
            var columns: [[ShortcutCheatSheetGroup]] = []
            var used = 0
            for (group, height) in zip(groups, heights) {
                if columns.isEmpty || used + height > limit {
                    columns.append([])
                    used = 0
                }
                columns[columns.count - 1].append(group)
                used += height
            }
            if columns.count <= max(1, count) { return Self.filled(columns, count) }
            limit += 1
        }
    }

    /// Where fewer columns were enough, the tallest one that has several groups is divided, so that no column stays empty.
    private static func filled(_ columns: [[ShortcutCheatSheetGroup]], _ count: Int) -> [[ShortcutCheatSheetGroup]] {
        func height(_ groups: some Sequence<ShortcutCheatSheetGroup>) -> Int { groups.reduce(0) { $0 + $1.rows.count + 2 } }
        var columns = columns
        while columns.count < count, let place = columns.indices.filter({ columns[$0].count > 1 }).max(by: { height(columns[$0]) < height(columns[$1]) }) {
            let groups = columns[place]
            let cut = (1..<groups.count).min { max(height(groups[..<$0]), height(groups[$0...])) < max(height(groups[..<$1]), height(groups[$1...])) } ?? 1
            columns.replaceSubrange(place...place, with: [Array(groups[..<cut]), Array(groups[cut...])])
        }
        return columns
    }
}

// MARK: - About Keel

/// The About window: what Keel is, and which account it talks to.
@MainActor
public final class AboutViewModel {
    public static let width: Double = 320
    public static let height: Double = 300

    public let store: KeelStore
    /// The app's version from its bundle.
    private let version: String

    public init(store: KeelStore, version: String) {
        self.store = store
        self.version = version
    }

    private var localizer: Localizer { store.localizer }

    public var name: String { localizer.string("app.name") }
    public var iconLabel: String { localizer.string("about.icon") }
    public var versionText: String { localizer.slotted("about.version", ["v": version]) }

    public var text: String {
        let gateway = store.gatewayInfo?.gatewayVersionLabel ?? localizer.string("phrase.ibGateway")
        return localizer.slotted("about.text", ["gateway": gateway])
    }

    /// `DU•••0000 PAPER`, `DEMO`, or `nil` before the first connection.
    public var accountText: String? {
        guard let account = store.shownAccount else { return nil }
        return store.isDemo ? store.modeText(of: account) : "\(account.masked) \(store.modeText(of: account))"
    }
}
