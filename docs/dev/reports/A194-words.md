# A194, Part 3: the icons beside words, as they were and what became of them

Built on 2026-12-27. Every row that says different, nearly, smaller, thinner or larger now has the prototype's icon in the prototype's size;
the words stand where they stood. What was left as it is stands under the table. The column "App" is the state before. Line numbers are those of `b5fbd934`. "SF 13.5" is a symbol of Apple at 13.5 points,
"own" a drawing of Keel's own. The prototype's column gives the icon and the side of its box in points (line 1.5 / 20 of it; the four
arrows of the style sheet, `i-ud`, `i-dn`, `i-rt`, `i-ck`, stand on a grid of 16 with lines of 1.6, 1.6, 1.8 and 2.2), from
`sizes.tsv` or, marked *, read in the parts because no window of `sizes.tsv` shows it.

| Place | In the code | App | Prototype | Same? |
|---|---|---|---|---|
| **Side bar**: Portfolio | `SidebarViewController` 111 | `briefcase` SF 13.5 medium | `k-briefcase` 20 | different |
| Trade | 117 | candles, own, box 18.9 | `k-candles` 20 | nearly: 5% smaller |
| Charts | 121 | `square.grid.2x2` SF 16 medium | `k-grid` 20 | different |
| History | 125 | `clock` SF 15 medium | `k-clock` 20 | different |
| Name of the list, arrow | `ListPaneView` 1639 | own arrow 13, line 1 | `k-chevron-down` 13 | nearly: 0.3 narrower |
| Alert on a row; order draft on a row | 2481, 2483 | `bell` SF 10.5; pencil box 10.5 | `k-bell` 13; `k-pencil` 13 | different; same shape, smaller |
| Sorted column of the list | 2060 | own thin arrow, 5.5 wide in 8 | `i-rt` 8, turned, line 0.9 | nearly |
| List picker: chosen; New Scanner List | `WatchlistPaneView` 729, 614 | own tick, line 1.3; `i-rt` | `k-check` 13; `k-chevron-right` 13 | different |
| **Toolbar**: account | `AccountTitle` 188 | own arrow 8, line 1.2 | `k-chevron-down` 10 | different |
| Capsule: update, alert, done, preview, account, no connection | `NoticeCapsuleView` 680, names from `KeelStore+Notices` | SF 12 medium: `arrow…`, `bell`, `checkmark`, `eye`, `person.crop.circle`, `wifi.slash` | `k-arrow-down`, `k-bell`, `k-check`, `k-eye`, `k-info`, `k-wifi-off` 15 | different |
| Capsule: refused, waits, changed | same | SF 12: `xmark.octagon`, `exclamationmark.triangle`, `clock`, `arrow.up.arrow.down`, `xmark` | `k-error`, `k-warning`, `k-xmark` 15 *; no notice with a clock or two arrows | different; waits is `k-clock`, changed is `k-sort` (decided) |
| **Search fields** (all) | `KeelInputControls` 1499 | `magnifyingglass` SF 0.85 of 17 or 16 | `k-search` 17 toolbar and palette, 16 lists and Shortcuts, 13 small fields | different; small fields larger in the app |
| **Pop-up buttons** (all) | `KeelChoiceControls` 1739 | own double arrow 16, line 1.6 | `i-ud` 16 | same |
| **Pull-down buttons** (all); mini | 2138, 2141 | own arrow 16, line 1.6; 13, line 1 | `i-dn` 16; 13 | same |
| Tick of a check box | `KeelGlassChoiceDrawing` 264 | own tick, line 1.7 | `i-ck` 12, line 1.65 | nearly: 7.8 wide against 7.5 |
| **Menus**: tick; submenu | `KeelMenus` 907, 919 | own tick, line 1.6; own arrow | `i-ck` 14, line 1.93; `i-rt` 13 | tick thinner; arrow same |
| Kinds of order: tick | `OrderTypeMenuView` 634 | own tick, line 1.65 | `i-ck` 14, line 1.93 | thinner |
| **Table heads**: sorted column | `PortfolioTableView` 3967, `KeelTableView` 866 | own arrow 12, lines 1 and 1.2 | `i-dn` 12, line 1.2 * | line of Portfolio thinner |
| Groups that fold | `KeelTableView` 1139 | `i-rt` 12 | `i-rt` 13 * | 1 smaller |
| History: sorted column | `HistoryRowsTableView` 93 | ▴ ▾ as text | ▾ as text (its window; the first reading, `i-dn`, was wrong) | same |
| **Portfolio**: a change that waits, pencil before it | `PortfolioTableView` 5934 | ✎ as text | `k-pencil` 13 * | different |
| Portfolio, import: wrong file | `ImportStatementSheet` 279 | `exclamationmark.triangle` SF 12 | `k-warning` 13 | different |
| **History**: notes and hints | `HistoryView` 523, `HistoryRowsTableView` 337, 386 | `info.circle` SF 12, 12, 11 | `k-info` 13 | different |
| History, import done: tick | capsule of the bell, `history-page-result` | `checkmark` SF 12 | `k-check` 13 in the page | different; 15 in the capsule, as every notice |
| History, period of the curve | `HistoryView` | pull-down 16 | `k-chevron-down` 13 | different |
| **Trade**: Alert… | `ChartBarControls` 334 | `bell` SF 12 | `k-bell` 12 | different |
| More (intervals) | `ChartToolbarView` | pull-down 16 | `i-dn` 16 laid over `k-chevron-down` | same |
| Indicators: tick | `ChartToolbarView` 2636 | `checkmark` SF | none seen in its popover | only the app: takes the hand of the others |
| Tag of an alert on the chart | `ChartOverlays` 2126 | `bell` SF 10.4 in 13 | `k-bell` 13 | different (line stays solid) |
| Tag of an order: grip | `ChartOverlays` | six dots, own | `k-grip` 13 | same shape, to be measured |
| News: Back | `NewsReaderView` 59 | `chevron.left` SF 12 | `k-chevron-left` 13, gap 5 | different |
| Tape and tiles: ▲ ▼ | `OrderBookAndTapeView` 1123, `TradeGalleryView` 479 | text | text * | same |
| **Charts**: Add Symbol; +5; set in its own window | `ChartsSetTabsView` 848, 533, 585 | `plus` SF 12; `chevron.down` SF 11; pop-out, own 13 | `k-plus` 13; `k-chevron-down` 13; `k-pop-out` 13 | different; different; same |
| Add Symbol: already there | `ChartsAddSymbolPopover` 269 | `checkmark` SF 11 | `k-check` 13 | different |
| **Options**: warning under the strategy | `StrategyBuilderView` 1607 | `exclamationmark.triangle` SF 11 | `k-warning` 13 | different |
| **Order window**: More from IB | `OrderFormView` 2780 | `i-rt` 13 | `i-rt` 13 | same |
| Review: what to look at | `OrderReviewView` 1240 | `exclamationmark.triangle` SF 12 | `k-warning` 13 * | different |
| Lines of a warning or an error (all windows) | `KeelQuietLineView` 24 | `exclamationmark.triangle`, `xmark.octagon` SF 12 | `k-warning`, `k-error` 13 | different |
| **Preview**: sign in the head | `PeekHeaderAndTabsView` 1116 | own set of 17 (`PeekIcons`), 13 | `k-briefcase` … 13 | same; the set is gone, the paths are those of `KeelIcon` |
| Preview: orders and alerts; rail; foot | `PeekFactsAndDetailsView` 414, `PeekStageCanvasView` 683, `PeekCommandBarView` 918 | own set 12, 12, 13 | 12, 12, 13 | same (the 10.5 and 11.5 of the first reading were never used) |
| Preview: Diluted cost | `PeekHeaderAndTabsView` 1255 | own arrow, line 1 | `k-chevron-right` 11 | different |
| **Bell**: kinds of notification | `NotificationListViews` 134 | SF: `checkmark`, `list.bullet`, `xmark.octagon`, `bell`, `exclamationmark.triangle`, `arrow.clockwise`; no connection own | `k-check`, `k-list`, `k-error`, `k-bell`, `k-warning`, `k-refresh`, `k-wifi-off` 13 | different |
| Alerts: bell of a rule | `AlertsTabView` 1193 | `bell` SF 11.5 | `k-bell` 12 | different |
| Alerts of one symbol: cross | chip, `KeelDisplayControls` | cross 13 (Part 2) | `k-xmark` 10 | larger |
| New Alert: tag on the chart | `ChartOverlays` 2126 | `bell` SF 10.4 | `k-bell` 11 | different |
| **Lock screen**: Unlock; PIN only | `LockScreenCoverView` 1206, 456 | `lock` SF 14.5 | `k-lock` 16 | different |
| Lock screen: symbol; its menu | 908, 1612 | own double arrow; own tick, line 2 | arrows 8 × 12; `i-ck` 14 | arrows nearly, tick nearly |
| Lock screen: mark of Keel | `drawKeelCandlestickMark` | own 26 | 26 | same |
| **Settings**, left column: General | `SettingsPaneIcons` 11 | `gearshape` SF 15 medium | `k-gear` 20 | different |
| Trading, Notifications, Connection, Data Budget, Privacy | `SettingsPaneIcons` | own paths, 20 | `k-dollar`, `k-bell`, `k-link`, `k-sliders`, `k-lock` 20 | same but for rounding of arcs |
| About | `SettingsPaneIcons` | circle with an i, own | `k-info` 20 | different |
| Settings: Add…; market strip | `MarketStripReorderView` 72 | `plus` SF 12, gap 5 | `k-plus` 13, gap 3 | different |
| About: what is new; versions; a draft would be lost | `SettingsAboutView` 444 | no icon; no icon; pencil 14 | `k-clock`, `k-search`, `k-star` 16; `k-external` 13; `k-pencil` 16 | first two only the prototype: left; pencil smaller |
| Another Mac: a file that cannot be read | `AnotherMacSheets` 370 | `exclamationmark.triangle` SF 12 | none seen | only the app: takes the hand of the others |
| **Palette**: pages and settings | `CommandPalettePopover` 696 | SF 13 to 14.5 medium: `briefcase`, candles, `square.grid.2x2`, `clock`, `bell`, `keyboard`, `gearshape` | `k-briefcase`, `k-candles`, `k-grid`, `k-clock`, `k-gear` 16; Notifications and Shortcuts are not in it | different; those two are `k-bell` and `k-keyboard` (decided) |
| **Empty pages** | `KeelEmptyStateView` 1387 | words only: no caller gives an icon | words only | same; the way to give one is gone |
| Make Card, time zones (A161), Exercise (A188) | — | pop-up arrows and words only | same | same |

## Left as it is
- Only in the prototype: the icons before the lines of what is new in About, the arrow at its versions, the grips in the column chooser and in
  Manage Lists.
- The thin line between minus and plus and between up and down: the prototype's own windows have it (`order-window`, quantity and limit price;
  `new-alert`, the number of the sentence), only its icon sheet does not. It stays.
- `Replay This Moment` keeps the last symbol of Apple until that button gets words.
