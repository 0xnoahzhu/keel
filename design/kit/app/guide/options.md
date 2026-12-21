# Part: options (the option chain and the strategy builder)
Files `kit/app/parts/options.{html,css,js}`, prefix `op-`, slice `st.options`, demo `src/ZZ-Options.src.html`, tests `kit/app/t_options.js`.

## Fragments and boxes
| Fragment | Box | Surface |
|---|---|---|
| `options.main` | 520 to 1100 wide, from 360 high (Base: 900 × 460 in place of chart.main + timeline.main) | content layer (opaque, `--bg`) |
| `options.builder` | 320 to 440 wide, any height (Base: 320 × 796 in the inspector) | glass inspector (`lg lg-insp`); its boxes are `gbox` |
| `options.overlay` | the column chooser popover (`options.cols`); comes with `@@OVERLAYS@@` | glass popover |
Include: `<!-- @@PART:options.main -->` and, where the shell places it, `<!-- @@PART:options.builder -->`. With `split` the main fragment draws the builder itself in a 340 px pane on its right.

## Options (what the shell puts into KA.vals)
`options: {box: {w, h}, sym, split, gateway}`
- `box`: the main fragment's box (columns drop from the outside in by `box.w`; default 900 × 460).
- `sym`: default `st.nav.sym`.
- `split`: default true when `box.w >= 980`; Base passes `split: false` and puts the builder in the inspector.
- `gateway`: IB Gateway version for the combo margin line; below 10.53 (default 10.5) the builder says "Keel estimate" and why.
One instance per window: main and builder read the same values (no alias needed).

## Commands (KA.command ids; menu and shortcut suggestions)
| Id | Does | Menu / key |
|---|---|---|
| `options.prevExpiry`, `options.nextExpiry` | previous / next expiry | Trade, Left / Right while the chain has focus |
| `options.template` (arg template id) | replace the legs with a template; note with Undo | Trade › Strategy Template |
| `options.clear` | remove every leg; note with Undo | Trade › Clear Strategy |
| `options.review` | `A.do.review({kind: 'combo', …})`: the review sheet | Trade › Review Strategy… |
| `options.columns` (arg anchor) | opens the column chooser | View › Chain Columns… |
| `options.exercise` (arg positionId) | `A.do.review({kind: 'exercise', positionId, action: 'exercise'})` | position row menu › Exercise… |

## Input
- Click Ask: buy one (again: one more); click Bid: sell one; the opposite cell takes one off; a cell with legs shows its count.
- Spot row: Buy 100 sh / Sell 100 sh add a stock leg.
- Chain focused (click it): Up / Down move the cell cursor, Option-Left / Option-Right move it between call Bid, call Ask, put Bid, put Ask, Return clicks it, Left / Right change the expiry.
- Right-click a Bid / Ask cell: Buy 1, Sell 1, Remove From Strategy, Exercise…, Columns…. Right-click the header: the columns. Right-click a leg: Switch to Buy/Sell, Add One More, Take One Off, Remove Leg.
- Builder: Buy/Sell flips a leg, − / + step it, × removes it; template chips; net price field (a limit: types numbers or bid, mid, ask; Up / Down one cent, Shift ten; Return = Review…; nonsense is explained under it and dims Review) with Bid / Mid / Ask; DAY / GTC; Clear (Undo in a note); Review….

## What it calls in core
`A.q`, `A.can.trade`, `A.moment`, `KA.positions` (held contracts: `+5C`, `−2P` on the strike), `KA.orders` (legs of working orders: `W`), `KA.note` (area `options.<sym>`), `KA.place`, `A.do.ctx / pop / note / ticket / symbol / review`. Data: `KD.expiries`, `KD.chain`, `KD.templates`, `KD.payoff`, `KD.strategyStats`, `KD.HOURS.sentences.opt`.

## States
Live; connection lost (one "Frozen since … ET" tag in the header, dimmed chain cells, Buy / Sell Shares and Review dimmed with `A.can.trade.why`, also as text under Review); view only (same gate); replay (the line "IB keeps no history of option chains. This is today's chain."; trading off); delayed (F, PFE: "Delayed 15 min"); index (SPX: no Buy / Sell, "No option chain" with Open SPY Options; the builder says strategies are built on stocks and ETFs); empty builder (one sentence + the six templates); dark and light; 520 to 1100 wide.

## Decisions beyond the brief
- Left / Right change the expiry (spec section 6); the cell cursor moves with Up / Down and Option-Left / Option-Right over the four clickable cells.
- Shares you hold (Covered call, Protective put) are not counted in the net price; the leg reads "600 shares (held)" and a line says so.
- The net price field is IB's per-share combination price; Review passes core `net × 100` (dollars per combination, core's unit).
- In-the-money tint is neutral (not the accent); the spot row is the one blue line (owner's spec); the expected move is the warn colour.
- One undo note per symbol (area `options.<sym>`).

## IB rows (docs/IB-INTERFACES.md 2.5, 2.3)
| Row | Where it shows | State |
|---|---|---|
| Chain and greeks: "Greeks: IB model"; "—" while not computed | header caption; "—" in IV / greek cells of the outermost strike (help tag "IB has not computed this yet") | live, any chain |
| IB model price / IV at the limit | builder: "IB model price at 49% IV: 1.13"; after typing a limit "2.50 = IV 54.1% (IB model)" | builder with legs |
| IB mark: "IB mark price (theoretical)" | help tag of the Mark column (Columns › Mark) | Mark column on |
| IB margin for a spread: "IB margin preview (IB Gateway 10.53+)" or "Keel estimate" | builder margin line + Buying power figure tag; line "IB preview for combinations needs IB Gateway 10.53. Older versions show Keel's estimate." | `gateway` below 10.53 (default) / 10.53+ |
| Non-standard classes: "Non-standard option class: check with IB"; last trade time | "Adj" tag on the NVDA 167.5 strike (expiries of 5+ days), its greeks "Not offered by IBKR for this contract"; "Last trade 4:00 PM ET" above the chain and in each expiry chip's help tag | NVDA |
| Option volume vs average (2.3): "Options volume today 182K · avg 140K" | header | live |

## Mock-only figures
Option volume and its average (from `SY.avgVolume` and the change); the adjusted contract (NVDA 167.5); "—" greeks on the outermost strike; IV rank word thresholds (below 30 low, below 60 mid, else high); the IV implied by a typed limit (from the combination's vega).

## What a shell must provide
A box for `main` (opaque content), a place for `builder` (inspector or pane) unless `split`, `@@OVERLAYS@@`, menu items for the commands above, and a control that switches the Trade area to options (`A.do.symbol(sym, {view: 'options'})`).

## Known limits
- The review sheet is the review part's; the demo draws a stub to show the sentence.
- Replay shows today's chain (IB keeps no chain history) beside the replayed quote.
- In `split` at 640 px high the builder scrolls to reach Review.
- Size: about 51 KB of the 54 KB budget (above the 70% aim).

## Core requests
- Combination net price: core reads `net` in dollars per combination (`KD.strategyStats().net`), while IB quotes combinations per share. Suggest `review({kind: 'combo', net})` take the per-share price and word the sentence "net credit 1.13 ($113)".
