# Keel Liquid Glass kit: how to build a board with it

Files: `kit/keel-glass.css` (classes, all under `.keel`), `kit/keel-glass.js` (global `KG`: menu bar, shortcuts, Settings, phrase book), `kit/keel-ui.js` (`KU`: placing, dragging, Esc), `kit/keel-data.js` (`KD`: the sample market), `kit/keel-chart.js` (`KC`: chart geometry), `kit/keel-icons.html` (the icon sprite). A board file is the file frame of `src/G-Kit.src.html`: a `<style>` holding `/* @@KIT-CSS@@ */`, then `body { margin: 0; }` and the board's own prefixed rules; `<!-- @@KIT-ICONS@@ -->` first inside the root; `/* @@KIT-JS@@ */` first in the script. Build: `src/<Name>.src.html` → `node tools/kbuild.js <Name>`; look: `node tools/kshot.js <Name> --do '[["shot","x.png"]]'`. The reference board `src/G-Kit.src.html` shows every class working (Simulate menu: ⌥1 window, ⌥2 scrolled, ⌥3 overlays, ⌥4 gallery). Contract: `kit/GLASS-KIT-SPEC.md`; numbers: `docs/MACOS27-MEASURED.md`; rules: `docs/LIQUID-GLASS-RULES.md`. `(+)` below marks a class added after the contract was written.

## 1. The layer model
1. CONTENT is opaque and calm: window background, tables, lists, the chart, forms, cards. Every number a trader reads lives here.
2. CONTROLS AND NAVIGATION are Liquid Glass above it: toolbar groups, the sidebar, the inspector, menus, popovers, alerts.
3. Glass never sits on glass, and content never gets a glass background. Sheets and the Settings window are opaque.
4. The toolbar has no background: its groups float, and a scrolling pane puts an opaque band (`tb-edge` or a sticky table header) under it.
5. Colour means something: one tinted action per toolbar; green and red only for Buy / Sell and rising / falling, always with a second cue.

## 2. Board anatomy
```
0 ┌─ .mbar  24 high: menu titles (13 px, app name semibold) … clock ────────────────────────────────── 1440 ┐
24├─ .win   1440 × 876, radius 16.5, a flex row ─────────────────────────────────────────────────────────┤
  │ .lg-side (220; top 52 = toolbar zone)│ .pane (flex 1; content starts at y 52) │ .lg-insp (270)        │
  │  ● ● ●  14 px at x 19 42 65, y 19    │ .tb floats over all three: 52 high; groups 36 high, 8 apart, the last ends 8 from the edge │
  │  search 28, side-h 28, side-row 32   │ rows 24, table header 28, sticky pocket 80 = 52 + 28; rows and boxes inset 10              │
900└──────────────────────────────────────┴────────────────────────────────────────┴───────────────────────┘
z: lock 20 (inside .win) < scrim with sheet or alert 50 < win aux (Settings) 55 < pop 60 < menu-back 70 < mbar 75 < menu 80 < tip 90 (root children, after .win)
```
The frame every board starts from. Overlays are root children after the window, so they never dim or clip with it.
```html
<!-- FRAME -->
<div class="keel {{themeClass}}" data-root="1" onMouseDown="{{rootDown}}" style="width: 1440px; height: 900px">
<!-- @@KIT-ICONS@@ -->
  <!-- the menu bar: R1 -->
  <div class="win">
    <div class="lg lg-side"><label class="field search" style="margin: 9px 10px 0; flex: none"><svg class="ic"><use href="#k-search"/></svg><input aria-label="Filter" placeholder="Filter"></label>
      <div class="scroll-y" tabIndex="-1" style="flex: 1; min-height: 0"><div class="side-h">Mine</div><div class="side-row cur"><span class="grow ell">NVDA</span><span class="num up">+3.34%</span></div><div class="side-row"><svg class="side-ic"><use href="#k-list"/></svg><span class="grow ell">All</span><span class="muted">12</span></div></div></div>
    <div class="pane"><!-- content; a scrolling table: R9 --></div>
    <div class="lg lg-insp"><div class="gbox-t">Order Ticket</div><div class="gbox"><div class="form-row"><span class="form-label">Symbol</span><span class="t-body em">NVDA</span></div></div></div>
    <div class="tb">
      <div class="tb-lead"><div class="tb-group"><button class="tb-btn" aria-label="Sidebar"><svg class="ic"><use href="#k-sidebar"/></svg></button></div></div><div class="tb-title">Trade<div class="tb-sub">NVDA · NVIDIA Corp</div></div>
      <div class="tb-space"></div><!-- the tabs-role control: R10 --><div class="tb-space"></div>
      <div class="tb-status">U•••4821 <span class="tag warn">PAPER</span></div><!-- then more groups, the one tinted action, and the search field last -->
    </div>
    <div class="win-ctl"><i></i><i></i><i></i></div><!-- the lock cover (R8) goes here, inside the window -->
  </div>
  <!-- overlays, root children after the window: menus (R1, R2), popover (R3), sheet (R4), alert (R5), Settings (R7) -->
</div>
```
```js
// FRAME
const START = { page: 'trade', theme: 'auto', glass: 'default', reduced: false, contrast: false, borders: false, inactive: false, motionOff: false, connected: true, open: null, sub: null, mx: 0, ctx: null, pop: null, alert: null, modal: null, note: null };
class Component extends DCLogic {
  state = Object.assign({}, START);
  componentDidMount() { this.onKey = (e) => this.key(e); document.addEventListener('keydown', this.onKey); } componentWillUnmount() { document.removeEventListener('keydown', this.onKey); } // the board's one keydown listener
  flags() { const st = this.state; return { page: st.page, sym: 'NVDA', connected: st.connected, sidebar: true, inspector: true, strip: true, theme: st.theme, light: false, glass: st.glass, reduced: st.reduced, contrast: st.contrast, borders: st.borders, inactive: st.inactive, motionOff: st.motionOff, udSwap: false, hollow: true, hasPosition: true, hasOrders: true, locked: st.modal === 'lock' }; }
  key(e) {
    const st = this.state, esc = [[st.open, () => this.setState({ open: null, sub: null })], [st.ctx, () => this.setState({ ctx: null })], [st.pop, () => this.setState({ pop: null })], [st.alert, () => this.answer('cancel')], [st.modal && st.modal !== 'lock', () => this.setState({ modal: null })]];
    if (e.key === 'Escape') { if (KU.esc(esc)) e.preventDefault(); return; } // Esc backs out one level, innermost first
    if (e.key === 'Enter' && st.alert) { e.preventDefault(); return this.answer('default'); }
    if (st.alert || st.modal === 'lock') return;                  // an open alert and a locked app take no shortcut
    const id = KG.match(e, this.model());                         // the shortcut a menu shows is the shortcut that works
    if (!id || /^(cut|copy|paste|selectAll)$/.test(id)) return;   // text fields keep their own keys
    e.preventDefault(); this.cmd(id);
  }
  // members of the recipes you use go here
  renderVals() { // themeClass comes from the same flags as the menus; add ctxVals() R2, popVals() R3, alertVals() R5 … for the recipes you use
    const rootDown = (e) => { if (this.state.pop && !e.target.closest('.pop, [data-pop]')) this.setState({ pop: null }); };
    return Object.assign({ themeClass: KG.rootClass(this.flags()), rootDown }, this.menuVals());
  }
}
```

## 3. Root element and theme classes
`<div class="keel …" style="width:1440px;height:900px">` is the screen. Dark is the default. Classes on it (take them from `KG.rootClass(flags)`):
`light` · `g-clear` / `g-tinted` (the two ends of the macOS 27 Liquid Glass slider) · `g-reduced` (Reduce Transparency: opaque glass) · `g-contrast` (Increase Contrast: borders, stronger text) · `g-borders` (Show Borders) · `inactive` (not key: on the root, or on one `.win` while a second window is key) · `ud-swap` (red up, green down: also Buy and Sell) · `motion-off` (Reduce Motion).
Colours are variables, never literals: `--bg --panel --sunk --line --text --muted --faint` (content), `--up --down --warn` with `-soft` and `-ink` forms, `--accent` (content marks, links), `--tint` / `--on-tint` (what the system draws in its accent: selection, default button, switch), `--ink --ink2` (text on glass).

## 4. Classes
### 4.1 Glass surfaces
- `lg` + one shape — the glass surface: `lg-cap` capsule, `lg-float` a floating panel (radius 12), `lg-chip` a small read-out. `<div class="lg lg-cap" style="height:36px">…</div>`
- `lg-side`, `lg-insp` — the edge-to-edge sidebar (220) and inspector (270); top 52 is the toolbar zone. `<div class="lg lg-side">…</div>`
- `lg-int` — the surface reacts to the pointer; forced states `hov`, `act`, disabled `off`. `<div class="lg lg-cap lg-int">Replay</div>`
- `lg-tint`, `lg-tint-up`, `lg-tint-down` — tinted glass: the one primary action; Buy / Sell when they float. `<div class="tb-group lg-tint"><button class="tb-btn txt pri">New Order</button></div>`. `lg-menu`, `lg-pop`, `lg-alert` are implied by `menu`, `pop`, `alert`: never write them.
### 4.2 Toolbar
- `tb` — the 52-high bar, no background; `tb-lead` spans the sidebar and holds its toggle; `tb-space` a flexible gap; `tb-gap` a fixed 8.
- `tb-group` — one glass capsule, 36 high. Symbol buttons that belong together share one; a text button gets its own. `<div class="tb-group"><button class="tb-btn"><svg class="ic"><use href="#k-bell"/></svg></button></div>`
- `tb-btn` — a button inside a group: icon by default, `txt` a text button, `pri` inside `lg-tint`, `on` toggled; `hov`, `act` forced. `tb-badge` the system badge: `<span class="tb-badge">3</span>` inside the button.
- **Every Keel toolbar carries the bell and a Lock button in one trailing group, in that order, and no Settings button:** `<div class="tb-group"><button class="tb-btn" aria-label="Notifications"><svg class="ic"><use href="#k-bell"/></svg><span class="tb-badge">3</span></button><button class="tb-btn" aria-label="Lock Keel"><svg class="ic"><use href="#k-lock"/></svg></button></div>`. The Lock button runs the command `lock`, the same as Keel › Lock Keel (⌘L). It is the owner's decision of 2026-12-05. Settings opens from Keel › Settings… (⌘,) only: that follows Apple and still needs the owner's word.
- `tb-title`, `tb-sub` — title and subtitle on the bare window. `tb-status` — bare status text, no glass: the account and PAPER / LIVE, which are always visible. **Never an always-on connection label** (no "IB Gateway", no "Connected", no green dot: the owner's decision of 2026-12-05); a lost connection shows as the banner, as "Frozen" marks and under the bell, and the status text may then read "Not connected".
- `tb-search` — the search field, always the last item: `<label class="tb-search"><svg class="ic"><use href="#k-search"/></svg><input placeholder="Search"></label>`
- `tb-edge` — the opaque band under the toolbar of a scrolling pane; `on` adds its edge line while scrolled; `th` makes it 80 high. `<div class="tb-edge on"></div>` as the pane's first child. Not needed with `tbl-head stick`.
### 4.3 Navigation and choice
- `tabs` > `tab` / `tab on` — peer views: a capsule with equal cells and a grey pill (glass inside `tb`); `tabs sm` on content. Recipe R10.
- `seg` > `seg-i` / `seg-i on` — choose a value: the selected segment is filled with the tint; sizes `sm`, `mini`; `off`. Inside `tb` it turns into a glass capsule with dividers and a bold selected label (no tint). `<div class="seg"><div class="seg-i on">Buy</div><div class="seg-i">Sell</div></div>`
- `tabview` > `tabview-tabs` > `tabs sm`, then the content — a content area with its switcher on the top edge.
### 4.4 Controls (content layer, sheets, popovers, inspector, sidebar: never glass)
- `btn` — push button. Sizes `mini`, `sm`, default, `lgc` (large capsule), `xl`. Roles `pri` (default, answers Return), `up` / `down` (Buy / Sell), `danger`, `plain`, `icon`, `help`. States `hov`, `act`, `foc`, `off`. `<button class="btn pri">Send</button>`
- `popup` — shows a value, double chevron (`plain` = the borderless form-row look; `sm`, `mini`, `off`); `pull` — shows a title, one chevron. `<span class="popup plain">Limit</span>`
- `field` — text field, on an `<input>` or on a wrapper; `num` right-aligned digits, `sm`, `search` (capsule with a glyph), `err`, `foc`, `off`; `stepper` > two `stepper-b`; `field-label`, `field-err`. `<label class="field num" style="width:84px"><input value="100"><span class="stepper"><i class="stepper-b"></i><i class="stepper-b"></i></span></label>`
- `sw`, `chk` (`mix`), `radio` — each with `on`, `foc`, `off`. `<span class="sw on"></span>`
- `slider` — `<div class="slider"><i class="slider-fill" style="width:38%"></i><i class="slider-knob" style="left:38%"></i></div>`; `lvl` (`warn`, `crit`), `prog` — level and progress bars: `<div class="lvl warn"><i style="width:74%"></i></div>`; `spin` a spinner; `disc` / `disc open` a disclosure chevron.
- `chip` (`on`, `hov`, `off`) a filter chip; `badge` (`red`, `dot`) a count; `dot` (`up down warn off`, `ok err` (+)) a status dot; `kbd` a key cap; `tag` (`warn info ok err up down`) a small label. `<span class="tag warn">PAPER</span>`
### 4.5 Lists and tables
- `side-h` a sidebar section header; `side-row` a row (32) with `side-ic` its icon; `cur` = selected (grey, the normal look), `on` = selected and focused (tint), `hov`, `ctx`. `<div class="side-row cur"><svg class="side-ic"><use href="#k-list"/></svg><span class="grow ell">All</span><span class="muted">12</span></div>`; `row` — a list row on content (24, rounded, inset 10); it highlights under the pointer; `on`, `cur`, `hov`, `ctx`.
- `tbl` — a table; `style="--cols: 90px 1fr 80px"` is the column template of the header and every row (equal columns without it). `tbl-head` > `th` (`num`, `sort`, `asc`, `desc`); `tbl-body` > `tr` (`on`, `cur`, `hov`, `ctx`); `tbl alt` stripes; `tbl hover` (+) rows highlight under the pointer; `tbl-head stick` (+) see R9.
  `<div class="tbl alt" style="--cols:1fr 90px"><div class="tbl-head"><div class="th sort asc">Symbol</div><div class="th num">Last</div></div><div class="tbl-body" style="padding-top:5px"><div class="tr"><span>NVDA</span><span class="num">184.35</span></div></div></div>`
- Cell and text utilities: `num` (tabular, right), `up`, `down`, `muted`, `faint`, `ell` (one line, ellipsis), `sel-text` (selectable), `grow` (flex 1), `link`, `mono`.
- `scroll-y` — a vertical scroller (give it `tabIndex="-1"`); `sc` (+) adds a soft top edge; inside `lg-side` the soft edge is always there.
- `card` (opaque panel), `well` (sunk area), `gbox` + `gbox-t` (grouped box of a form and its title), `hair-t -b -l -r` (hairlines), `split-div` (`h`) a pane divider to drag, `empty` (an empty state: title, one line, one button).
### 4.6 Menus and transient surfaces
- `menu` (`ck` reserves the check column) > `mi` (`on`, `off`, `chk`, `sub`, `danger`), `mi-k` (shortcut; menu-bar menus only), `mi-ic`, `mi-sep`, `mi-head`; `menu-back` the click-catcher under an open menu. R1, R2.
- `pop` + `pop-arrow` (`up down left right`) — a popover. R3. `tip` — a tooltip: `<div class="tip" style="left:300px;top:200px">Crosshair</div>`
- `scrim` > `sheet` > `sheet-title`, `sheet-body`, `sheet-foot` — an opaque sheet over its dimmed window. R4. `alert` > `alert-icon` (+), `alert-title`, `alert-msg`, `alert-opt`, `alert-btns` — R5. `banner` (`warn err info`), `note` (`warn err`) — R6.
- `win aux setwin` > `win-ctl`, `setwin-title` (+), `setwin-bar` (+) > `setwin-tab` (`on`), then `form` > `gbox` > `form-row` > `form-label` (`form-help` inside), `form-ctl` — R7.
- `lock` > `lock-clock` (`lock-ampm` (+)), `lock-auth` (`bad`), `lock-wait` (+), `pin` > `pin-dot` (`on`) — building blocks only. R8.
### 4.7 Text styles (size / line height; add `em` for the emphasised weight)
`t-large` 26/32 · `t-title1` 22/26 · `t-title2` 17/22 · `t-title3` 15/20 · `t-head` 13/16 bold · `t-body` 13/16 · `t-callout` 12/15 · `t-sub` 11/14 · `t-foot` 10/13 · `mono`. `<div class="t-title3 em">Buy 100 NVDA at 184.30</div>`. Never set letter-spacing: the system font tracks itself.
### 4.8 Icons
`<svg class="ic"><use href="#k-NAME"/></svg>`: 16 px, `ic s` 13, `ic l` 20; colour = the text colour. 87 symbols; the gallery (⌥4) shows all of them with their names (sidebar, inspector, search, bell, lock, gear, plus, xmark, check, chevron-*, candles, chart-line, list, filter, warning, error, info, wifi-off, undo, options, layers …). Menus carry no icons.

## 5. Recipes (a template block, class members for the frame of section 2, one `…Vals()` to add to `renderVals`; state slots are in `START`)
**R1. The menu bar, with `KG.menus` and `KG.match`.** A menu and its submenu sit in one flex row, so neither needs a measured width. For arrow keys inside an open menu copy `menuKey` from `src/G-Kit.src.html`.
```html
<!-- R1 menu bar: first child of the root -->
<div class="mbar"><sc-for list="{{mbar}}" as="m" hint-placeholder-count="8"><div class="{{m.cls}}" data-k="mb-{{m.id}}" onMouseDown="{{m.press}}" onMouseEnter="{{m.enter}}">{{m.title}}</div></sc-for><div class="mbar-clock">{{clock}}</div></div>
```
```html
<!-- R1 menus: root children after the window -->
<sc-if value="{{anyMenu}}" hint-placeholder-val="{{ false }}"><div class="menu-back" onMouseDown="{{closeMenus}}"></div></sc-if>
<sc-if value="{{menu.on}}" hint-placeholder-val="{{ false }}">
  <div style="{{menu.style}}">
    <div class="{{menu.cls}}" data-k="menu" style="position: relative"><sc-for list="{{menu.rows}}" as="it" hint-placeholder-count="10">
      <sc-if value="{{it.sep}}" hint-placeholder-val="{{ false }}"><div class="mi-sep"></div></sc-if><sc-if value="{{it.head}}" hint-placeholder-val="{{ false }}"><div class="mi-head">{{it.label}}</div></sc-if><sc-if value="{{it.item}}" hint-placeholder-val="{{ true }}"><div class="{{it.cls}}" data-k="mi-{{it.id}}" onClick="{{it.run}}" onMouseEnter="{{it.enter}}">{{it.label}}<sc-if value="{{it.hasKey}}" hint-placeholder-val="{{ false }}"><span class="mi-k">{{it.key}}</span></sc-if></div></sc-if>
    </sc-for></div>
    <sc-if value="{{menu.sub.on}}" hint-placeholder-val="{{ false }}"><div class="{{menu.sub.cls}}" data-k="submenu" style="{{menu.sub.style}}"><sc-for list="{{menu.sub.rows}}" as="it" hint-placeholder-count="4">
      <sc-if value="{{it.sep}}" hint-placeholder-val="{{ false }}"><div class="mi-sep"></div></sc-if><sc-if value="{{it.item}}" hint-placeholder-val="{{ true }}"><div class="{{it.cls}}" data-k="mi-{{it.id}}" onClick="{{it.run}}">{{it.label}}<sc-if value="{{it.hasKey}}" hint-placeholder-val="{{ false }}"><span class="mi-k">{{it.key}}</span></sc-if></div></sc-if>
    </sc-for></div></sc-if>
  </div>
</sc-if>
```
```js
// R1 members
model() { // KG's menus plus this board's own items (extra). Dim every command the board has no surface for, so that no item is dead
  const st = this.state, HAVE = /^(portfolio|trade|charts|appearance|themeAuto|themeLight|themeDark|switchTheme|gClear|gDefault|gTinted|reduced|contrast|borders|motion|inactive|connection|reset|myPanel)$/;
  const dim = (i) => Object.assign({}, i, i.sub ? { sub: i.sub.map(dim) } : null, !i.id || i.sys || HAVE.test(i.id) ? null : { off: true });
  const extra = { View: [{ id: 'myPanel', label: 'My Panel', key: '⌥⌘P', chk: !!st.myPanel, after: 'inspector' }] }; // an extra separator or head needs an id too
  return KG.menus(this.flags(), extra).map((m) => Object.assign({}, m, { items: m.items.map(dim) }));
}
cmd(id) { // every command id this board acts on; menus and shortcuts both end here
  const st = this.state, set = (p) => this.setState(Object.assign({ open: null, sub: null }, p)), T = { themeAuto: 'auto', themeLight: 'light', themeDark: 'dark' }, G = { gClear: 'clear', gDefault: 'default', gTinted: 'tinted' };
  if (T[id]) return set({ theme: T[id] });
  if (G[id]) return set({ glass: G[id] });
  switch (id) {
    case 'portfolio': case 'trade': case 'charts': return set({ page: id });
    case 'switchTheme': return set({ theme: KG.rootClass(this.flags()).split(' ')[0] === 'light' ? 'dark' : 'light' });
    case 'reduced': case 'contrast': case 'borders': case 'inactive': case 'myPanel': return set({ [id]: !st[id] });
    case 'motion': return set({ motionOff: !st.motionOff }); case 'connection': return set({ connected: !st.connected });
    case 'reset': return this.setState(Object.assign({}, START)); default: return set({});
  }
}
menuVals() {
  const st = this.state, model = this.model(), shut = { open: null, sub: null }, NONE = { on: false, rows: [] };
  const openAt = (id, e) => ({ open: id, sub: null, mx: KU.box(e.currentTarget, e.currentTarget.closest('[data-root]')).x });
  const rows = (items, top) => items.map((it) => (it.sep ? { sep: true } : it.head ? { head: true, label: it.head } : { item: true, id: it.id, label: it.label, key: KG.keys(it).join(''), hasKey: !!it.key,
    cls: KU.cx('mi', it.chk && 'chk', it.off && !it.sys && 'off', it.sub && 'sub', it.danger && 'danger', it.sub && it.id === st.sub && 'on'), // a system command (sys) is drawn enabled and does nothing
    run: () => (it.sub ? this.setState({ sub: it.id }) : it.sys ? this.setState(shut) : this.cmd(it.id)), enter: () => { const want = it.sub ? it.id : null; if (top && this.state.sub !== want) this.setState({ sub: want }); } }));
  const cls = (items) => KU.cx('menu', items.some((i) => i.chk !== undefined) && 'ck'), y = (items, n) => items.slice(0, n).reduce((v, i) => v + (i.sep ? 11 : i.head ? 20 : 24), 0); // items 24, separators 11, headers 20
  const open = model.find((m) => m.id === st.open), si = open ? open.items.findIndex((i) => i.sub && i.id === st.sub) : -1, sub = si >= 0 ? open.items[si].sub : null;
  return { clock: KD.NOW.label.replace(',', '') + ' ' + KD.NOW.time, anyMenu: !!open, closeMenus: () => this.setState(shut),
    mbar: model.map((m) => ({ id: m.id, title: m.title, cls: KU.cx('mbar-i', st.open === m.id && 'on', st.modal === 'lock' && !/^(keel|simulate)$/.test(m.id) && 'off'), press: (e) => { e.preventDefault(); this.setState(st.open === m.id ? shut : openAt(m.id, e)); }, enter: (e) => { if (this.state.open && this.state.open !== m.id) this.setState(openAt(m.id, e)); } })),
    menu: !open ? { on: false, rows: [], sub: NONE } : { on: true, cls: cls(open.items), rows: rows(open.items, true), style: 'position: absolute; z-index: 80; left: ' + st.mx + 'px; top: 24px; display: flex; align-items: flex-start',
      sub: sub ? { on: true, cls: cls(sub), rows: rows(sub, false), style: 'position: relative; margin-left: -5px; margin-top: ' + y(open.items, si) + 'px' } : NONE } };
}
```

**R2. A context menu.** No shortcuts, no icons; the clicked row gets `ctx`; it opens at the pointer and stays inside the window.
```html
<!-- R2 the row: <div class="{{r.cls}}" onContextMenu="{{r.ctx}}">…</div> with r.cls = KU.cx('tr', st.ctx && st.ctx.id === r.id && 'ctx'), r.ctx = (e) => this.openCtx(e, r.id) -->
<sc-if value="{{ctx.on}}" hint-placeholder-val="{{ false }}">
  <div class="menu-back" onMouseDown="{{ctx.close}}" onContextMenu="{{ctx.eat}}"></div>
  <div class="menu" data-k="ctx" style="{{ctx.style}}"><sc-for list="{{ctx.rows}}" as="it" hint-placeholder-count="5"><sc-if value="{{it.sep}}" hint-placeholder-val="{{ false }}"><div class="mi-sep"></div></sc-if><sc-if value="{{it.item}}" hint-placeholder-val="{{ true }}"><div class="{{it.cls}}" onClick="{{it.run}}">{{it.label}}</div></sc-if></sc-for></div>
</sc-if>
```
```js
// R2 members
ctxItems(id) { return [{ label: 'Buy ' + id + '…', run: () => this.setState({ note: { text: 'Buy ' + id } }) }, { label: 'Sell ' + id + '…' }, { sep: true }, { label: 'Modify Order…', off: true }]; }
openCtx(e, id) {
  e.preventDefault(); const p = KU.pt(e, e.currentTarget.closest('[data-root]')), h = this.ctxItems(id).reduce((v, i) => v + (i.sep ? 11 : 24), 10);
  const at = KU.place({ x: p.x, y: p.y, w: 0, h: 0 }, { w: 220, h }, { side: 'bottom', align: 'start', gap: 1, bounds: { x: 6, y: 28, w: 1428, h: 866 } }); // 220 = the widest the menu gets
  this.setState({ ctx: { id, y: at.y, x: at.x < p.x ? 'right: ' + (1440 - p.x) : 'left: ' + at.x } }); // no room on the right: its right edge goes to the pointer
}
ctxVals() {
  const c = this.state.ctx, close = () => this.setState({ ctx: null }); if (!c) return { ctx: { on: false, rows: [] } };
  return { ctx: { on: true, close, eat: (e) => { e.preventDefault(); close(); }, style: c.x + 'px; top: ' + c.y + 'px',
    rows: this.ctxItems(c.id).map((it) => (it.sep ? { sep: true } : { item: true, label: it.label, cls: KU.cx('mi', it.off && 'off'), run: () => { close(); if (it.run) it.run(); } })) } };
}
```
**R3. A popover with its arrow.** Glass; bordered controls inside, never glass buttons. `data-pop` on the anchor keeps the outside-press rule of the frame from closing what the same press opens.
```html
<!-- R3 anchor (here a toolbar group) -->
<div class="tb-group"><button class="tb-btn" data-pop="1" data-k="bell" aria-label="Notifications" onClick="{{togglePop}}"><svg class="ic"><use href="#k-bell"/></svg><span class="tb-badge">3</span></button></div>
<!-- R3 popover: root child -->
<sc-if value="{{pop.on}}" hint-placeholder-val="{{ false }}">
  <div class="pop a-pop" data-k="pop" style="{{pop.style}}"><div class="{{pop.arrowCls}}" style="{{pop.arrowStyle}}"></div>
    <div class="t-head" style="padding: 0 8px 6px">Notifications</div><div class="row" style="margin: 0"><svg class="ic"><use href="#k-check"/></svg><span class="grow">Sold 50 AAPL @ 222.80</span></div>
    <div style="display: flex; justify-content: flex-end; padding: 6px 8px 0"><button class="btn sm" onClick="{{closePop}}">Show All</button></div>
  </div>
</sc-if>
```
```js
// R3 members
popVals() {
  const a = this.state.pop, W = 264, H = 92; // the popover's size: the board knows it (the height only decides whether it flips)
  const togglePop = (e) => { const box = KU.box(e.currentTarget, e.currentTarget.closest('[data-root]')); this.setState({ pop: this.state.pop ? null : box }); }; if (!a) return { togglePop, pop: { on: false } };
  const p = KU.place(a, { w: W, h: H }, { side: 'bottom', align: 'center', gap: 11, bounds: { x: 8, y: 28, w: 1424, h: 864 } }); // flips and shifts to stay inside the window
  const V = p.side === 'bottom' || p.side === 'top', arrow = { bottom: 'up', top: 'down', right: 'left', left: 'right' }[p.side];
  return { togglePop, closePop: () => this.setState({ pop: null }), pop: { on: true, arrowCls: 'pop-arrow ' + arrow, arrowStyle: (V ? 'left: ' : 'top: ') + (p.arrow - (V ? 11 : 4.5)) + 'px',
    style: 'left: ' + p.x + 'px; top: ' + p.y + 'px; width: ' + W + 'px; padding: 12px 6px 8px; transform-origin: ' + p.origin } };
}
```
**R4. The order review sheet.** Opaque, centred on its window by `scrim`. Cancel, then the default button trailing; Return sends, Esc cancels (`modal: 'sheet'`).
```html
<sc-if value="{{isSheet}}" hint-placeholder-val="{{ false }}"><div class="scrim"><div class="sheet a-sheet" style="width: 440px">
  <div class="sheet-title">Review Order</div>
  <div class="sheet-body"><div class="t-title3 em">Buy 100 NVDA at 184.30 or better</div><div class="muted" style="margin-top: 2px">Limit · Day · regular hours · account U•••4821 <span class="tag warn">PAPER</span></div>
    <div class="well" style="margin-top: 14px; padding: 2px 0"><div class="form-row"><span class="form-label">Estimated cost</span><span class="num">18,430.00</span></div><div class="form-row"><span class="form-label">Commission <span class="tag info">{{ibPreview}}</span></span><span class="num">1.00</span></div></div>
    <div class="note warn" style="margin-top: 10px"><svg class="ic s"><use href="#k-warning"/></svg><span class="grow">The limit is 0.05 below the last price. It may not fill right away.</span></div>
  </div>
  <div class="sheet-foot"><button class="btn lgc" onClick="{{closeModal}}">Cancel</button><button class="btn lgc pri" onClick="{{sendOrder}}">Send Order</button></div>
</div></div></sc-if>
```
Member: `sendOrder() { this.setState({ modal: null, note: { text: 'Order sent: buy 100 NVDA at 184.30.' } }); }`. Vals: `isSheet: st.modal === 'sheet'`, `ibPreview: KG.TEXT.ibPreview`, `openSheet: () => this.setState({ modal: 'sheet' })`, `closeModal: () => this.setState({ modal: null })`, `sendOrder: () => this.sendOrder()`. In `key()`, before the alert line: `if (e.key === 'Enter' && st.modal === 'sheet') { e.preventDefault(); return this.sendOrder(); }`.

**R5. The cancel-order alert.** Cancelling cannot be undone, so it asks. No default button and no red: both buttons are plain; Esc is the button that changes nothing; Return does nothing.
```html
<!-- R5 alert: root child -->
<sc-if value="{{alert.on}}" hint-placeholder-val="{{ false }}"><div class="scrim"><div class="alert a-pop" data-k="alert">
  <div class="alert-icon">K</div><div class="alert-title">{{alert.title}}</div><div class="alert-msg">{{alert.msg}}</div>
  <div class="alert-opt" onClick="{{alert.toggleOpt}}"><span class="{{alert.optCls}}"></span><span>Do not ask again today</span></div>
  <div class="alert-btns"><sc-for list="{{alert.btns}}" as="b" hint-placeholder-count="2"><button class="{{b.cls}}" data-k="alert-{{b.id}}" onClick="{{b.run}}">{{b.label}}</button></sc-for></div>
</div></div></sc-if>
```
```js
// R5 members. Button roles: cancel (Esc), go, default (Return; only for a safe choice such as OK)
askCancel() { this.setState({ alert: { title: 'Cancel the order to sell 100 AAPL at 238.00?', msg: 'It may still fill before IB confirms the cancel.', opt: false, btns: [['cancel', 'Keep Order'], ['go', 'Cancel Order']] } }); }
answer(role) {
  const a = this.state.alert; if (a && a.btns.some((b) => b[0] === role)) this.setState({ alert: null, note: role === 'go' ? { text: 'Cancelled: sell 100 AAPL at 238.00.' } : this.state.note }); // no Undo: it cannot be undone
}
alertVals() {
  const a = this.state.alert;
  return { askCancel: () => this.askCancel(), alert: !a ? { on: false, btns: [] } : { on: true, title: a.title, msg: a.msg, optCls: KU.cx('chk', a.opt && 'on'), toggleOpt: () => this.setState({ alert: Object.assign({}, a, { opt: !a.opt }) }),
    btns: a.btns.map((b) => ({ id: b[0], label: b[1], cls: KU.cx('btn lgc', b[0] === 'default' && 'pri'), run: () => this.answer(b[0]) })) } };
}
```
**R6. The banner and the Undo note.** A banner is opaque content at the top of a pane and pushes the content down. A reversible action (hide a column, remove from a list, dismiss) happens at once and leaves a note with Undo; Edit › Undo does the same thing.
```html
<sc-if value="{{offline}}" hint-placeholder-val="{{ false }}"><div class="banner warn"><svg class="ic"><use href="#k-wifi-off"/></svg><span class="grow">{{lost}}</span><button class="btn sm" onClick="{{reconnect}}">Reconnect</button></div></sc-if>
<sc-if value="{{note.on}}" hint-placeholder-val="{{ false }}"><div class="note" style="margin: 0 10px 6px"><span class="grow">{{note.text}}</span><sc-if value="{{note.canUndo}}" hint-placeholder-val="{{ true }}"><button class="btn plain sm" onClick="{{note.undo}}">Undo</button></sc-if><button class="btn plain sm icon" aria-label="Dismiss" onClick="{{note.dismiss}}"><svg class="ic s"><use href="#k-xmark"/></svg></button></div></sc-if>
```
```js
hideCol() { this.setState({ hidden: true, undo: { label: 'Hide Column', back: { hidden: false } }, note: { text: 'The Avg Cost column is hidden.', undo: true } }); } // R6 members (state: hidden, undo). The action happens at once and stores how to take it back
undo() { const u = this.state.undo; if (u) this.setState(Object.assign({ open: null, sub: null, undo: null, note: null }, u.back)); }
noteVals() { const st = this.state; return { offline: !st.connected, lost: KG.TEXT.lost(KD.NOW.time), reconnect: () => this.cmd('connection'), hideCol: () => this.hideCol(), note: st.note ? { on: true, text: st.note.text, canUndo: !!st.note.undo, undo: () => this.undo(), dismiss: () => this.setState({ note: null }) } : { on: false } }; }
```
Edit › Undo is the same command: add `undoLabel: st.undo && st.undo.label` to `flags()` (the item then reads "Undo Hide Column"), `undo` to `HAVE`, and `if (id === 'undo') return this.undo();` to `cmd`. A note about something that cannot be undone (R5) has no Undo button.

**R7. The Settings window, from `KG.SETTINGS`.** A second window: the main one gets `inactive` while it is key (`<div class="{{winClass}}">` with `KU.cx('win', st.modal === 'settings' && 'inactive')`). Copy the block under the comment `SETTINGS:` in `src/G-Kit.src.html` (`win aux setwin` > `win-ctl`, `setwin-title`, `setwin-bar`, `form`). A pop-up row opens a `menu ck` over its button with the current value checked (see `openPick` there). `prefs.theme`, `prefs.upDown === 'redUp'` and `prefs.candles` feed `flags()`. To open it add `settings` to `HAVE` and `if (id === 'settings') return set({ modal: 'settings' });` to `cmd`. Its values:
```js
setVals() { // state: setPane: 'general', prefs: KG.settingsDefaults()
  const st = this.state, P = st.prefs, pane = KG.SETTINGS.find((p) => p.id === st.setPane), put = (k, v) => this.setState({ prefs: Object.assign({}, P, { [k]: v }) });
  return { isSettings: st.modal === 'settings', setTitle: pane.title,
    setTabs: KG.SETTINGS.map((p) => ({ id: p.id, title: p.title, icon: p.icon, cls: KU.cx('setwin-tab', p.id === st.setPane && 'on'), pick: () => this.setState({ setPane: p.id }) })),
    setGroups: pane.groups.map((g) => ({ title: g.title, rows: g.rows.map((r) => { const v = P[r.id], k = r.kind, o = (r.options || []).find((x) => x.id === v), fixed = !!(r.locked || r.ro);
      return { id: r.id, label: r.label, help: r.help, hasHelp: !!r.help, isSeg: k === 'seg', isPopup: k === 'popup', isSwitch: k === 'switch', isCheck: k === 'check', isField: k === 'field', isMeter: k === 'meter', isInfo: k === 'info', ro: !!r.ro,
        pct: k === 'meter' ? Math.round((v / r.max) * 100) : 0, text: k === 'meter' ? v + ' of ' + r.max : o ? o.label : String(v), cls: k === 'switch' ? KU.cx('sw', v && 'on', fixed && 'off') : k === 'check' ? KU.cx('chk', v && 'on') : k === 'meter' ? 'lvl' : 'field',
        toggle: () => { if (!fixed) put(r.id, !v); }, type: (e) => put(r.id, e.target.value), opts: (r.options || []).map((x) => ({ title: x.label, cls: KU.cx('seg-i', v === x.id && 'on'), pick: () => put(r.id, x.id) })) }; }) })) };
}
```

**R8. The lock state.** Inside `.win`, covering everything: no account, no connection, no prices, no blurred window. These are building blocks (the Touch ID glyph is drawn inline: the sprite has none); a real lock screen comes from the lock part (`kit/app/parts/lock.*`, `docs/LOCK-SPEC.md`: six PIN cells and "Unlock with Touch ID").
```html
<sc-if value="{{isLock}}" hint-placeholder-val="{{ false }}"><div class="lock a-in">
  <div class="lock-clock" style="top: 286px"><span>01</span><span>:</span><span>52<span class="lock-ampm">PM</span></span></div>
  <button class="lock-auth" onClick="{{unlock}}" style="top: 520px"><svg class="ic l" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"><path d="M4 8.2A6.6 6.6 0 0 1 10 4.4a6.6 6.6 0 0 1 6 3.8M4.4 14.4c-.5-1.2-.7-2.4-.7-3.9M6.6 16.6c-.4-1.9-.5-3.6-.5-5.8a3.9 3.9 0 0 1 7.8 0c0 1.2.1 2.3.4 3.4M9 17.4c-.5-2-.7-4-.7-6.6a1.7 1.7 0 0 1 3.4 0c0 2.5.3 4.4 1 6M16.2 11.2c0 1 .1 1.9.3 2.8"/></svg><span>{{lockAuth}}</span></button>
</div></sc-if>
```
Vals: `isLock: st.modal === 'lock'`, `unlock: () => this.setState({ modal: null })`, `lockAuth: KG.TEXT.lock.auth`. To lock add `lock` to `HAVE` and `if (id === 'lock') return set({ modal: 'lock' });` to `cmd`. Hours always two digits, the colon on the window's centre line, AM / PM hanging outside. While locked: `locked: true` in `flags()` (KG dims the menus), no shortcut works, the menu bar keeps only Keel and Simulate.

**R9. A scrolling table pane with a sticky header.** The scroller fills the pane; the sticky header is its own 80-high opaque band (52 of toolbar zone + 28), so the title stays readable and no script is needed.
```html
<!-- R9: goes inside the pane -->
<div class="scroll-y" data-k="tscroll" tabIndex="-1" style="position: absolute; inset: 0; padding-bottom: 10px"><div class="tbl alt" style="--cols: 90px minmax(160px, 1fr) 90px 90px">
  <div class="tbl-head stick"><div class="th sort asc">Symbol</div><div class="th">Name</div><div class="th num">Last</div><div class="th num">Change</div></div>
  <div class="tbl-body" style="padding-top: 5px"><sc-for list="{{rows}}" as="r" hint-placeholder-count="20"><div class="{{r.cls}}" onClick="{{r.pick}}"><span>{{r.sym}}</span><span class="muted">{{r.name}}</span><span class="num">{{r.last}}</span><span class="{{r.chgCls}}">{{r.chg}}</span></div></sc-for></div>
</div></div>
```
```js
// R9 members (state: sel)
tableVals() {
  const F = KD.fmt, st = this.state; return { rows: Object.keys(KD.SCANNERS).reduce((all, k) => all.concat(KD.SCANNERS[k]), []).map((r, i) => ({ sym: r.sym, name: r.name, last: F.n(r.last, 2), chg: F.pct(r.chg),
    chgCls: r.chg >= 0 ? 'num up' : 'num down', cls: KU.cx('tr', st.sel === i && 'on'), pick: () => this.setState({ sel: i }) })) };
}
```
A table lower in a pane, with no toolbar above it: `style="--cover: 0px"` on the header. A scrolling pane without a table: `<div class="tb-edge {{edgeOn}}"></div>` as its first child, and `onScroll` on the scroller sets `edgeOn` to `'on'` while `scrollTop > 0`; give the scroller `padding-top: 52px`.

**R10. The tabs-role control** (peer views; in the toolbar it is glass). Not for values: a value choice is a `seg`.
```html
<div class="tabs"><sc-for list="{{pages}}" as="p" hint-placeholder-count="3"><div class="{{p.cls}}" onClick="{{p.pick}}">{{p.title}}</div></sc-for></div>
```
Vals: `pages: [['portfolio', 'Portfolio'], ['trade', 'Trade'], ['charts', 'Charts']].map((p) => ({ title: p[1], cls: KU.cx('tab', st.page === p[0] && 'on'), pick: () => this.cmd(p[0]) }))`.

## 6. KG reference
- `KG.menus(flags, extra)` → `[{ id, title, items }]`; an item is `{ id, label, key, chk, off, sys, sub, danger }`, `{ sep: true }` or `{ head: 'Title' }`. `extra` = `{ View: [item, …] }`, keyed by the menu's title: an item with a known id replaces it, `after: '<id>'` places a new one (otherwise it goes last). `sys` marks a system command (Quit, Hide, Close Window, Minimize, Zoom, Full Screen, Help): draw it enabled, do nothing.
- `KG.match(event, menus)` → the id of the enabled command with that shortcut, or null. Single keys (B, S, A, ?) are ignored while typing; physical keys are used with ⌥.
- `KG.keys(item)` → `['⇧', '⌘', 'L']`; `KG.find(menus, id)` → the item; `KG.flat(menus)` → every command with its menu.
- `KG.rootClass(flags)` → the theme classes of section 3. `theme: 'auto'` follows `light` (the system); `'light'` and `'dark'` override it.
- `KG.SETTINGS` → panes `general`, `trading`, `data`, `notifications`, `advanced`: `{ id, title, icon, groups: [{ title, rows: [{ id, label, kind, value, options: [{ id, label }], help, max, locked, ro }] }] }`, kind = `switch | check | popup | seg | field | meter | info`. `KG.settingsDefaults()` → `{ id: value }`.
- `KG.SHORTCUTS(menus)` → `[{ title, rows: [{ keys, does }] }]` for the cheat sheet (Help › Keyboard Shortcuts, `?`): about 50 rows, so use four columns in a sheet 1080 wide.
- Menu ids. Keel: `about settings lock hide* quit*`. File: `search addSymbol newList manageLists popOut export close*`. Edit: `undo redo cut copy paste selectAll find`. View: `portfolio trade charts notifications sidebar inspector strip appearance{themeAuto themeLight themeDark switchTheme} vap ma hollow timeline toolbar customize fullScreen*`. Trade: `buy sell stopTarget closePos cancelAll chain book whatIf alert replayDay prevDay nextDay today reconnect`. Window: `minimize* zoom* onTop mainWin keelWin`. Help: `shortcuts help*`. Simulate: `gClear gDefault gTinted reduced contrast borders motion inactive connection reset` (`*` = sys).
- Flags: `page sym replay connected sidebar inspector strip timeline toolbar fullScreen onTop popout theme light glass ('clear' | 'default' | 'tinted') reduced contrast borders motionOff inactive udSwap hollow vap ma undoLabel redoLabel hasPosition hasOrders locked`.
- Phrase book `KG.TEXT` (use these words, never your own): `ibPreview` "IB preview", `est` / `estimate` (Keel's own figures), `recorded` (kept by Keel), `statement`, `delayed`, `frozen`, `frozenSince(t)`, `closed`, `asOf(t)`, `lost(t)` (the banner line), `ordersStay`, `cancelling`, `arming`, `watches` (an alert Keel checks only while it is open), `heldAtIb`, `scanner`, `level2`, `topOnly`, `streaming`, `waitingHistory`, `makeOrder`, `outsideKeel`, `lock.auth`. **Do not use `KG.TEXT.hours` or `KG.TEXT.hoursWhy`:** they predate `docs/HOURS-SPEC.md` and are out of date. Every word about trading hours comes from the mock data (`KD.TRADING_HOURS`, `KD.hoursCheck`, `KD.hoursStatus`, `KD.coverage`) or from the hours part.

## 7. Keeping numbers legible
- Numbers a trader acts on (prices, quantities, P&L, margin) sit on opaque content: `pane`, `card`, `well`, `gbox`, `tbl`, `sheet`, or in the sidebar and inspector, whose glass is 86 % opaque over the flat window. Always `num` (tabular digits), 13 px in tables, never below 11.
- Glass over moving content (toolbar groups, `lg-float`, `lg-chip`) may carry a label, a symbol or one short read-out, in `--ink` (white in dark). Never a table, never a column of prices.
- Rising and falling use `up` / `down` plus a second cue: the sign, an arrow, hollow against filled candles. On a selected row (`on`) text turns white: the sign carries the direction. `cur` keeps the colours.
- Muted text: `muted` (4.6:1 or better on content and stripes), `faint` only for decoration that may be missed. Section headers and counts are `muted`, never `faint`.
- Check every board in light, at `g-clear`, with `g-contrast` and with `inactive` (Simulate menu): text on glass must stay readable over the busiest part of your content.

## 8. Do and do not (Apple's rules, `docs/LIQUID-GLASS-RULES.md`)
Do: let the sidebar and inspector run edge to edge with content beside them · group related toolbar symbols in one capsule and give every text button its own · put the one primary action in a tinted group near the trailing side, and the search field last · use the system badge for counts · use a sheet for a task with a decision (review), an alert only for something that cannot be undone, a popover for a glance · Cancel leading, the action trailing, and no default button on an irreversible order action · title-case section headers and menu items, an ellipsis on commands that ask for more · show selection in a list as `cur` (grey) and as `on` only while the list has the keyboard.
Do not: put a fill, tint, line, blur or darkening of your own under the toolbar, the sidebar or a popover · stack glass on glass or give content a glass background · tint more than one toolbar item · recolour alert buttons or make a destructive button the default · draw toasts (use the note or a banner) · put icons in menus, shortcuts in context menus, or status items in the menu bar · bring iPhone parts to the Mac (bottom tab bar, sheet grabber) · highlight table rows on hover unless a row action appears · use all capitals.
Owner decisions that win over Apple's advice: a Lock button in the toolbar, next to the bell; the Theme setting (Auto / Light / Dark; ⇧⌘L) stays; under `ud-swap` Buy and Sell follow the up and down colours; nothing on the lock screen but the clock and the unlock control.

## 9. Motion
Durations 120 to 240 ms; the board is idle with no timers, and nothing loops except `spin` (show it only while something is loading, never in a resting state). On glass animate only `transform` and `opacity` (classes `a-pop` for menus, popovers and alerts, `a-sheet` for sheets, `a-in` for a fade): never animate a glass element's size, blur or fill, and never its `backdrop-filter`. Set `transform-origin` to the anchor (R3 does). `motion-off` on the root (Reduce Motion) turns every animation into a plain appearance: do not add animations that ignore it.
