# Text Sizes for Keel

The owner chose these sizes in the prototype on 2026-12-25 (`docs/DECISIONS.md`); steps `A150`, `A153`, `A154`, `A155` and `A158` brought them into the app. Where the app had to differ by a few points, the report of the step says so.

Normative typography, control sizing, and layout widths for the macOS 27 Keel app, frozen from the prototype's chosen scale (one fixed size everywhere, no text-size switcher). Nothing in the app may sit below 11 pt (except drawings inside exported result cards).

## 1. Fonts: Words vs. Figures
- **Words (UI font):** System UI sans (`SF Pro Text` / `-apple-system`), tabular numerals enabled as fallback. Used for prose, page and section titles, table column headers, labels, buttons, tabs, badges, sidebar counts, session chips, and dates/times in prose or replay bars.
- **Figures (Monospace):** `Menlo` (`Regular` for weights `< 600`; `Bold` for weights `>= 600`). Used strictly for numeric market and account values: prices, amounts, quantities, shares/contracts, percents, P&L, account/margin figures, option strikes/Greeks/IV/OI, volume, chart price-axis labels, whole price tags with their words (`Sell stop 172.00 × 600`, `Avg 176.20 · 600`, `Alert 190.00`), the last price with its countdown, and numeric trade timestamps in tape/history/fills.
- **Charts:** price axis and price tags Menlo; the **time axis** (`10 AM`, `Dec 1`, `Mar`) and the names of the sessions (`Pre-market`) in the UI font. History: `10,000` Menlo, `Mar` UI font.
- **Never Menlo:** column headers (even numeric columns), sidebar/tab count badges, replay speed/clock, alert repeat counts, and words beside figures (keep labels in UI font).

## 2. Type Scale (Every Size in the App)
| Size | Weight | Line | Where (user-facing places) |
| --- | --- | --- | --- |
| 11 pt | 400 / 600 | 14 pt | Account line under toolbar title, table column headers, section captions, chart & preview axis ticks, tags/pills, Positions working-order stop chips (`105 pt` wide [2026-12-27, A209]), field labels & errors, footnotes, order-book notes, shortcuts group headers, toolbar bell badge (700) |
| 12 pt | 400 / 500 / 600 | 15–16 pt | Secondary/callout text, market strip sub-details, mini controls (`1× / 10× / 60×`, mini pills), chips, preview labels & quote change, History & Filled day banners, order-book spread & venues, tooltips, lock-screen prompt, text of a confirmation question (line 16), choices of New Alert and filters of the bell (400, chosen 600) |
| 13 pt | 400 / 500 / 600 / 700 | 16–18 pt | Primary body text, `Bid × Ask` and `Range` there (Menlo), search field (500), action buttons of the preview (500), symbols in History (700), expiry days on Options (700), table cells (Orders, Filled, Cancelled, History, Options, Order book, Tape), form rows & inputs, standard & small buttons/pop-ups/segments/tabs, Settings sidebar panes, sidebar Portfolio badge (600), title of a confirmation question (700, line 16) and section headings (`t-head`, 700) |
| 14 pt | 400 / 600 | 16–18 pt | Watchlist symbols (600), watchlist last prices, watchlist picker title, Portfolio position symbols (600), New Alert inline value inputs & pickers (600) |
| 15 pt | 400 / 600 | 18–20 pt | **Main sidebar pages** (Portfolio, Trade, Charts, History: 400 at rest, 600 selected, 20 pt icons), Trade/Options/News-reader symbol headings, change beside the last price on Trade (400, Menlo), Options last price, Order Window & New Alert header last price (600), New Alert condition sentence (600), What If total P&L (600) |
| 18 pt | 500 / 600 | 22–24 pt | **All page, window, and sheet titles** (600/22; see §3), Portfolio secondary summary tiles (Day P&L, Unrealized, Realized, Excess liquidity, Buying power: 500/23), History summary tiles (600/24), time tag on the lock screen's time axis (600, Menlo; its AM/PM 11/600). The lock screen has no other clock |
| 20 pt | 600 | 24 pt | Preview header last price, compact chart last price |
| 28 pt | 600 | 34 pt | Portfolio Net Liquidation hero figure when preview panel is docked |
| 30 pt | 600 | 34–36 pt | Trade header last price (34 line), Quick Look preview headline answer (36 line) |
| 32 pt | 600 | 38 pt | Portfolio Net Liquidation hero figure (`-0.02em` tracking) |

## 3. Title Hierarchy
- **Page, window, and sheet titles (unified 18 pt, weight 600, line 22 pt):** Main toolbar page title (`.tb-title`; account subtitle underneath stays `11 / 14`), Order Window (`Buy / Sell / Modify / Review Order`), New Alert, Make Card, Settings pane title (including About, which moved into Settings [2026-12-26, A192]), Keyboard Shortcuts, Import Trades from IBKR, Manage Lists, Note a Problem, Export / Import for Another Mac, Quick Look preview title (`· Kind` suffix stays `13 / 400`), Pop-out Charts window, and Lock Screen app name (`Keel`). Centered vertically in a `52 pt` header bar (middle line `26 pt`, matching window controls / 14 pt round close at `19 / 19`) with even room above and below.
- **Confirmation questions (one layout for all):** `300 pt` wide, radius `20 pt`, padding `20 / 18 / 16`, all text from the left; title `13 / 16`, weight `700`; text `12 / 16`, `8 pt` under the title; optional field `12 pt` below; two buttons of the same width in one row, `16 pt` below, `8 pt` between them. Cancel All on Orders is not a question: its button turns into Keep | Cancel 4 Orders? in place.
- **In-page section & sub-pane headings:** Keep `15 pt / 20 pt` (`t-title3`, weight `600`: symbol headers, news reader headline, review sentence) and `13 pt / 16 pt` (`t-head`, weight `700`: Order book, Time & sales, What If, Margin outlook), plus `11 pt / 14 pt` uppercase/group labels (`600`, muted).

## 4. Control and Row Heights Paired with Text
Controls and rows grow with the frozen text size so ink stays vertically centered with even top/bottom air:
- **Window toolbar (`.tb`, `52 pt`):** search field and capsules `36 pt`; a single icon (side bar, bell, lock) is a glass circle of `36 × 36 pt`. The two buttons of the lock screen `36 pt`.
- **Page & sheet controls:** tab capsules, filters, buttons and search fields in the bar of a page `30 pt` (Portfolio, Charts—five isolated `30 pt` glass groups; tiles, pop-outs and Order Window use one compact Range + Interval button [A186]—History, Book/News/Facts/Activity, tabs of the preview; its range `1D 5D 1M 1Y` in the same row `30 pt` too, text `13 pt`, chosen 600); action buttons at the foot of the preview `32 pt`; the bar of the chart on Trade `24 pt` (four isolated glass groups: Range, Intervals + More, Tools, Extended Hours [2026-12-25, A157]), standard buttons/pop-ups/fields/steppers/segments `26 pt` (`13 pt` text), small controls `24 pt` (`13 pt` text; chips `24 pt` with `12 pt` text), mini controls `18 pt` (`12 pt` text), track of a switch `16 pt`; the speeds `1× 10× 60×` `24 pt`. Preview `Open` button: `26 pt`. New Alert Repeat: one capsule `40 pt` high of three pieces with two lines each (name `13 / 16`, 400, chosen 600; count `11 / 14`, 400, also under the chosen one). Expiry days on Options: one capsule, each `140 × 28 pt` or as wide as the longest one needs, all alike; what does not fit whole is reached with the arrows (in narrow windows, drops days to show two equal chips [A159]). The chosen one of several is weight `600` on the grey lens; its width is reserved, so nothing moves. Light look, inside windows, sheets, popovers and the preview: the ground of a one-of-several capsule is `rgba(30,46,74,.095)`, so the white lens stands out; buttons and fields keep `rgba(30,46,74,.034)`. Dark, Reduce Transparency and Increase Contrast are unchanged.
- **Table & list rows:** main sidebar pages `36 pt` (badge `13 pt` in `18 pt` capsule, icon `20 pt`); Settings sidebar panes `32 pt` on a `34 pt` step (`13 pt` text) [2026-12-27, A209]; Bell popover rows `46 pt` [2026-12-27, A209]; table headers `32 pt`; Portfolio rows `36 pt` (chosen row expands to `66 pt`, or `96 pt` with a line-2 option mark, when row actions take a second line in narrow/docked/custom-column views [A165, A190, A195]); Watchlist rows `36 pt` (head `22 pt`); Options chain rows `28 pt`; History: symbols at the left `30 pt`, trades `29 pt`; Order book & Time & sales rows `24 pt`; generic list rows `26–30 pt`; menu items `24 pt`.

## 5. Widths That Grew for Menlo Figures and Larger Text
Because Menlo figures and 11–14 pt labels are wider than the original compact scale (`~1.16×` on numeric columns), containers widened rather than clipping:
- **Main sidebar:** `296 pt` (up from `220 pt`; watchlist columns widened so Last / Chg / Chg % never collide).
- **Quick Look preview panel:** `560 × 610 pt` [A155] (`+40 pt` over original `520 pt`; plot well `544 pt`, rail accommodates Menlo prices and labels).
- **Order Window:** `1060 × 706 pt` (context column `440 pt`; numeric price/qty inputs `125 pt` wide; order-type & TIF fields clear).
- **Keyboard Shortcuts:** `800 × 716 pt`, title `43 pt` from the left.
- **New Alert window:** `1180 pt` wide, one height for every kind (`636 pt`; with a pane for RSI, MACD or KDJ the candles give up `88 pt`; label column of the prices `78 pt`; preview context `500 pt`, price-axis label column widened for 4-digit Menlo prices + bell tag).
- **Popovers & sheets:** Columns chooser `600 pt`, Import from IBKR `520 pt`, Bell notifications popover `441 pt`, Statements popover `340 pt`, Margin outlook `320 pt`, Conditions & Watchlist popovers `300 pt`, Modify popover `280 pt` (`125 pt` inputs), GTD popover `236 pt`, What If move input `84 pt`, the What If panel is as high as its content.
- **Data tables:** Portfolio column widths scaled `~1.16×` (Portfolio Symbol `176 pt`; Orders min `960 pt` [A150], State takes the free room, Filled min `960 pt`, Cancelled min `881.5 pt`; History left summary `340 pt`, date column of its trades `128 pt`, right part narrower than `680 pt`: no Amount, docked under `560 pt`: no Commission either, under `440 pt`: no Side and Qty, trade rows widened for full option contract names; Chart price gutter `64 pt`, Options strike column `96 pt`, Order book/Tape columns scaled for Menlo).

## 6. Portfolio Positions Column Give-Way Order
When horizontal space tightens (narrow window or docked preview), core columns stay visible (`Symbol`, `Position`, `Last`, `Unrl. P&L`, followed by `Day P&L`, `Avg cost`). Optional columns drop in this exact order (first to give way → last to give way):
1. **Earnings** (drops first)
2. **% of net liq**
3. **Value**
4. **Diluted cost** (last optional column to give way)

Beside the docked preview in the narrowest window only `Symbol`, `Position`, `Last` and `Unrl. P&L` are left. Where very wide amounts would still cut a name there, `Last` gives way as well: the preview shows the price (A217).
