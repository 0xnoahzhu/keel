# Part: detail (prefix `dt-`)
What Keel knows about one symbol beyond its chart: the order book, time and sales, news, facts and the symbol's own activity.

## Fragments and boxes
| Fragment | Width | What it is |
|---|---|---|
| `main` | 320 to 1220 (Base: 900 × 460) | tabs Book / News / Facts / Activity; Book shows book and tape side by side from 600 px, stacked below |
| `book` | 260 to 420 | the SMART book: asks above bids, or bids and asks side by side from 380 px; spread; venue, subscription and budget lines |
| `tape` | 260 and up | time and sales; rows hold still while the pointer is over the list |
| `news` | 260 and up | headlines; a click opens the article in place (Back, Esc) |
| `facts` | 260 and up | 52-week range, volume, volatility, dividend, earnings (est.), short selling, auction, today's sessions, listing, data type |
| `activity` | 260 and up | this symbol's orders, fills, cancellations, alerts and notifications, grouped by trade date, newest first |

Every fragment fills its host's box (flex, 100 %); none positions itself. Height: book and tape fit their rows to `box.h`.

## Options (`KA.vals(A, {detail: {...}})`, or an alias `{dB: {part: 'detail', ...}}` with `<!-- @@PART:detail.main as=dB -->`)
- `sym`: default `st.nav.sym`. An option position id (`'TSLA-P340'`) works too.
- `tab`: the first tab of `main` (`book` default, `news`, `facts`, `activity`); the user's choice is kept per instance.
- `box`: `{w, h}` of the fragment the shell includes (default 900 × 460).
- `frag`: which fragment `box` is for when a shell includes one alone: `book`, `tape`, `news`, `facts`, `activity` (default `main`). Only that fragment's values are computed.
- `id`: the instance key (default `'main'`), needed when one window shows two instances.

## Slice `st.detail`
`{inst: {<id>: {tab, art}}, read: {<headline id>: true}, flash, pause, focus}`.

## Input
- Book level, click: puts the price into the open draft of this symbol (`A.do.draft({type: 'LMT', entry})`); with no draft of this symbol it opens one (`A.do.ticket`): an ask level gives Buy limit, a bid level Sell limit. The level flashes. Nothing is sent. Dimmed with `A.can.trade.why` while replaying, disconnected, view only or locked.
- News row, click: selects (`news`, id), marks it read and opens the article. In the article Up / Down go to the next and previous headline, Back or Esc return to the list. Right-click: Open Headline, Mark as Read / Unread, Replay This Moment.
- Activity row, click: selects through core (`order`, `fill`, `cancelled`, `alert`, `notif`); Up / Down walk the list; Return or double-click runs the default (fill and cancellation: replay that moment; notification: open it; order: show the symbol on Trade). The time is a link that replays the moment; the selected past row shows "Replay This Moment". Right-click: the default, Cancel Order… (orders, through `askCancel`), Replay This Moment.

## Commands (every context-menu item, for the menu bar)
| Command | Does | Suggested menu, shortcut |
|---|---|---|
| `detail.tab` arg `{id, tab}` | switch the tab of instance `id` | View › Book, News, Facts, Activity (⌥⌘1 to ⌥⌘4) |
| Open Headline | select the headline, mark it read, open the article | Return on the selected headline |
| Mark as Read / Unread | toggles the headline's bold; also a link in the article | Edit › Mark as Unread (⇧⌘U) |
| Replay This Moment | `A.do.replay(day, minute)` of the selected headline, fill or cancellation; also the time link and a link on the selected row | Trade › Replay This Moment |
| Open Notification | `A.do.openNotif(id)` | Return |
| Show <sym> on Trade | `A.do.symbol(sym, {page: 'trade'})` for an order row | Return |
| Cancel Order… | `A.do.askCancel(id)` (the alert asks; nothing is cancelled in one step) | Trade › Cancel Order… (⌘⌫) |
| New Order… / Show SPY | the empty Activity state's one action | |
Keys: Up / Down walk the list that has the selection (`st.detail.focus` remembers which list the user clicked); Return runs the row's default; Esc closes an open article first. Core calls: `A.q`, `A.can.trade`, `A.moment`, `A.do.select / draft / ticket / replay / openNotif / askCancel / symbol / ctx`, `A.after('detail.flash')`, `KA.orders / fills / cancelled / alerts / notifs`; data: `KD.depth, prints, news, article, volHistory, dayInfo, tradeDate, sessionAt, BUDGET, SY`.

## States
Live; connection lost (one "Frozen since …" line per area, levels dimmed); replay ("As of Thu, Dec 3, 2:15 PM ET"; book and tape: "Keel does not record the book. This is today's."; facts use that day's quote, auction and hours); view only and locked (levels dimmed, `A.can.trade.why` as help tag; the banner says the rest); delayed symbol (F, PFE: "Delayed" tag, facts "Delayed 15–20 min"); index (SPX: no book, no trades, facts read-only with a link to SPY); option (no book, no time and sales at IBKR); halted (`q.halted`: tag "Halted (IB flag)" on the tape); closed session (tape line "Last trade 7:58 PM ET"); empty Activity (one sentence and New Order…).

## Decisions taken here
- Activity reads newest first (like Filled); a story still reads top to bottom inside a day.
- Tape side is a glyph in the price cell (▲ at ask, ▼ at bid, • between) with a legend line and the word in the help tag: a 260 px column has no room for a word column.
- Market cap is left out: IB Gateway has no fundamentals since 10.47 (IB-INTERFACES section 6).
- A level click needs `A.can.trade.ok`: in replay the book is today's, so a price from it would mislead.

## IB rows
| Row | Where it shows | State |
|---|---|---|
| 2.4 SMART book with its sources | book: levels with venue codes; "SMART book from …" or `depth.note`; "Depth lines 2 of 3 (shared with TWS)" | live, frozen |
| 2.4 Time and sales | tape: caption "5 streams max (shared with TWS)"; "Halted (IB flag)"; options: "IBKR sends no time and sales for options." | live, halted, option |
| 2.4 Venues at bid / ask / last | book: "At bid: NASDAQ · At ask: NYSE · Last: EDGX" | live |
| 2.3 Auction figures | facts › Auction: "Closing auction (indicative): 2.19M at 178.75 · imbalance 328.3K" 10 min before the open or close, else when they appear | replay Thu 3:55 PM; live |
| 2.3 ETF NAV | facts › Price: "Indicative NAV 612.98 · premium +0.04%" | SPY |
| 2.3 Symbol facts | facts: 52-wk range, Avg vol (90d), Next dividend (IB estimate), shortable, borrow fee, IV and HV | live |
| 2.3 News headlines | news caption "Headlines: Briefing.com, Dow Jones (free with IB)" | always |
| 2.3 Last trade time, delayed | tape "Last trade … ET" when closed; facts "Delayed 15–20 min" | closed; F |
| 2.1 Account cannot trade this | facts › Your account: "IB says your account cannot trade this: …" | SOXL |
Mock-only figures (the data kit has none): ETF NAV (last / 1.0004), auction volume (1.2 % of average volume) and imbalance (15 % of it), "Depth lines 2 of 3", SOXL's ineligibility reason, the halted flag (no mock symbol is halted, so the tag is not seen in the demo).

## Known limits
Budget 36.8 KB against 34. The tape caption is cut with an ellipsis below about 300 px (its help tag holds it). Book and tape in replay show today's book, as the copy says.

## What the shell provides
A box and, for a lone fragment, `frag`. Nothing else: the part reads core.
