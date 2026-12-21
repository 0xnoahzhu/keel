# Part: notifications (prefix `nt-`)
The bell, its popover (Notifications | Alerts), the reading page and a compact alerts list. Selection kinds: `notif`, `alert` (price alert), `risk` (derived from the positions).

## Fragments
| Fragment | Box | Notes |
|---|---|---|
| `notifications.bell` | one toolbar button | a `tb-btn`: put it inside the shell's trailing `tb-group`, before the Lock button. Badge = unread count; urgent (lost connection, a rejected order or option risk still unread) = red square badge with "!" |
| `notifications.overlay` | its own popover, 380 x 520 | through `@@OVERLAYS@@`; popover id `notifications.pop`, anchored to the bell |
| `notifications.page` | 620 to any x any height; Base 900 x 796 | from 900 px three columns 200 / 340 / rest; below 900 two columns, the kinds in a pull-down |
| `notifications.alerts` | 220 to 360 wide, any height | Price Alerts, From Your Positions, the line KD.ALERT_NOTE; the popover's Alerts tab includes the same fragment |
| `notifications.glyph` | internal | the kind glyph, included by the others |

## What the shell puts into KA.vals
`notifications: {page: {box: {w, h}}}` (the page's box; omit `page` and the page is laid out for 900 x 796). `notifications: true` is enough for bell, popover and alerts. Show the page when `st.nav.page === 'notifications'` (View › Notifications, ⇧⌘N, core's command `notifications`).

## Slice
`st.notifications = {tab: 'notifs'|'alerts', cat}` (cat: `action` (default), `all`, `unread`, `fill`, `order`, `reject`, `price`, `opt`, `conn`, `sys`). The popover's filter chips use core's `st.notifs.filter` (`all|unread|trading|connection`).

## Commands and where they are reachable
| Command | Visible control | Suggested menu |
|---|---|---|
| Open notification (follows its link: Filled, Orders, chart, chain, a stop ticket) | popover row click, page reader primary button, Return | — |
| Mark as Read / Unread | reader button, U | Edit |
| I've Handled It | reader button (needs-action items) | — |
| Replay This Moment | time link on every row and in the reader | View |
| Delete Notification (Undo) | x on hovered / selected row, reader trash, Delete | Edit › Delete |
| Mark All Read | popover and page header | View |
| Notification Settings… | gear in the popover | Keel › Settings… |
| Pause / delete a price alert (Undo) | switch and trash in Alerts | Trade |
All of them are in the rows' context menus too.

## Keys
Popover open or the page shown: Up / Down walk the list (selection through core), Return = primary action (in the popover: open and close), U = read / unread, Delete or Backspace = delete with Undo; the next row is selected.

## Calls in core
`KA.notifs`, `KA.alerts`, `KA.positions`, `KA.account`, `KA.note` (areas `notifs`, `alerts`), `KA.place`, `A.do.openNotif / markRead / handled / dismissNotif / select / replay / reconnect / toggleAlert / deleteAlert / settings / pop / ctx / go / symbol`.

## States
Live; connection lost (the live connection item with Reconnect Now as primary action and an outage timeline; one "Frozen since …" line in the alerts list); reconnected (what was caught up, fills meanwhile); replaying (the page lists notifications up to that moment and says so; Fix and Send Again… dims with `A.can.trade.why`); view only (same dimming); delayed symbol (an alert on F shows "Delayed"); empty (Needs Action: one sentence and Show All; popover and alerts lists: one sentence); dark and light. An index alert (SPX) is a plain alert: alerts are not orders.

## Decisions
- Day groups Today / Yesterday / This Week / Earlier (the popover too, so nothing older is hidden).
- With no notification selected the page reads the first row of the list (marked as current), without changing core's selection.
- Risk alerts: a short option less than 5% out of the money, an option expiring within 14 days, a position above 25% of net liquidation.

- A rejected order whose order is still in the book gets Fix and Send Again… (opens the same order as a draft: nothing is sent) and Show in Orders as a second button.
- Price-alert chart: `KC.spark` over `KD.spark(sym, 60, day)` with the alert price as its base, so the dashed line is the alert.

## IB rows (docs/IB-INTERFACES.md 2.7, 2.8)
| Row | Where it shows | State |
|---|---|---|
| Order notices "IBKR: <message as sent>" | reader quote and timeline of a rejected order; popover row | after a reject (demo: Make an Order Get Rejected) |
| Data permission and farm states, "Quotes paused … (10197)" | Settings › Connection › Data permissions and farm states (2103 / 2105 while lost, 10089 / 10090 for F and PFE, the 10197 sentence) | always; farms read Broken while lost |
| Connection states "IBKR link lost (1100): orders held until IB Gateway reconnects" | first step of every connection timeline; 1102 on restore | lost / restored |
| "IB margin warning (IB's text shown as received)" | Settings › Notifications, its own row with three switches | always |
| "Time reported by IB Gateway" | reader detail table of fills, orders, rejects, connection and Keel items | always |
| 2.8 rows | see guide/settings.md | |

## Mock-only figures
"Time reported by IB Gateway" uses the notification's own minute; the farm states and permissions in Settings are fixed texts; risk alerts are computed from `KA.positions` and `KA.account` (thresholds above).

## Core requests
- `A.put('ui', …)` is documented as open but `PUT` in core.js has no `ui` entry, so it does nothing. Not needed any more here (settings uses `A.do.note` with an undo that calls `A.do.undo(id)`).
- `A.do.notify(n)` for a part to add a notification would let the farm states (2103, 10197) and IB margin warnings (2148) appear as real items; today only core creates notifications.

## Known limits
Not checked: Increase Contrast, Reduce Transparency. The page's three columns are fixed at 200 / 340 / rest.
