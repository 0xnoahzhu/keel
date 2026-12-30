# Peek in depth: the preview panel and its rules (version 2.3)

Shared sheet for everyone who draws or builds for canvas page r13. Version 1 (2026-12-21, the lead assistant) is kept as `r13/PANEL-v1.md`. Version 2 (2026-12-21) describes the panel **as built** in the shared files and the reference board `Q-P-Position`, and adds section W, how to write a kind. It is the one document a designer of a kind reads, together with the reference board's source (`src/Q-P-Position.src.html`), the small proofs `src/Q-P-Proof.src.html` (kind 4) and `src/Q-P-Proof2.src.html` (kind 5, a fill, with a list grouped by trade date), both written from this document alone, and the data guide (`kit/v11/DATA-KIT.md`).

**Version 2.3** (2026-12-21, the repair of the prototype `Q-Peek` after its review `r13/done/proto3-review.json`, and the shared findings of `r13/done/kinds-page.json`): (1) every kind's content lives once, in `r13/kinds/<kind>.js` and its fragments, and serves both its kind board and the prototype (W.12); (2) a kind reads one **moment** through `QP.clock(ctx)`: live, or a replay's moment with the prices, bars and session of then (W.12); (3) a 1D series of an earlier trade date is marked `past` (no now dot; the last price is a level across it, its rail line "today 1:52 PM"); (4) tag widths are measured, not estimated (`QP.textW`), a pushed `vlines` tag's elbow ends under the tag, and a time label is dropped only when a tag really touches it; (5) fact tooltips anchor to their column (`QP.place`), range items have tooltips, More's tooltip hides while its menu is open; (6) the right column names the quoted symbol when it is not the eyebrow's (kind 2: "TSLA 346.77"); (7) the walk keys of the hint card are a parameter (`QP.hint(open, walk, keys)`); (8) the rail's third line and the slice's EXT mark reach 4.5 : 1 (ink colours); (9) a small table under a stage keeps 4 px; (10) the Book tab follows the same tick as the head, names venues as the Trade page does (NASDAQ, Cboe), and says that a replay has no book; (11) a tab that a kind lacks falls back to its first tab, so the range control never stays hidden (`QP.tabs`, `QP.on`); (12) "order ticket" is "order window" everywhere (the owner chose the large order window on 2026-12-21). Section 3.1 rows 1 and 11 and section 3.2 rows 2, 4, 5, 11 and 12 now say what the boards show.

**Version 2.2** (2026-12-21, finishing the pattern before the eleven kinds; the brief called it "2.1", but that number was already taken by the check below): (1) the stage's geometry: the plot is 320 px wide so the leaders run 24 px, and one well encloses plot, leaders and rail (panel x 8 to 512) with every text edge where it was; (2) the head, Overview's fact block and the Details groups are fragments (`panel-head.html`, `panel-facts.html`, `panel-details.html`, with `QP.head`, `F.text`'s `mark` and `QP.group`'s `cov`), the head has a side column for kinds whose answer is the price (`QP.side`), and a Details heading's title is semibold as intended; (3) the stage paths for kinds 7, 9 and 11 (mode `'none'`, `vlines`, `seps`, `yTicks`, legend entries) are proved on scratch boards, with label and tag spreading; W is rewritten for all of it, and 3.2 rows 9 and 10 changed (see there).

**Version 2.1** (2026-12-21, an independent check of the pattern) answers in this document what a designer previously had to look up in the code, and adds to the shared files what the second proof needed: the answer line's width budget and its overflow guard (W.5), markers' `dayLabel` for the daily ranges and their tones (W.4), the rail's text and capacity limits (W.4), a note at the right of a Details group (`QP.group(title, rows, note)`, W.6), the value tones `warn` and `accent`, `F.chip`'s neutral default icon, the slice table's markup and the trade-date heading `qs-day` (W.9), and the variables `--qp-surface-shadow` and `--qp-close-ink`. Kind 5's and kind 11's answer lines in section 3.2 are shortened to fit. Nothing that the reference board or the first proof showed has moved.

## 1. What the panel is

**Why.** Keel (a Mac app for trading US stocks, ETFs and their listed options through IB Gateway) exists only as design mockups. Of seven layout designs the owner chose "Peek" on 2026-12-21 and asked for it to be designed in depth. Peek's idea: *checking is free*. Select any row, press Space, and a preview panel shows its chart, facts and commands; the arrow keys walk the list and the panel follows; Return opens the thing fully; Esc closes the panel. A list can also be shown as a gallery of tiles.

**What exists.** The first cut, board `G-Peek`, previewed three kinds in a 520 × 540 box (pictures `shots/pd-peek-open.png`, `shots/pd-gallery-peek.png`; concept `docs/concepts/peek.md`; review `docs/VARIANTS-AS-BUILT.md`). Three designers then drew kind 1 independently: `Q-P-Position-a` (Quiet), `-b` (Instruments), `-c` (Story). The lead chose **c** as the pattern, with changes (section 2 lists them in passing); it was rebuilt on shared files as **`Q-P-Position`**, the reference board. The three studies stay on the canvas unchanged.

**What "in depth" means for the panel.** One panel design that works for every kind of row, with rules for where it sits. Section 2 is the anatomy as built, section W how to write a kind on the shared files, section 3 the twelve kinds, section 4 the rules of behaviour, section 5 the project's fixed rules.

## 2. Anatomy as built (the same for every kind)

Panel coordinates: 0,0 is the panel's top left. **Width 520. Every left edge of content is on x 16, every right edge on x 504** (content width 488): the close button, the eyebrow, the tabs, the stage, the facts, the first command and the foot icon start at 16; the Open button, the quote column, the range control, the rail's prices, the facts' values and the More button end at 504. On the board the panel sits at 456, 24 (class `qs-dock`).

| # | Region | Height | Classes | What is in it |
|---|---|---|---|---|
| 1 | **Title bar** | 38 | `qp-bar` (fragment `panel-bar.html`) | close button `x-ctl` (15, the round grey × that the system's own preview panel carries; always visible, no word and no tooltip; Esc and Space close too; since 2026-12-24, before it was the red dot of a window); kind glyph `qp-glyph` (22, tinted ground; tones `up down warn`); title `qp-title` "**NVDA** · Position" (13); no pager (the owner removed "‹ 1 of 8 ›" on 2026-12-21: another row is chosen by clicking it beside the panel or with the arrow keys); **Open** `qp-open` (24 capsule; tooltip "Open NVDA on Trade · Return"). |
| 2 | **Head** | 94 | `qp-head` > `qp-hl` (left) + `qp-hr` (right) — fragment `panel-head.html`, values from `QP.head` | Left (`qp-hl`, about 312 wide beside a usual quote column): eyebrow `qp-eye` (13: symbol bold, name muted); **the answer line** `qp-ans` (32 high, at most 368 px, W.5): value `qp-ans-v` 26 px semibold, a word `qp-ans-w` 13 muted, a pill `qp-pill` (`up down warn accent`, plain without); an empty word or pill takes no room; the kind sentence `qp-say` (13 muted, 18 high, one line, cut at the column's edge: keep it under about 300 px, some 45 characters). Right (`qp-hr`, from `QP.quote`): last `qp-last` 20 semibold, change `qp-chg up/down` 12 with ▲▼ and signs, then the session chip `qp-sess` and bid × ask (12 muted); for a kind whose answer is the price, the side column `qp-hside` instead (W.5); or none. The answer line is the largest line of the panel. |
| 3 | **Tab row** | 28 + 8 below | `qp-tabsrow` (fragment `panel-tabs.html`) | the kit's `tabs sm` (cells at least 62 wide) at the left; the range control `seg qp-range` 1D · 5D · 1M · 1Y at the right edge. On a tab without the chart the range control is hidden with its place kept (`qp-hide` = visibility hidden), so nothing moves. A kind with one tab shows the range control alone; a kind with neither has no tab row (then 36 px more body). |
| 4 | **Body** | `--qp-body`, 336 in the reference | `qp-body scroll-y` (+ `sc` on a tab that scrolls) | **One height on every tab of a kind.** A tab that has more scrolls inside the body with the kit's look (`scroll-y`: no scroll bar; `sc`: the soft top edge). Each tab's content is wrapped in `qp-swap` (a 120 ms fade, off under Reduce Motion). |
| 4a | **Stage** (Overview) | 232 | `qp-stage` (fragment `panel-stage.html`) | one **well** `qp-well` (stage x −8 to 496, i.e. panel x 8 to 512, radius 12, `--qp-well` ground, hairline rim) encloses the plot, the leaders and the rail, so the stage reads as one object. The **plot** (x 0 to 320, y 26 to 204): session bands, grid, level lines (dashed), the series (a line with a soft area fill, or candles: rising hollow, falling filled), markers, the now dot with its halo. Session names sit at the top (y 7), time labels at y 210. The **rail** at the right (text x 350 to 488, prices right-aligned on 488 = panel x 504 with the facts' values): one entry per level, top to bottom by price. Each level's dashed line ends at the plot's edge and a curved **leader** runs 24 px to a **knot** (x 344), so no label ever sits on the price line. Rail entries keep a pitch of at least 36 px (2-line entries are 31 high, 3-line 46, gap 5): they are pushed apart and the leaders bend. Limits in W.4. |
| 4b | **Facts** (Overview) | 8 + 3 × 30 | `qp-facts` > `qp-f` | six facts in two columns (232 each, gap 24), rows 30 high with a hairline; label `qp-fl` 12 muted at the left, value `qp-fv` 13 right-aligned on the column's edge. Variants in section W.6. Stage + facts = 330 of the 336. |
| 5 | **Commands** | 50 | `qp-cmds` (fragment `panel-cmds.html`) | capsule buttons `qp-cmd` (30 high, 13 medium) each with its key cap; the same row on every tab. More (`qp-mo`), when a kind has more than fits, sits on the right edge and opens the kit's `menu`. Tooltips above, with the key cap. |
| 6 | **Foot** | 28 | `qp-foot` | one sentence (12 muted, one line, at most about 75 characters) after an info glyph: a consequence ("Closing cancels Sell stop 172.00 × 600.") or a source. Optional: without it (`QP.foot('')`) the panel is 28 shorter (554); keep the body at its height, do not stretch it to make up. |

Reference panel height: 38 + 94 + 36 + 336 + 50 + 28 = **582** (cap 600; the body may be at most 354 with a tab row and a foot).

**Type scale** (px size / line height; tabular digits everywhere, set on `qp-panel`): **26/32** the answer · **20/24** the head's last price · **13/16** body: title, eyebrow, sentence, fact values, rail prices (semibold), commands, headlines · **12/16** labels: fact labels, rail labels, notes, pager, foot, tab and range labels · **11/14** small: time labels, session names, rail detail lines, chips, key caps, tooltips. Nothing under 11.

**Colours.** Only the kit's variables, plus the panel's own, defined in `panel.css` for dark and light: `--qp-shadow` (the window's shadow), `--qp-well` (= `--bg`), `--qp-rim`, `--qp-band` (session band), `--qp-grid`, `--qp-seam` (dotted session and day separators, outlines), `--qp-area` (opacity of the area fill: .26 dark, .17 light), `--qp-track` (bars and meters), `--qp-tip-ring`, `--qp-tip-shadow`, `--qp-surface-shadow` (the board's window surface, used by `slice.css`), `--qp-close-ink` (the × on the close dot, shown on hover). They are built from kit variables (`--text-rgb`, `--win-edge`, `--win-hi`, `--bg`) except these literal values: black shadows `rgba(0,0,0,.34)` and `.14` (panel, dark), `.17` and `.07` (panel, light), `.25` / `.14` (tooltip, dark / light), `.22` (surface, both), and the close glyph `rgba(0,0,0,.62)` (both, on the kit's red `--wc1`). Value tones on text: `up`, `down` (the kit's `--up-ink`, `--down-ink`), `warn`, `accent` (`--warn-ink`, `--accent-ink`), `muted`. Level tones: `last` accent (dotted), `up` / `down` (a Buy / a Sell order; for rising and falling only otherwise), `warn` (alerts), `avg` and `plain` (muted).

**Tooltips** are real elements, so they can carry a key cap: put `qp-tt` on the trigger and a `<span class="qp-tip" aria-hidden="true">Words<i class="kbd">B</i></span>` inside it. They appear after the pointer rests 0.6 s; `qp-up` places one above, `qp-tl` / `qp-tr` anchor it to the trigger's left or right end.

**Look.** An OPAQUE panel window in the content colours: `--panel`, radius 14, a hairline and a long soft shadow. No glass on the body (Apple's rule: glass is for controls and navigation; content is opaque). Motion: tab switch fades in 120 ms; tooltips fade; nothing loops; all of it ends under `motion-off` and `prefers-reduced-motion`. (Not built yet: the panel growing from the row in 180 ms, the walk's cross-fade.)

**What changed from version 1 and from study c** (decided by the lead): commands at the bottom, the same on every tab; the range control in the tab row; the rail with leaders replaces chips on the lines; no "More Facts" that opens in place: a last tab **Details** instead, and one panel height on every tab; the answer line is 26 px (c had 30); the plot is 320 of 488 px wide (c had 292; 332 in version 2.0) and the well encloses the rail as in c while the rail's prices stay on the facts' edge (version 2.2); the last price's rail entry has a filled "Last" tag with the price in the accent colour (c filled the price); 1D names every session band of 44 px or more and ticks the narrower ones (with the hours in a tooltip); "Day range" is labelled "Regular range" (section 4, R12); the slice's hover buttons carry the panel's names (Add…, Reduce…, Close…, Options).

## W. How to write a kind (the shared files)

### W.1 The files, and the includes in this order
| File | What | Where it goes in the board |
|---|---|---|
| `r13/panel.css` | every `qp-` rule and the `--qp-` variables | `/* @@INC:r13/panel.css@@ */` right after `/* @@KIT-CSS@@ */` |
| `r13/slice.css` | the `qs-` rules: board surface, slice, table, chips, hover actions, hint card, bottom margin | `/* @@INC:r13/slice.css@@ */` next |
| `r13/panel.js` | `QP`: the stage builder and the values of the fragments | `/* @@INC:r13/panel.js@@ */` right after `/* @@KIT-JS@@ */` |
| `r13/panel-bar.html` | the title bar | `<!-- @@INC:r13/panel-bar.html -->` first inside the panel |
| `r13/panel-head.html` | the head: eyebrow, answer line, kind sentence, right column (W.5) | right after the bar |
| `r13/panel-tabs.html` | the tab row and range control | after the head |
| `r13/panel-stage.html` | the stage | first inside the Overview tab |
| `r13/panel-facts.html` | Overview's fact block, a loop over `p.facts` (W.6) | right after the stage |
| `r13/panel-details.html` | the Details tab: the groups of `p.details`, each with an optional coverage bar, and the end spacer (W.6) | alone inside the Details tab |
| `r13/panel-fact.html` | ONE fact row, rooted at the loop variable `f` | never in a board: `panel-facts.html` and `panel-details.html` include it (kbuild expands includes inside includes, one level) |
| `r13/panel-cmds.html` | the command row and the foot | last inside the panel |
| `r13/slice-hint.html` | the hint card | last inside the slice |
| `r13/board-foot.html` | Appearance Dark · Light, and the caption | after the surface, last in the root |

Build: `node tools/kbuild.js Q-P-<Kind> --kit kit/v11` (includes are pasted first, so an edit to a shared file reaches a board only when that board is built again). The only blocks a kind still writes itself are its slice rows and the bodies of its own tabs (Book and News, W.7; a small table, W.8).

### W.2 The board skeleton (copy it; the reference board is the same with kind 1's content)
```html
<style>
/* @@KIT-CSS@@ */
/* @@INC:r13/panel.css@@ */
/* @@INC:r13/slice.css@@ */
body { margin: 0; }
/* your own rules, prefix qx-, only if a kind really needs them */
</style> … (inside <helmet>, as FORMAT.md says)
<div class="{{p.rootCls}}" data-root="1" style="width: 1000px; height: 720px" onMouseDown="{{p.rootDown}}">
<!-- @@KIT-ICONS@@ -->
<div class="qs-surface">
  <div class="qs-slice">
    <div class="qs-tabsrow"> … the list's own tabs … </div>
    <div class="tbl hover qs-tbl" style="--cols: …"> … the rows (W.9) … </div>
    <div class="qs-grow"></div>
    <!-- @@INC:r13/slice-hint.html -->
  </div>
  <div class="{{p.panelCls}}" style="--qp-body: {{p.bodyH}}px" role="dialog" aria-label="{{p.aria}}">
    <!-- @@INC:r13/panel-bar.html -->
    <!-- @@INC:r13/panel-head.html -->
    <!-- @@INC:r13/panel-tabs.html -->
    <div class="{{p.bodyCls}}" tabIndex="-1">
      <sc-if value="{{p.on.overview}}" hint-placeholder-val="{{ true }}"><div class="qp-swap">
        <!-- @@INC:r13/panel-stage.html -->
        <!-- @@INC:r13/panel-facts.html -->
      </div></sc-if>
      <sc-if value="{{p.on.details}}" hint-placeholder-val="{{ false }}"><div class="qp-swap">
        <!-- @@INC:r13/panel-details.html -->
      </div></sc-if>
    </div>
    <!-- @@INC:r13/panel-cmds.html -->
  </div>
</div>
<!-- @@INC:r13/board-foot.html -->
</div>
```
```js
/* @@KIT-JS@@ */
/* @@INC:r13/panel.js@@ */
function panelVals(st, set) { … return p; }            // every value the panel shows; set(patch) changes the state
class Component extends DCLogic {
  state = Object.assign({}, QP.START);                // { tab: 'overview', range: '1D', theme: 'dark', menu: false }
  renderVals() {
    const set = (patch) => this.setState(Object.assign({ menu: false }, patch));
    return { p: panelVals(this.state, set), rows: …, ptabs: QP.ptabs('Orders') };
  }
}
```
The panel element, the body element and the `<sc-if>` around each tab body are written by the board; everything else comes from the fragments. A tab of the kind's own (Book, News, a small table) goes in its own `<sc-if value="{{p.on.<tab>}}">` between Overview and Details. The scratch boards `src/ZZ-P-Payoff.src.html`, `ZZ-P-DayCurve`, `ZZ-P-Lines` and `ZZ-P-Head` are complete minimal boards on this skeleton (no slice, the stage only; never shown to the owner).

### W.3 The contract of `p` (every hole of every fragment)
`p` is the object `panelVals(st, set)` returns. The names below are reserved; anything else under `p` is the kind's own (the reference uses `p.book`, `p.news`, `p.newsSrc`). Every flag must be a real boolean (the template's `<sc-if>`); the `QP` helpers guarantee that, so make these values with them.

**On the board's own elements**
| Hole | Type | Example | Made by |
|---|---|---|---|
| `p.rootCls` | string | `'keel qs-root light'` | `QP.rootCls(st)` |
| `p.rootDown` | function | closes the More menu | `() => { if (st.menu) set({ menu: false }); }` |
| `p.panelCls` | string | `'qp-panel qs-dock'` | literal |
| `p.bodyH` | number | `336` | literal: the body's one height for this kind |
| `p.bodyCls` | string | `'qp-body scroll-y'`, `'qp-body scroll-y sc'` on a scrolling tab | literal |
| `p.aria` | string | `'Preview: NVDA, position'` | literal |
| `p.on.<tab>` | boolean | `p.on.overview` | `QP.on(st, ['overview', 'details'])` |

**`panel-bar.html` → `p.bar`** = `QP.bar({ glyph, title, kind, at, of, open, walk, tone })`
| Hole | Type | Example |
|---|---|---|
| `glyph` | icon name of the kit's sprite | `'briefcase'` (position), `'clock'` (order), `'calendar'` (a day), `'chart-line'` (an index); see `kit/keel-icons.html` (there is no `'chart'`) |
| `glyphCls` | string | `'qp-glyph'`, `'qp-glyph warn'` (option `tone`) |
| `title` · `kind` | string | `'NVDA'` · `'Position'` |
| `hasOpen` · `openTip` | boolean · string | `true` · `'Open NVDA on Trade'` (the tooltip adds the Return key cap) |

**`panel-head.html` → `p.head`** = `QP.head({ sym, name, ans, tone, word, wordTone, pill, pillTone, say, quote, quoteSym })` (W.5)
| Hole | Type | Example |
|---|---|---|
| `cls` | string | `'qp-head'`; `'qp-head noq'` without a right column; `'qp-head side'` with the side column |
| `sym` · `name` | string | `'NVDA'` · `'NVIDIA Corp'` (the eyebrow: the first bold, the second muted; a day uses `'Thu, Dec 3'` · `'Recorded by Keel'`) |
| `ans` · `ansCls` | string | `'+4,890.00'` · `'qp-ans-v up'` (from `tone`) |
| `word` · `wordCls` | string | `'unrealized'` · `'qp-ans-w'`; `'▲ +4.41'` · `'qp-ans-w up'` (from `wordTone`) |
| `pill` · `pillCls` | string | `'+4.63%'` · `'qp-pill up'` (from `pillTone`); `''` · `'qp-pill'` for none |
| `say` | string | `'Held 600 @ 176.20 · 44.5% of net liquidation'` (plain text: a hole cannot carry `<b>`) |
| `hasCost` · `cost` · `costPick` | boolean · string · function | from `cost: { text, pick }`: the diluted cost of a stock position after `say`, a button that opens its explanation in Details (`r13/DILUTED-COST.md`); `QP.group(…, { lines, say })` draws the rounds |
| `hasQuote` · `hasSide` | boolean | which right column (`quote: 'last'` the default with a `sym`, `'side'`, `'none'`) |
| `q.last` · `q.chg` · `q.chgCls` · `q.session` · `q.ba` | string | the usual column (`QP.quote(sym)`): `'184.35'` · `'▲ +5.96  +3.34%'` · `'qp-chg up'` · `'Regular'` · `'184.35 × 184.36'` (in a replay `'Replay 9:41 AM'`) |
| `q.hasSym` · `q.sym` | boolean · string | true when `quoteSym` differs from the eyebrow's symbol: the column then starts with that symbol, muted ("TSLA 346.77", kind 2) |
| `q.rows[] {k, v}` · `q.session` · `q.time` | list · string | the side column (`QP.side(sym)`): `[{ k: 'Bid × ask', v: '217.61 × 217.62' }, { k: 'Volume', v: '32.38M' }]` · `'Regular'` · `'1:52 PM'` |

**`panel-tabs.html` → `p.tabs`** = `QP.tabs(list, st, set, { chartTabs, ranges })`, `list` = `[['overview', 'Overview'], ['details', 'Details']]`
| Hole | Type | Example |
|---|---|---|
| `show` | boolean | `true` (false: no tab row; give `list` `[]` and `ranges: false`) |
| `hasTabs` | boolean | `true` when there are two tabs or more |
| `list[]` | `{ id, label, cls, sel, dk, pick }` | `{ label: 'Book', cls: 'tab on', sel: 'true', dk: 'tab-book', pick: fn }` |
| `hasRange` · `rangeCls` · `rangeLabel` | boolean · string · string | `true` · `'seg qp-range'`, `'seg qp-range qp-hide'` on a tab not in `chartTabs` (default `['overview']`) · `'Chart range'` |
| `ranges[]` | `{ id, label, cls, dk, tip, pick }` | `{ label: '1M', cls: 'seg-i qp-tt on', dk: 'range-1M', tip: '22 trading days, daily candles', pick: fn }` (each item carries its tooltip, the last anchored right); with `seg: [['payoff', 'Payoff'], ['price', 'Price']], segKey: 'view', segLabel: 'Picture'` the same control offers another choice and sets `st.view` (kind 7; `data-k` is then `view-payoff`, `view-price`) |

**`panel-stage.html` → `p.stage`** = `QP.stage({...})` (W.4). Holes: `bands[] {x, w}`, `bandH`, `grid[] {d}`, `seps[] {d}`, `levels[] {line, lineCls, ghost, ghostCls, lead, leadCls, knotCls, kx, ky}`, `isLine`, `area`, `line`, `isCandles`, `upWick`, `downWick`, `upBody`, `downBody`, `vlines[] {d, cls, hasLabel, label, x, labCls}`, `lines[] {d, cls}`, `markers[] {x, y, cls, ringCls, stem, stemCls, hasLabel, label, lx, ly}`, `hasNow`, `nowX`, `nowY`, `names[] {x, label, tip}`, `ticks[] {x, tip}`, `xLabels[] {x, label}`, `rail[] {cls, top, hasSwatch, swatchCls, hasIcon, icon, iconCls, isLast, isLevel, label, price, l2, hasL3, l3, l3Cls}`. Example rail entry: `{ cls: 'qp-re down', top: 183, label: 'Sell stop × 600', price: '172.00', l2: '6.7% below · held at IB', hasL3: true, l3: '−2,520.00 against cost', l3Cls: 'qp-r3 down', hasIcon: false, isLast: false, isLevel: true }`.

**`panel-facts.html` → `p.facts`** = a list of rows made by `QP.F` (W.6). **`panel-details.html` → `p.details`** = a list of `QP.group(title, rows, note, { cov })` → `{ title, rows, note, hasNote, hasCov, cov }`. Each row (`panel-fact.html`, rooted at `f`): `cls, hasLabel, label, isText, hasMark, mark, vCls, value, hasNote, note, isMeter, meter, isRange, lo, hi, barCls, hasTick, tick, at, isChip, chipCls, icon, chip, isTwo, sub, isSentence, hasTip, tip`. Never build a row by hand: `QP.F` sets every flag.

**`panel-cmds.html` → `p.cmds`** = `QP.cmds(list, st, set, { more })`, `list` = `[{ label, key, tip, id, pick }]`; **`p.foot`** = `QP.foot(text, icon)`
| Hole | Type | Example |
|---|---|---|
| `list[]` | `{ label, key, hasKey, tip, dk, cls, pick }` | `{ label: 'Close…', key: 'C', hasKey: true, tip: 'Sell all 600 shares in the order ticket', dk: 'cmd-close' }` |
| `hasMore` · `moreTip` · `moreCls` | boolean · string · string | `true` · `'Modify Stop…, Alert…'` · the More button's classes (`open` while its menu is open: its tooltip is hidden then) |
| `menuOpen` · `menu[] {label, pick}` · `toggle` · `stop` | boolean · list · functions | the More pull-down; `stop` keeps the root's mousedown from closing it |
| `p.foot.show` · `text` · `icon` | boolean · string · icon name | `true` · `'Closing cancels Sell stop 172.00 × 600.'` · `'info'` |

**`slice-hint.html` → `p.hint`** = `QP.hint(open, walk, keys)`: `{ open: 'Open on Trade', walk: 'Walk the list', prev: '↑', next: '↓' }` (Space Preview · ↑ ↓ walk · Return open · Esc Close); `keys: ['←', '→']` for a strip or a gallery (kinds 9 and 10 still draw their own card, a `qx-` stand-in from before this parameter).
**`board-foot.html` → `p.board`** = `QP.board(st, set, caption)`: `{ themes[] {label, cls, dk, pick}, caption: 'Q-P-Position · Peek preview, kind 1 of 12 · the shared pattern' }`.

### W.4 The stage builder
```js
const stage = QP.stage(Object.assign(QP.series('NVDA', st.range || '1D'), { levels, markers }));
```
- **Geometry** (stage coordinates; the stage is the panel's content box, panel x 16 to 504): the **plot** x 0 to 320, y 26 to 204; the **leaders** 24 px, from the plot's right end (320) to the knots (344); the **rail's text** x 350 to 488 (the prices right-aligned on 488 = panel x 504, with the facts' values); the **well** encloses all three, stage x −8 to 496 (panel x 8 to 512), 232 high, radius 12; session names at y 7, time labels at y 210. `QP.G` and `QP.PLOT` (`{x: 0, y: 26, w: 320, h: 178}`) carry these numbers; the builder returns `frame` (the KC frame) too, for a kind that needs `frame.x(i)` or `frame.y(price)`.
- `QP.series(sym, range)` → `{ bars, range, mode, interval }` from KD, at the clock's moment (W.12; in a replay the bars end at that moment): **1D** = the whole trade date so far from 8:00 PM the evening before, 5-minute closes as a line; **5D** = five trade dates of 30-minute closes; **1M** = 22 daily candles; **1Y** = 252 daily closes.
- `levels`: `[{ price, priceText, tone, label, l2, l3, l3Tone, icon, span, swatch, from }]`, sorted by the builder (highest first). `tone`: `'last'` (the last price; its entry gets the filled "Last" tag), `'up'` / `'down'` (a Buy / Sell order), `'warn'` (an alert, with `icon: 'bell'`), `'avg'` or `'plain'`. `l2` is the distance and state (`QP.away(px, last)` → "3.1% above"); `l3` an optional consequence in its tone ("−2,520.00 against cost"). `span: { from: {day, minute}, to: {day, minute} }` draws the line only while something was true (a cancelled order) and a faint dotted run from there to the leader. `from: 'end'` with `swatch` makes a **legend entry**: no dashed line across the plot, only a short run in the line's own style from the end of the line whose `cls` is the swatch to the leader (kind 11).
- `markers`: `[{ day, minute, price, tone, label, dayLabel }]` — a dot with a ring at the bar that holds that moment (on 1D the 5-minute bar, on 5D the 30-minute bar, on 1M and 1Y the day's bar), at the height of `price`; the label is a tag on the time axis joined by a dotted stem (it never covers the line; time labels it would touch are dropped). Tags that would touch are pushed apart (4 px gap) and a tag that no longer sits under its dot gets a bent stem; four tags of about 8 characters fit (ZZ-P-DayCurve), keep each under about 30 characters. A tag's width is measured from the font (`QP.textW(text, bold)`, a table of the 11 px glyph widths: "Strike 185" is 66 px, not the 77 the old 6.3 px a character gave); a time label is dropped only when a tag would touch it (4 px). `tone`: `up` (a buy), `down` (a sale), `warn` (a rejection), `accent`, `plain` (anything else, drawn in the text colour); any other tone draws no dot. On 1M and 1Y the tag shows `dayLabel` when you give one: a time of day means nothing on a daily bar ("Placed 10:05 AM" on 1D, "Placed today" on 1M). A marker whose moment the range does not show is left out. Markers have no tooltip. In a picture of its own (mode `'none'`) a marker takes `x` (stage px) instead of a moment.
- **Rail limits.** The rail is 138 px. Line 1 holds the label (12 px) and the price (13 px semibold): together at most about 22 characters ("Sell stop × 600" with "172.00" just fits; "Previous close" with an index's "6,083.27" does not: write "Prev. close"); lines 2 and 3 (11 px) at most about 24 characters. A longer text ends in "…" (the audit reports it as ellipsis text): shorten it. The rail holds at most six 2-line entries, or five with one 3-line entry (entries plus their 5 px gaps must fit 228 px); with more, entries leave the stage at the top. Two levels at the same price get two entries, one under the other, and their lines coincide. The rail stands inside the well, 4 px above its bottom edge at the lowest.
- Session bands: shaded outside the regular session on 1D and 5D. On **1D** every session is named at the top when its band is at least 44 px and wide enough for its name, otherwise a small tick; both carry a tooltip with the hours. Names and hours come from `KD.HOURS` (never typed in the board).
- Several series on one scale: `lines: [{ bars, cls: 'qp-ln1' | 'qp-ln2' | 'qp-ln3' }]` (solid accent, dashed text, dotted muted: distinguishable without colour, none in the gain or loss colour); a rail entry shows its line's style with `swatch`.
- **A picture that is not a price series** (a payoff, an account's curve): `mode: 'none'` and `y` (value → stage y), plus any of `paths: [{ d, cls }]` (drawn in the well: `qp-ln qp-ln1|2|3` for lines, `qp-pf-gain` / `qp-pf-loss` for a payoff's areas), `xLabels: [{ x, label }]`, `yTicks: [{ y }]` (the grid; none without), `seps: [x]` (dotted separators), `vlines: [{ x, tone, label }]` (dashed verticals named by a tag above the plot, its width measured as a marker tag's; tags that would touch are pushed apart and a tag that left its line is joined to it by an elbow that ends under the tag, so no dash is left beside it). Levels and markers then use `y` too. With `bars` (rebased pseudo-bars) and a real range instead of `[]` / `'custom'`, mode `'none'` keeps the session bands and names and draws only `lines` (kind 11).
- **A series that ends before now** (a row of an earlier trade date on 1D: an old fill, cancel or notification): set `series.past = true`. The builder then draws no now dot, and the level of tone `last` runs across the whole plot; give its `l2` as "today 1:52 PM", so nobody reads the line's end as the last price.
- `QP.away(px, ref)` measures from `ref`, normally the last price: "5.0% below" is the distance from the last, not from the day's low or the order's closest approach (kind 4 adds "closest 3.58 above" itself).
- The scale always includes every level's and every marker's price, so a far level squeezes the series (on 1Y NVDA's levels all sit in the lowest fifth and the leaders climb steeply: that is expected).

**Three proved calls** (each drawn in dark and light on a scratch board; copy and adapt; `fm` is `KD.fmt`):
```js
// kind 7, the payoff at expiry of one NVDA Dec 18 185 Call bought at the ask (ZZ-P-Payoff). The range control is the switch Payoff | Price:
// tabs: QP.tabs(TABS, st, set, { seg: [['payoff', 'Payoff'], ['price', 'Price']], segKey: 'view', segLabel: 'Picture' }), state { view: 'payoff' }
const q = KD.quote('NVDA', 0), ch = KD.chain('NVDA', '20261218', 0), c = ch.rows.find((r) => r.strike === 185).call;
const legs = [{ kind: 'opt', sym: 'NVDA', right: 'C', strike: 185, expiryId: '20261218', qty: 1, price: c.ask }];
const ss = KD.strategyStats(legs, 'NVDA'), be = ss.breakevens[0];
const pf = KC.payoff(KD.payoff(legs, +(q.last * 0.9).toFixed(2), +(q.last * 1.1).toFixed(2), 80, 'NVDA'), QP.PLOT);
const stage = QP.stage({ mode: 'none', bars: [], range: 'custom', y: pf.y, yTicks: pf.yTicks,
  paths: [{ d: pf.profit, cls: 'qp-pf-gain' }, { d: pf.loss, cls: 'qp-pf-loss' }, { d: pf.today, cls: 'qp-ln qp-ln3' }, { d: pf.expiry, cls: 'qp-ln qp-ln1' }],
  xLabels: pf.xTicks.map((t) => ({ x: t.x, label: t.label })),
  vlines: [{ x: pf.x(185), tone: 'plain', label: 'Strike 185' }, { x: pf.x(be), tone: 'plain', label: 'Breakeven ' + fm.n(be, 2) }, { x: pf.x(q.last), tone: 'last', label: 'Today ' + fm.n(q.last, 2) }],
  levels: [{ price: 0, priceText: '0.00', tone: 'plain', label: 'Zero', l2: 'above it the call gains' },
           { price: ss.maxLoss, priceText: fm.sg(ss.maxLoss, 2), tone: 'down', label: 'Max loss', l2: 'at or below 185 at expiry' }] });
// Price: QP.stage(Object.assign(QP.series('NVDA', '1D'), { levels: [Last, Strike 185.00 (plain), Breakeven 191.83 (avg)] }))

// kind 9, the account's day P&L through a past trade date with its fills (ZZ-P-DayCurve). KD has no ready curve for a past date, but
// KD.accountAt(day, minute) answers for any moment: sample it every 5 minutes from the date's 8:00 PM start to 7:59 PM (at 8:00 PM the next date begins).
const DAY = -1, info = KD.dayInfo(DAY), P = QP.PLOT, s0 = info.sessions[0], t0 = s0.startDay * 1440 + s0.start, N = 288;
const at = (t) => { const a = t0 + t, d = Math.floor(a / 1440); return KD.accountAt(d, a - d * 1440).dayPnl; };
const vals = []; for (let i = 0; i <= N; i++) vals.push(at(Math.min(i * 5, N * 5 - 1)));
const lo = Math.min(0, ...vals), hi = Math.max(0, ...vals), x = (t) => P.x + t / (N * 5) * P.w, y = (v) => P.y + 10 + (hi - v) * (P.h - 20) / (hi - lo || 1);
const tOf = (s) => s.startDay * 1440 + s.start - t0, close = at(DAY * 1440 + info.closeMinute - t0);
const stage = QP.stage({ mode: 'none', bars: [], range: 'custom', y,
  paths: [{ d: 'M' + vals.map((v, i) => x(i * 5).toFixed(1) + ' ' + y(v).toFixed(1)).join('L'), cls: 'qp-ln qp-ln1' }],
  seps: info.sessions.slice(1).map((s) => x(tOf(s))), xLabels: info.sessions.slice(2).map((s) => ({ x: x(tOf(s)), label: fm.hm(s.start) })),
  markers: KD.FILLS[String(DAY)].filter((f) => f.tradeDay === DAY).map((f) => { const t = f.day * 1440 + f.minute - t0, sold = f.side === 'SLD';
    return { x: x(t), price: at(t), tone: sold ? 'down' : 'up', label: (sold ? '−' : '+') + fm.n(f.qty, 0) + ' ' + f.sym }; }),
  levels: [{ price: 0, priceText: '0.00', tone: 'plain', label: 'Zero', l2: 'no gain, no loss' },
           { price: close, priceText: fm.sg(close, 2), tone: QP.dir(close), label: 'Day P&L', l2: 'at the 4:00 PM close' },
           { price: vals[N], priceText: fm.sg(vals[N], 2), tone: 'plain', label: 'At 8:00 PM', l2: 'end of the trade date' }] });

// kind 11, three day lines rebased to percent on one scale, each named at its end (ZZ-P-Lines)
const SYMS = [['NVDA', 'qp-ln1'], ['MSFT', 'qp-ln2'], ['AAPL', 'qp-ln3']], range = st.range || '1D';
const pct = (sym) => { const s = QP.series(sym, range), base = range === '1D' ? KD.quote(sym, 0).prevClose : s.bars[0].o, k = (v) => (v / base - 1) * 100;
  return Object.assign({}, s, { bars: s.bars.map((b) => Object.assign({}, b, { o: k(b.o), h: k(b.h), l: k(b.l), c: k(b.c) })) }); };
const ser = SYMS.map(([sym, cls]) => ({ sym, cls, s: pct(sym) })), main = ser[0].s;
const stage = QP.stage({ bars: main.bars, range, mode: 'none', interval: main.interval, lines: ser.map((v) => ({ bars: v.s.bars, cls: v.cls })),
  levels: ser.map(({ sym, cls, s }) => { const v = s.bars[s.bars.length - 1].c;
    return { price: v, priceText: fm.pct(v), tone: 'plain', label: sym, swatch: cls, from: 'end', l2: 'day P&L ' + fm.sg(KD.positionRows(0).find((r) => r.id === sym).dayPnl, 2) }; }) });
```
What kind 9's designer should know: `KD.dayInfo(-1).pnl` (−972.28, the answer of 3.2) is the account's day P&L **at the 4:00 PM close**; `accountAt` runs on through the after-hours session and ends the trade date at −549.38 (7:59 PM). Name which one the answer is (the proof shows both on the rail). The curve does not start at zero at 8:00 PM (it is measured against the previous close). The fills of a past date are `KD.FILLS['-1']` filtered by `tradeDay` (one of Thursday's, f12, sits on Wednesday's calendar day at 8:14 PM).

### W.5 The head and the answer line
The head is the fragment `panel-head.html`; give it `p.head = QP.head({...})`. The answer line is the answer to the trader's first question about that row, in 26 px: a value (`ans`; `tone: 'up' | 'down'` only for a gain or a loss, with its sign), then one muted word (`word`; `wordTone: 'up' | 'down'` when the word is a change, kinds 3 and 10) and at most one pill (`pill`, `pillTone`: `up`, `down`, `warn`, `accent` or none). Leave a word or pill out (or `''`): an empty one takes no room. Under it, the kind sentence (`say`, one line, muted, at most about 300 px, some 45 characters; plain text).

**The right column** (`quote`):
- `'last'` (the default with a `sym`; `quoteSym` when the stage shows another symbol, kind 2's TSLA): `QP.quote(sym)`: the last 20 px, the change, the session chip and bid × ask.
- `'side'`: for a kind whose answer **is** the last price (kind 3, a stock not held; kind 10, an index). `QP.side(sym)` gives key-value rows (key 12 px muted, value 13 px) and, at the bottom where the usual column has it, the session chip with the time; the last is never repeated. A stock or ETF: "Bid × ask 217.61 × 217.62" and "Volume 32.38M". An index (`SY` type `'IND'`: no book, no volume at IB): "Regular range 6,807.74 – 6,881.44" only.
- `'none'`: no right column (kind 8, kind 9, kind 11; a kind whose eyebrow is not a symbol gives `sym` and `name` as two words, e.g. "Thu, Dec 3" · "Recorded by Keel").
```js
head: QP.head({ sym: 'NVDA', name: 'NVIDIA Corp', ans: '+4,890.00', tone: 'up', word: 'unrealized', pill: '+4.63%', pillTone: 'up', say: 'Held 600 @ 176.20 · 44.5% of net liquidation' })   // kind 1
head: QP.head({ sym: 'AMZN', name: y.name, ans: fm.n(q.last, 2), word: QP.arrow(q.chg) + ' ' + fm.sg(q.chg, 2), wordTone: QP.dir(q.chg), pill: fm.pct(q.chgPct), pillTone: QP.dir(q.chgPct), quote: 'side', say: 'Not held · in Mine, Macro' })   // kind 3; kind 10 the same with 'SPX' and say 'View only · SPY follows this index'
head: QP.head({ sym: info.label, name: KD.SOURCES[info.source].label, ans: fm.sg(info.pnl, 2), tone: QP.dir(info.pnl), word: 'day P&L', pill: info.fills + ' fills', quote: 'none', say: '…' })   // kind 9
```
**Width budget of the answer line** (value + word + pill with their 8 px gaps): **368 px** beside the usual column (the left column is about 312 px and the line may run 56 px further, beside the quote's short change line); **488 px** without a right column; beside the side column only the left column: **315 px** for a stock ("Bid × ask" row), **266 px** for an index (its range row is 206 px wide; SPX's "6,151.40 ▲ +68.13 +1.12%" measures about 249 (measured with the old figures 6,842.10 ▲ +75.78, the same number of characters)). Further than that it is cut, and the kshot audit reports clipped text. Measured: "+4,890.00 unrealized +4.63%" 270; "Sold 50 @ 222.80 12:48 PM" 284; "Buy 200 @ 134.00 limit Working" 330; "Sell 100 @ 195.00 limit Cancelled" 338; "Sold 50 @ 222.80 12:48 PM +412.60 realized" 407 (too long: that is why kind 5 has no pill). Rough rule: 15 px a character of value, 7 of word, 7.5 of pill plus 14. Section 3.2 gives each kind's answer and sentence.

### W.6 Facts and Details
Six facts on Overview, two columns, 30 px rows: put them in `p.facts` and include `panel-facts.html` after the stage. **A label says exactly what the figure is** (R12). Make each row with `QP.F`:
- `F.text(label, value, { tone, note, mark, tip, wide, tall })` — a figure or words, with an optional muted note after it ("171.79M · 94% of a usual day") and an optional mark before it (`mark: 'EXT'`, the hours that are not Regular). `tone`: `up`, `down`, `warn`, `accent`, `muted`.
- `F.signed(label, v, dp, { pct })` — "+750.49" in the gain or loss colour, sign always shown.
- `F.range(label, lo, hi, at, { tick, wide })` — lo ——●—— hi; `tick` marks a second value (the average cost on the 52-week bar); `wide` makes the bar 120.
- `F.meter(label, text, pct)` — a short meter before the figure (a share of net liquidation).
- `F.chip(label, text, { tone, icon })` — an order or a state as a capsule. `tone` defaults to `accent`, `icon` to `info`: give the thing's own (`arrow-down-right` a sell, `arrow-up-right` a buy, `clock` working, `info` a source).
- `F.two(label, value, sub)` — a figure with a muted second line under it (44 high: use two side by side, or `wide`).
- `F.sentence(text, { tone: 'muted' })` — a whole row of words across both columns (an hours sentence, a consequence).
- `tall` lets a wide value wrap (left-aligned); `tip` gives the row a tooltip (above).
- Wrap the list in **`QP.place(rows)`**: a tooltip of the left column is then anchored to the row's left end, one of the right column (or a wide row) to its right end, so no tooltip runs past the panel ("Regular range" once ran 10 px past the board). `QP.group` does it for Details.

**Details** holds everything else, in groups: `p.details = [QP.group('Position', rows, note, { cov })]`, and the tab body is the fragment `panel-details.html` alone (it ends with the `qp-end` spacer). The note sits at the group heading's right, muted ("at 1:52 PM"); `cov: QP.coverage(order.hours)` draws an order's hours coverage bar between the heading and the rows (kind 4: `QP.group('Trading hours', [F.sentence(KD.hoursStatus(o.hours, o.tif)), F.sentence(KD.HOURS.sentences.work, { tone: 'muted' })], th.label, { cov: QP.coverage(o.hours) })`). Give the body `sc` on this tab (`p.bodyCls`), whether or not it scrolls. The Details tab may be shorter than the body (kind 5's is): it does not stretch.

### W.7 Book and News (kinds 1 and 3): copy the blocks from the reference board
`p.book = QP.book(sym)` → `{ src, spread, asks[] {mm, px, size, w}, bids[], prints[] {time, px, size, venue, at} }` (8 levels a side, 15 prints; a book without a subscription says "Top of book" and carries `note`). It uses the clock's tick (W.12), so its best bid and ask are the head's; venues are named as on the Trade page (`NASDAQ`, `Cboe`, not `NSDQ`, `CBOE`). In a replay IB has no book of then: `src` is "Live only", `hasNote` true and `note` says so (`r13/kinds/booknews.html` draws it under the Depth heading). The number of levels is the panel's (8, as the body fits); the Trade page shows as many as its own box fits, so the two can differ in length, never in price. `p.news = QP.news(sym, 6)` → `[{ headline, tag, tagCls, meta }]`, newest first. The markup is in `src/Q-P-Position.src.html` between `p.on.book` and `p.on.details` (classes `qp-book qp-lad qp-tns qp-bt qp-bhd qp-brow qp-szb qp-spread qp-prow qp-news qp-n qp-nh qp-nm qp-nt qp-src`). Both fill the 336 body exactly.

### W.8 Other shared blocks
- **The hours coverage bar** (an order's trading hours, `docs/HOURS-SPEC.md` section 2): `QP.coverage(order.hours)` → `{ segs[] {left, width, cls, tip}, ticks[] {left, label, cls}, hasNow, now }`, percent of the bar; give it to a Details group (`QP.group(title, rows, note, { cov })`, W.6) and `panel-details.html` draws it (the proof board's Details). Covered sessions are filled, the others outlined; every segment's tooltip names the session and its hours. On 488 px the "9 PM" tick would touch "8 PM", so it is left out (its time is in the Early and Overnight tooltips). The status sentence: `KD.hoursStatus(hours, tif)`; the read-only line: `KD.HOURS.sentences.work`.
- **A small table** (kind 9's fills, kind 11's three positions): `<div class="qp-mt" style="--cols: 60px 1fr 1fr 1fr"><div class="qp-mh"><span>Symbol</span><span class="r">Day</span>…</div><div class="qp-mr"><span>NVDA</span><span class="r up">+3.34%</span>…</div>…<div class="qp-mr sum">…</div></div>` (header 22, rows 26, the sum row bold).
- **A mark** inside a value: `<span class="qp-mark">EXT</span>` (hours that are not Regular).
- **Formatters**: `KD.fmt` (n, sg, pct, vol, hm, dayLabel), `KU.cx`, and `QP.dir(v)` 'up' | 'down', `QP.arrow(v)` ▲▼, `QP.away(px, ref)`, `QP.pctOf(lo, hi, v)`, `QP.usualPct(sym)`, `QP.nb(text)` (keeps "4:00 PM" and a bracket on one line).

### W.9 The slice (left, 420 wide)
- The list's tab row: `<div class="qs-tabsrow"><div class="tabs sm qs-ptabs"><sc-for list="{{ptabs}}" as="t"><div class="{{t.cls}}">{{t.label}}<span class="qs-cnt">{{t.n}}</span></div></sc-for></div></div>` with `ptabs: QP.ptabs('Orders')` (Positions 8, Orders 4, Filled 3, Cancelled 2 from KD). The counts of Filled and Cancelled are **today's** (`KD.FILLS['0']`, `KD.CANCELLED['0']`), as the app's own tab counts are, while those lists also show earlier trade dates (7 and 4 rows): the count is not the number of rows below it.
- The table: the kit's `tbl hover qs-tbl` with `--cols`; rows `tr` 30 high; the previewed row `tr on` (the list has the keyboard). `qs-sym` for a symbol cell (`b` bold; `qs-sub` muted text after it); `qs-chip` for a working order on a row (`<i>EXT</i>` inside for the hours mark). The markup (the reference's):
```html
<div class="tbl hover qs-tbl" style="--cols: 164px 66px 72px 1fr">
  <div class="tbl-head"><div class="th sort asc">Symbol</div><div class="th num">Qty</div><div class="th num">Last</div><div class="th num">Unrealized</div></div>
  <div class="tbl-body" style="padding-top: 5px">
    <sc-for list="{{rows}}" as="r" hint-placeholder-count="8"><div class="{{r.cls}}" data-k="{{r.dk}}"><span class="qs-sym"><b>{{r.sym}}</b></span><span class="num">{{r.qty}}</span> …</div></sc-for>
  </div>
</div>
```
  Column widths: the table is 420 wide and every cell has about 18 px of padding (the last a little more), so a column must be its widest text plus about 20 (measured in `Q-P-Proof2`: a time "Wed 8:14 PM" needs 100, a price "450.41" 64, "Pre-market" in 13 px 92). A cell that is too narrow ends in "…" through the kit, which the audit does NOT report: check with `["eval","JSON.stringify([...document.querySelectorAll('.qs-tbl .tr > *')].filter(e=>e.scrollWidth>e.clientWidth+0.5).map(e=>e.textContent))"]` (it must print `[]`). Keep three or four columns: what does not fit is in the panel anyway (R1).
- **A list grouped by trade date** (Filled, Cancelled): a heading `<div class="qs-day">Thu, Dec 3<span>Recorded by Keel</span></div>` (28 high, the date at the left, the source label muted at the right) before each day's rows, inside `tbl-body`; repeat the groups with an outer `<sc-for>`. The pager counts every row of every group shown ("1 of 7"). See `Q-P-Proof2`.
- **Hover actions** (position rows only; watchlist rows have none): `<div class="qs-acts">` as the row's last child, buttons `btn sm qp-tt` (the last `qp-tr`) named exactly as the panel's commands — **Add…, Reduce…, Close…, Options** — each with a tooltip and its key cap. (The prototype renames the portfolio part's Add and Reduce to Add… and Reduce… on stock rows; an option row keeps the part's own Add and Reduce.) They cover the right of the row over a fade.
- A total row: `qs-total` with the same `--cols`. The hint card: the fragment `slice-hint.html` after `qs-grow`.

### W.10 What a kind may add, and what it must never do
- **May**: its own head values and facts through `QP.head` and `QP.F` (the fragments draw them; a head or fact block written by hand is a copy that the next fix will miss), its own tab bodies, its own slice rows and columns, and CSS of its own **under the prefix `qx-`** in its own board, for something the shared classes do not have (for example kind 12's ticket and the handles on its lines). Colours in `qx-` rules: the kit's and the `--qp-` variables only.
- **Must never** (a designer of one kind; the repairer of the pattern may): edit `r13/panel.css`, `slice.css`, `panel.js` or a fragment (other designers include them at the same time), copy and bend a fragment into the board, set a different panel width, move the content edges off 16 / 504, change the body height between tabs, or type session names, hours or prices into the board. When something is missing, write it in your report (what, for which kind, and the `qx-` stand-in you used).

### W.11 Checks before you report
`node tools/kbuild.js Q-P-<Kind> --kit kit/v11` prints no problem; `KEEL_PORT=8768 node tools/kshot.js Q-P-<Kind> --w 1000 --h 720 --do '[["wait",2500],["shot","x.png"],["click","css=[data-k=tab-details]"],["shot","y.png"],["click","css=[data-k=theme-light]"],["shot","z.png"],["audit"]]'` prints no console error and no clipped text; every tab and range clicked (`data-k` = `tab-<id>`, `range-1D` …, `theme-light`, `cmd-more`); the panel's height the same on every tab (`["eval","document.querySelector('.qp-panel').offsetHeight"]` on each tab); no ellipsis in the slice's cells (the eval of W.9); the audit's "clipped text" empty (it catches an answer line over 368 px, a kind sentence over the column, a rail text too long); every figure from KD. The audit's "overlappingText" between "Total · positions" and its count is a false alarm (the count sits inside the label run).

### W.12 One implementation per kind, the clock, and how the prototype uses them
- **Where a kind lives.** Each kind's content is one function in `r13/kinds/<kind>.js` (`QK1` position, `QK2` option position, `QK3` symbol, `QK4` order, `QK5` fill, `QK6` cancelled, `QK8` notification, `QK10` index, `QK11` several rows; kinds 7, 9 and 12 are still written in their boards), with its own tab bodies as fragments in the same folder (`booknews.html` for Book and News, `several-table.html`, `optionpos.css`, `several.css`). `QKn(id, st, set, ctx)` returns the whole `p` of W.3 (bar, head, tabs, on, stage, facts, details, cmds, foot, bodyH, bodyCls, aria). The kind board `src/Q-P-<Kind>.src.html` includes the file and calls it with no `ctx` (the board's data: today at 1:52 PM, tick 0); the prototype `src/Q-Peek.src.html` includes the same files and calls the same functions with the app's state. A change to a kind is made once, in `r13/kinds/`, and reaches both after both are built again (`node tools/kbuild.js Q-P-<Kind> --kit kit/v11`, `zsh tools/qshell.sh Q-Peek`).
- **`ctx`** (all optional): `tick` (the quotes' tick), `at` (a replay's moment `{ day, minute }`, or none when live), `q(sym)` (the app's quote, used in a replay), `go` (the commands' actions: `go.add`, `go.reduce`, `go.close`, `go.options`, `go.chain`, `go.stop`, `go.modifyStop(order)`, `go.alert`, `go.replay`, `go.charts` …; a board leaves them out and its commands do nothing), `rows` (positions), `orders`, `fills`, `cancelled`, `notes`, `alerts`, `lists`, `sym`, `lineOrder`.
- **The clock.** A kind starts with `const T = QP.clock(ctx)` and takes every price and time from it, never from `KD.NOW` or `KD.quote(sym, tick)` directly: `T.q(sym)` (the quote: live at the tick, or in a replay the app's price then with the day's open, high, low and volume counted to that moment), `T.si` (the session then), `T.hm` ("1:52 PM" or the replay's time), `T.bars5(sym)` (the trade date's 5-minute bars up to the moment), `T.td` (the trade date shown), `T.live`. `QP.series`, `QP.quote`, `QP.side`, `QP.usualPct` and `QP.book` read the same clock, so the head, the rail, the distances, the chart and the book always show one moment. In a replay the quote column says "Replay 9:41 AM" and the side column a "Replayed" row.
- **What the prototype adds around a kind** (board-only code in `src/Q-Peek.src.html`, never in a kind): which kind a selected row is (`PK.peekOf`), the panel's place beside the list (R1), the keys (Space, the arrows, Return, Esc, and the panel's own key caps C and O, R10), and the commands' actions (`PK.qpGo`): trading commands open the large order window (Add…, Reduce…, Close… through the review; Add Stop… as a GTC stop 2% beyond the bid or ask; Modify Stop… the working stop in the window's modify mode); Open Chain and Return on an option position open the chain at the held contract with its row's ask (a short) or bid under the cursor; Open as Charts makes a list of the selected symbols ("Selected positions", which can be undone like any new list, or reuses a list that already holds exactly them) and shows it on Charts. Rows selected together for kind 11 look selected (`pk-msel`) but only the current row and the row under the pointer show their hover buttons.

## 3. The kinds

Twelve boards, one per kind. Each shows, at the left, a slice of the list the row lives in (420 px wide: the columns that stay visible beside the panel, six to eight rows, the previewed row selected) and, at the right, the panel. Take every figure from the mock data (`KD`, see FORMAT.md): never invent a price. The ones below were read from it; section 3.3 lists where version 1 and KD differ.

### 3.1 Content (version 1, kept)
| # | Board | The row | Title | What it shows | Commands | Return opens |
|---|---|---|---|---|---|---|
| 1 | `Q-P-Position` | Portfolio, Positions: NVDA | NVDA · Position | Tabs Overview, Book, News, Details (all drawn; the tabs switch). Overview: chart with the average cost 176.20, the sell stop 172.00 x 600 and the alert above 190.00; facts: quote (bid x ask 184.35 x 184.36, sizes, day range 180.33 to 185.83 as a bar, volume 171.79M, 94% of usual) and position (quantity 600, average cost 176.20, market value 110,610.00, unrealized +4,890.00 (+4.63%), day P&L +3,295.00, share of net liquidation 44.5%), the order on it as a chip, and "If the stop fills at 172.00: -2,520.00 against cost". Book: the depth ladder from `KD.depth` and the last prints from `KD.prints`. News: headlines from `KD.news` with provider and time. Foot: "Closing cancels Sell stop 172.00 x 600." | Add…, Reduce…, Close…, Options, More (Modify Stop… when a stop on the position's exit side is working, otherwise Add Stop…; Alert…) (version 2.3: "Add Stop and Target…" opened a plain stop without a target; the order window has no one-click exit pair yet) | NVDA on Trade |
| 2 | `Q-P-OptionPos` | Portfolio, Positions: TSLA Dec 18 340 Put, short 2 | TSLA Dec 18 340 Put · Option position | Stage: the chart of the UNDERLYING (TSLA 346.77, -0.35%) with the strike 340.00, the breakeven 330.20 and the alert below 340.00. Facts: short 2, average 9.80, mark 8.95, unrealized +170.00 (+8.67%), day P&L −20.00, market value -1,790.00; 14 days left (expires Fri Dec 18); 2.0% out of the money (TSLA is 6.77 above the strike); delta -0.38, gamma 0.012, theta -0.29, vega 0.31 per contract, and for the position: delta +76 shares, time decay +58.00 a day. Foot: "If TSLA closes below 340.00 on Dec 18 you would be assigned 200 shares for 68,000.00." | Buy to Close…, Open Chain, Alert… | the option chain at this contract |
| 3 | `Q-P-Symbol` | sidebar list Mine: AMZN (not held) | AMZN · Stock | Tabs Overview, Book, News, Details. Chart; facts: quote, day range, volume against usual, the 52-week range as a bar, implied against historical volatility, the next dividend or "No dividend", shares available to short, the lists it is in. | Buy…, Sell…, Alert…, Options | AMZN on Trade |
| 4 | `Q-P-Order` | Portfolio, Orders: Buy 200 AMD limit 134.00 | AMD · Working order | Head sentence: "Buy 200 AMD, limit 134.00, good till cancelled, extended hours". State: Working at IBKR since today 10:05 AM, IB order id 4188, 0 of 200 filled. Stage: AMD's chart (141.12) with the limit line and its distance, "5.0% below last", and the average cost 129.40 (held 400). The trading-hours coverage bar, read-only, with the sentence "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET." and under it "IBKR keeps a working order in its trading hours: cancel it and place a new order to change them." (both from `design/docs/HOURS-SPEC.md` in ~/GitHub/keel, section 2; in this tree `docs/HOURS-SPEC.md`). A short history (placed, last change). | Modify…, Cancel Order…, Open on Trade | the Orders tab with this row selected |
| 5 | `Q-P-Fill` | Portfolio, Filled: Sold 50 AAPL @ 222.80, 12:48 PM | AAPL · Fill | Stage: AAPL's chart of the day with a marker at 12:48 PM and 222.80. Facts: sold 50 at 222.80, time, venue ARCA, regular session, commission 2.40, realized +412.60, the order it belongs to, and the source label "IB Gateway" with its note (today's fills come from IB Gateway; older ones from Keel's own record or an IB statement: `KD.SOURCES`). | Replay This Moment, Sell Again…, Show Order | the day replay on Trade at 12:48 PM |
| 6 | `Q-P-Cancelled` | Portfolio, Cancelled: Sell 100 NVDA limit 195.00 | NVDA · Cancelled order | "Sell 100 NVDA, limit 195.00, good till cancelled." Cancelled at 11:05 AM: "Cancelled by you in Keel". Stage: NVDA's chart of the day with the limit line drawn only while the order was working. Source label and note (IB reports cancelled orders for the current day only; Keel keeps its own record from then on). | Place Again… | the Cancelled tab with this row selected |
| 7 | `Q-P-Contract` | the option chain: one NVDA call near the money, expiry Dec 18 | NVDA Dec 18 185 Call · Option | Stage: the payoff at expiry for one contract bought at the ask (from `KD.payoff`), with the strike, the breakeven and today's price marked; a small switch Payoff | Price. Facts: bid x ask, last, implied volatility, delta, gamma, theta, vega, open interest, volume, days left, breakeven, cost of one contract. | Buy…, Sell…, Add to Strategy, Open Chain | the chain at this contract with the ticket |
| 8 | `Q-P-Notification` | the Notifications page: "Order rejected · Sell 50 AAPL stop 220.00" | Order rejected · Notification | The reading view: what happened (the `lead` text), what to do (the `todo` text), the facts, the time. Stage: AAPL's chart around the time with the rejected stop price and the last price then (218.40). Unread mark. | the notification's own button (its `goLabel`), Mark as Read | the notification's target |
| 9 | `Q-P-Day` | Portfolio, Filled, shown as a gallery of trade dates: Thu, Dec 3 | Thu, Dec 3 · Trading day | Stage: the account's P&L curve of that day with its fills as dots. Facts: day P&L, realized, commissions, number of fills, the fills as short lines, and the source label ("Recorded by Keel"). | Replay This Day | the day replay on Trade for that date |
| 10 | `Q-P-Index` | the index strip: SPX | SPX · Index | Chart; day range; the sentence "View only. Keel trades stocks, ETFs and their options; SPY follows this index." | Open SPY | SPY on Trade |
| 11 | `Q-P-Several` | Positions with NVDA, AAPL and MSFT selected | 3 positions | Stage: the three day lines rebased to percent, in three distinguishable line styles with a legend (not by colour alone, and not in the gain and loss colours). A small table (symbol, day %, day P&L, unrealized, share of net liquidation) and the sums: day P&L +537.17, unrealized +9,492.00, 92.9% of net liquidation. | Open as Charts | the selected symbols as a set on Charts (a new list "Selected positions", or the list that already holds exactly them) |
| 12 | `Q-P-Ticket` | Positions, NVDA, after pressing B: the order ticket is open at the right edge (drawn before the owner chose the large order window on 2026-12-21; the prototype has no kind 12: the panel stays beside the window instead) | NVDA · Ticket | The panel stays beside the ticket and carries the draft: entry 184.36, stop 176.50, target 196.00 as lines with handles; "= 100 shares, risk 786.00, reward 1,164.00, 1.5 R"; "Draft. Nothing is sent until you confirm in the review." The ticket itself is drawn at the right (Buy 100, Limit 184.36, Regular hours, DAY, estimated cost 18,436.00, button "Review Buy…"). | Review Buy… (in the ticket), Discard Draft | n/a |

(Changed from version 1: kind 1 and 3 gain the Details tab; kind 1's "day range" is shown as "Regular range"; kind 11's 93.0% is 92.9% in KD.)

### 3.2 What each kind's panel carries (version 2)
| # | Answer line (value · word · pill) | Kind sentence (`qp-say`) | Tabs (range control) | Levels on the rail (top to bottom by price) | Markers |
|---|---|---|---|---|---|
| 1 | **+4,890.00** · unrealized · `up` +4.63% | Held 600 @ 176.20 · 44.5% of net liquidation | Overview · Book · News · Details (range on Overview) | Alert above 190.00 (warn, bell; "3.1% above") · Last 184.35 ("Regular · 1:52 PM") · Average cost 176.20 (avg; "4.4% below") · Sell stop × 600 172.00 (down; "6.7% below · held at IB"; l3 "−2,520.00 against cost") | none |
| 2 | **+170.00** · unrealized · `up` +8.67% | Short 2 @ 9.80 · mark 8.95 · 14 days left | Overview · Details (Details: the Greeks per contract and for the position, expiry, the assignment consequence; range on Overview). Right column: TSLA's quote, named "TSLA" (the stage is TSLA's chart). | Last 346.77 ("TSLA · Regular · 1:52 PM") · Strike 340.00 (plain; "2.0% below") · Alert below 340.00 (warn, bell; "same price as the strike") — two entries, and the two lines alternate their dashes (`qx-pair`) · Breakeven 330.20 (avg; "4.8% below"; l3 "loss below it at expiry") | none |
| 3 | **217.61** · `up` ▲ +4.41 as the word · `up` +2.07% | Not held · in Mine, Macro | Overview · Book · News · Details. Right column: bid × ask, session, volume (not the last again). | Last 217.61 · Previous close 213.20 (plain) · 52-week high 220.99 (plain) — no alert on AMZN in KD | none |
| 4 | **Buy 200 @ 134.00** · limit · `accent` Working | Good till cancelled · Extended hours · 0 of 200 filled | Overview · Details (Details: the sentence, notional, position after a fill, the coverage bar with its two sentences; range on Overview) | Last 141.12 · Buy limit × 200 134.00 (up; "5.0% below · working"; l3 "closest 3.58 above") · Average cost 129.40 (avg; "8.3% below · held 400") | Placed 10:05 AM (plain) · Closest 11:35 AM (the moment the price came nearest the limit) |
| 5 | **Sold 50 @ 222.80** · 12:48 PM · no pill (with the realized pill the line is 407 px, over the budget of W.5) | Realized +412.60 · ARCA · commission 2.40 | Overview · Details (Overview facts: Time, Realized, Venue, Commission, Session with its hours as a tooltip, Source as a plain chip with KD's note as its tooltip. Details: the fill (side, quantity, price, time, proceeds, net of commission, venue, session) and the position before and after it; not the order: KD has no order reference, 3.3; range on Overview). Foot: the position after the sale ("This sale left 300 AAPL held, average cost 214.50."); the source and its note are on Details. Built as `Q-P-Proof2`. | Sold × 50 222.80 (down; "0.7% above · ARCA") · Last 221.26 · Average cost 214.50 (avg; "3.1% below · held 300") | Sold 12:48 PM (down: a sale); `dayLabel` "Sold today" |
| 6 | **Sell 100 @ 195.00** · limit · pill Cancelled | Cancelled by you in Keel · 11:05 AM · IB Gateway | Overview · Details (range on Overview) | Last 184.35 · Sell limit × 100 195.00 (down; span to 11:05 AM, then dotted; "5.8% above · cancelled") | Cancelled 11:05 AM (plain) |
| 7 | **6.83** · ask · `accent` 683.00 a contract | Breakeven 191.83 at expiry · Δ 0.51 · 14 days left | Overview · Details; the control at the right is Payoff · Price (`QP.tabs(…, { seg, segKey: 'view' })`) instead of the range; Price shows 1D | Payoff: Zero 0.00 (plain), Max loss −683.00 (down); vertical lines (`vlines`) Strike 185, Breakeven 191.83, Today 184.35. Price: Last · Strike 185.00 · Breakeven 191.83 | none |
| 8 | **Order rejected** · (no word) · `accent` Unread | Sell 50 AAPL stop 220.00 · 9:35 AM · IBKR error 201 | Overview · Details (Details: the `lead`, the `todo`, the facts list; range on Overview) | Rejected stop 220.00 (down; "never went live") · Last 221.26 (now) | Rejected 9:35 AM at 218.40 (warn) |
| 9 | **−972.28** · day P&L · pill 4 fills | Thu, Dec 3 · Recorded by Keel | Overview · Details (Details: the fills as a small table; no range control: the picture is one trade date) | Zero 0.00 (plain) · Day P&L −972.28 (down; KD's day P&L at the 4:00 PM close) · At 8:00 PM −549.38 (plain; the curve's end, version 2.2: KD's curve runs on after the close, W.4) | the 4 fills (up for a buy, down for a sale) on the curve |
| 10 | **6,151.40** · `up` ▲ +68.13 · `up` +1.12% | View only · SPY follows this index | Overview only: no tab row of tabs, the range control alone | Last 6,151.40 · Prev. close 6,083.27 (plain; "Previous close 6,083.27" is over the rail's line-1 limit, version 2.2) | none |
| 11 | **+2,113.60** · day P&L · pill 92.9% of net liq. (KD's day P&L since the data correction; "day P&L of 3 positions" made the line 371 px, over the budget) | 3 positions · unrealized +9,492.00 · value 231,174.00 | Overview only (range control alone; 1D and 5D are the meaningful ones). Under the stage a table: Symbol (with the line's swatch), Day, Day P&L, Unrealized, Net liq. With more than three rows selected the chart keeps three lines, the table scrolls (its header says "Symbol · 2 more ↓", the last row fades) and the foot names the three drawn | one entry per line as its legend: NVDA +3.34% (swatch qp-ln1) · MSFT +0.81% (qp-ln2) · Prev. close 0.00% ("each line's 0%", the baseline, `qx-zero`) · AAPL −2.14% (qp-ln3), at each line's end | none |
| 12 | **Buy 100 @ 184.36** · draft · pill 1.48 R (the ticket's own reward to risk, two decimals) | Risk 786.00 · reward 1,164.00 · nothing is sent until the review | no tabs (range control alone) | Target 196.00 (up; "6.3% above · reward 1,164.00") · Last 184.35 · Entry 184.36 (up; "Buy limit · draft") · Stop 176.50 (down; "4.3% below · risk 786.00"); the handles are `qx-` | none |

All kinds: body 336 (panel 582) unless the designer reports why not; the facts of Overview are the six most useful of version 1's list, the rest go to Details.

### 3.3 Where version 1 and KD differ
- Kind 1: "day range 180.33 to 185.83" is the **regular session's** high and low (`KD.quote` high / low = `dayStats`), while the 1D chart shows the whole trade date from 8:00 PM, whose low is 177.50. Shown as "Regular range" with a tooltip; Details adds "Since 8:00 PM 177.50 – 185.83" (from the 5-minute bars).
- Kind 1: day P&L +3,295.00 is what KD gives since the data correction of 2026-12-21: 500 shares carried in × 5.96 (184.35 − 178.39) plus the 100 bought today × 3.15 (184.35 − 181.20). It was +750.49 before.
- Kind 11: the share of net liquidation of NVDA, AAPL and MSFT is 92.9% in `KD.totals` (44.45 + 26.67 + 21.78); version 1 wrote 93.0%.
- Kind 5: `KD.FILLS` carries no reference to the order a fill belongs to (no order id), so "the order it belongs to" cannot be drawn from KD. IB's execution report does carry the order id, so the command Show Order stays (it names no id). The position's size before the fill is computed (now + 50 = 350).
- Kind 6: `KD.CANCELLED` carries no time when the order was placed, so the limit line's start is unknown: draw it from the start of the series (or the trade date) to 11:05 AM and say so.
- Kind 4: KD has no modification history of an order ("last change"); only `placed`.

## 4. Rules of behaviour

- **R1. The panel takes its own column.** While the panel is at its home (the right edge of the content pane, under the tabs), the list beside it lays out in the width that is left: nothing is ever under the panel. A table keeps its most important columns and drops the others (the panel shows those figures anyway); a gallery wraps its tiles into fewer columns; the buttons that appear on a pointed-at position row (Add…, Reduce…, Close…, Options) sit at the right edge of the visible table. With the order window open as well, the table keeps at least Symbol, the order chip, Qty, Last and Unrealized.
- **R2. Free floating is the user's choice.** Dragging the panel by its title bar lets it float over anything; double-clicking the title bar sends it home.
- **R3. Walking.** Up and Down (Left and Right too in a gallery) move the selection and the panel follows; with the mouse, click another row beside the panel (the panel has no pager: the owner removed it on 2026-12-21 as slower than both). The selected row or tile is always visible.
- **R4. Previewing is not opening.** On the Trade page, walking the list with the panel open previews only: the page behind keeps its symbol. Return opens what is previewed and closes the panel. The market strip (SPX, NDX, RUT, VIX) does the same while the panel is open: a click previews the index; with the panel closed a click opens it on Trade, as it always did (version 2.3 restored this; a double-click always opens).
- **R5. Every way in.** Space; the eye in the toolbar; View › Quick Look (Cmd-Y); and "Quick Look" in the right-click menu of every row and tile. No preview button appears on hover, and watchlist rows carry no buttons at all (the owner's decision).
- **R6. Each row previews itself.** An order that was cancelled or replaced previews that order, never another stock.
- **R7. The gallery keeps the tabs.** In Gallery view the Portfolio page still shows Positions, Orders, Filled and Cancelled. A position tile shows all of its working orders.
- **R8. Space elsewhere.** While the chart or the day timeline has the focus ring, Space plays or pauses the replay; the eye and Cmd-Y still preview.
- **R9. Nothing moves when you look around.** A kind's panel has one height on all of its tabs; a tab with more scrolls inside the body. The range control keeps its place (hidden) on tabs without the chart. The commands and the foot stay put on every tab. Clicking a tab or a range changes nothing's size or position.
- **R10. Commands.** With the panel open, a key cap it shows is a key: C and O run the command that carries them (B and S are the app's Buy and Sell). Esc first closes More's menu, then the panel. The kind's commands, named exactly as elsewhere in the app, the most likely first, as capsules with their key cap; more than fit go behind More on the right edge. A command that opens something where more must be entered ends with an ellipsis (Add…, Close…, Modify…); one that only opens a view does not (Options, Open Chain). NOTHING in the panel sends an order: a trading command opens the order window (the large window the owner chose on 2026-12-21; never a drawer). The slice's hover buttons carry the same names. Key caps only where the app has the key (KG's menus: B Buy, S Sell; C and O for Close and Options from `docs/concepts/peek.md`); a command without a key shows none.
- **R11. The rail.** Every level on the chart has its entry on the rail: its name, its price, its distance from the last price, and at most one line of consequence. No label sits on the plot; entries never overlap (pitch at least 30 px; the built minimum is 36).
- **R12. A label says what its figure covers.** Where a figure and the picture could seem to disagree, the label says why ("Regular range" beside a 1D chart of the whole trade date; "94% of a usual day" for volume since 8:00 PM against a whole usual day).

**A headline opens in the preview** (the owner, 2026-12-30). In the tab News a click on a headline opens its text in the place of the list; no window opens and the preview keeps its size.
- Above the text a button Back. Back or Esc returns to the list; a second Esc closes the preview. The tab News, clicked while a text is open, returns to the list too.
- While a text is open, Up and Down open the headline above or below; at the ends they do nothing. Otherwise they walk the rows as ever.
- The text belongs to the row it was opened on: with another row, or after the preview was closed, the list stands there again.
- A headline that was read is muted. What is read is the same on Trade and in the preview.
- Under the title: provider, time, symbols. When IBKR gives no text, one sentence stands in its place.

## 5. Fixed rules of the project

- Stocks, ETFs and their listed options only. Nothing about futures, forex, crypto, bonds or funds. The indexes SPX, NDX, RUT and VIX are read-only context.
- Every fact must be something IB Gateway's API provides or Keel computes or stores itself: quotes, depth, prints, bars, option computations (implied volatility, the Greeks), open interest, 52-week range, dividends, shortable shares, news headlines, orders, executions with commission, account values. No analyst ratings, no beta, no fundamentals pages. An earnings date only as the data gives it, marked "est.".
- Trading hours and their sentences come only from `docs/HOURS-SPEC.md` (in the repository: `design/docs/HOURS-SPEC.md`) through the mock data (`KD.HOURS`, `KD.TRADING_HOURS`, `KD.sessionInfo`, `KD.hoursStatus`, `KD.coverage`). Never assume that 9:30 to 16:00 is the only session, and never type a session's name or hours into a board.
- The owner's decisions: no always-on connection indicator (a banner only when the connection is lost); PAPER and the account U•••4821 stay visible; the Lock button sits next to the bell; no Settings button in the toolbar and no light/dark switch there (the boards' "Appearance" control sits in the board's margin, outside the app); watchlist rows have no hover buttons (right-click menu); position rows reveal Add…, Reduce…, Close…, Options on hover; the tabs are named "Filled" and "Orders"; orders are confirmed only through the review sheet with its 0.6 s arming delay.
- Gains green and losses red, always with a sign or arrow; a rising VIX is red. Green and red also for Buy and Sell, never as the only sign. Numbers tabular and aligned. Nothing that advises ("you should") and nothing that rewards or encourages trading.
- No real company logos, no emoji characters, no image files. Text in the mockups is English. Text contrast at least 4.5 : 1 in both appearances; no text under 11 px.
- Apple's macOS 27 look (`design/docs/LIQUID-GLASS-RULES.md`) through the glass kit (`kit/GLASS-KIT.md`): its classes and colour variables, plus the `--qp-` variables of section 2; never literal colours in a kind's board.
