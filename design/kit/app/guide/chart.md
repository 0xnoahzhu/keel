# Part: chart (prefix ch-)
The price chart: a head line, the plot with its chart bar and read-out, and the interval pull-down. Geometry from KC (frame, levels, zone, cross, readout, profile, countdown, indexAtTime, mini); bars from KD.bars; words from core.

## Fragments
| Fragment | Box |
|---|---|
| `chart.head` | width 480 and up, 40 to 48 high (Base: 900 x 44). Stats that do not fit wrap out of sight |
| `chart.main` | mode full 360-1200 x 220-760 (Base: 900 x 420); tile from 200 x 140; mini any (Base grid: grid.main uses tile) |
| `chart.overlay` | the interval pull-down popover (`chart.iv`), through `@@OVERLAYS@@` |

## Options (KA.vals)
`chart: {id: 'main', sym, mode: 'full'|'tile'|'mini', box: {w, h}, interval, sync: {cross: true}, onRemove}`
- `box` is required for main: the plot is SVG in pixels. `sym` defaults to `st.nav.sym`. `interval` fixes the interval (the host owns it); otherwise each instance keeps its own in `st.chart.inst[id].iv` (default 5m).
- More instances: `{t1: {part: 'chart', id: 't1', sym: 'AMD', mode: 'tile', box: {w: 420, h: 280}, sync: {cross: true}, onRemove: sym => …}}` and `<!-- @@PART:chart.main as=t1 -->`. The grid may also call `KA.parts.chart.vals(A, opts)` per tile and include `chart.main as=<loop var>`: values are memoised per `id` (bars per symbol and interval, frame per id), so give every tile its own `id`.
- `chart.head` reads the same values: include it with the same alias as the instance it belongs to.

## Slice `st.chart`
`{pins: ['1m','5m','15m','1h','D'], ext: true, mas: [20, 50], vol: true, inst: {<id>: {iv, zoom, pin, tool}}, hov: {id, x, y, i, day, minute} | null, drag: {key, px} | null}`. Volume Profile is core's `prefs.vap` (View menu); moving averages also obey `prefs.ma`; hollow candles `prefs.hollow`.

## What it shows
- Head: symbol, company, last (large), change with sign and arrow, "Delayed 15–20 min" (F, PFE), "Frozen since 1:52 PM", outside regular hours the session tag or the line "Close 4:00 PM … · After-hours … ±%", bid × ask with sizes, range, volume, "Last trade 1:52 PM ET" ("Market closed · last quote from 4:00 PM" when closed). Buy / Sell open the ticket (dimmed with `A.can.trade.why`), Options, Alert… (3% above the last price; note with Undo in area `alerts`). An index (SPX) has no Buy / Sell: KD's sentence and Show SPY.
- Full main: chart bar (pinned intervals, More pull-down with stars and the seconds note, Indicators: MA 5/10/20/50/200, Volume, Volume Profile; Measure: Ruler, Price Range, Time Range; Patterns: Triangle, Wedge, Channel, Elliott Wave 3/5/8, Head and Shoulders, Double Top / Bottom; Extended Hours; "Replaying Thu, Dec 3"), read-out row (hover; Pinned; Latest; MA values), candles (rising hollow unless `prefs.hollow` is off), volume, session bands with names, a separator labelled with the trade date where it changes, high / low leaders, last-price tag with the bar countdown (daily: to the close; "Frozen" while disconnected), crosshair with price and time tags.
- Lines: average cost (solid), working orders (dashed, `lineLabel` + hours mark; a click selects; drag → `A.do.pending`, label "→ 176.50 · Modify…", a click on it opens the review, × drops it), alerts (drag moves the alert; note with Undo), the draft's entry / stop / target (drag → `A.do.draft`), loss and gain zones with −$ and +R from `KA.ticketOf`. Lines more than 3.5% from the price stay as edge labels with ↑ / ↓ instead of squeezing the candles.
- Measure and pattern results (distance, %, bars, time; pivots, neckline, target, rule checks in words such as "Wave 3 is not the shortest: yes") stay until Esc or Clear. Pattern pivots are Keel's own computation on the bars between the two ends of the drag.
- Tile: compact header (symbol, last, %, interval button that steps 1m → 5m → 15m → 1h → 1D, session tag, Frozen, Delayed, × on hover calling `onRemove(sym)`), read-out from 260 px high, else the time and close in the header and lines without labels. Mini: close line and the previous close dashed.
- Crosshair link: the hovered bar's `{day, minute}` goes to `st.chart.hov`; instances with `sync.cross` draw a dashed line at the bar containing that moment (`KC.indexAtTime`).

## States
Live; disconnected (candles dim, last tag "Frozen", one "Frozen since …" tag in the head, order labels lose their grip and say why); replaying (bars to the playhead, orders placed by then, Buy / Sell dimmed); view only (`A.can.trade`); delayed (F, PFE); index (SPX); empty (no bars: one sentence and Show Extended Hours or Show Daily Bars); dark and light.

## Keys (chart focused: click it)
Left / Right walk the crosshair one bar; + / − zoom; Esc: drag, then tool and drawing, then the pinned bar.

## Commands (context menu on the plot; suggested menu-bar homes)
| Command | Does | Menu |
|---|---|---|
| Buy… / Sell… | `A.do.ticket` | Trade (B / S) |
| Add Alert 3% Above | `A.do.alertAt` | Trade › Add Alert |
| Show Option Chain | `A.do.symbol(sym, {view: 'options'})` | Trade |
| Zoom In / Zoom Out | + / − | View |
| Extended Hours | `st.chart.ext` | View |
| Unpin Bar | Esc | — |

## What a shell provides
`box` for every main; the review sheet (review part) for Modify…; nothing else. The chart bar lives inside main.

## Decisions
- Intervals without mock bars draw the nearest (seconds, 2m, 3m → 1m; 10m → 5m; 2h → 1h; 3h → 4h; Q, Y → 1M; ranges use 1D / 1W / 1M); the pull-down's help tags say so.
- All text is HTML over the SVG (the runtime cannot render text inside SVG).
- The IB copy "After hours" is written "After-hours", the session name of HOURS-SPEC.

## IB rows (table 2.3)
| Row | Where | State |
|---|---|---|
| Regular close beside after-hours price | head line "Close 4:00 PM … · After-hours …" | outside regular hours (replay 6:00 PM) |
| Last trade time | head "Last trade 1:52 PM ET" and the last price's help tag | live |
| Delayed / frozen | head "Delayed 15–20 min", "Frozen since …"; "Market closed · last quote from 4:00 PM" | F or PFE; disconnected; session closed |
| Chart bars incl. night | Extended Hours help tag "Extended hours: 9:00 PM (prior day) – 8:00 PM ET"; "1–30 s bars: last 6 months only" | always |
| Volume at price | Volume Profile caption "Volume profile: last 5 days (IB)" / "computed by Keel" | Indicators › Volume Profile; replaying |

Mock-only figures: the last trade time (the mock clock), the countdown (`KC.countdown` at 1:52 PM), the seconds intervals (1m bars).

## Known limits
Head stats that do not fit wrap out of sight (the audit lists them as clipped). Wheel zoom and panning are not drawn.
