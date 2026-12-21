# Toolbar fix: the toolbar is divided at the drawer's edge (Q-Peek, 2026-12-21)

## What the owner said
Screenshot of Trade with the drawer open: "The design here is odd: the Liquid Glass controls at the top cover the side drawer"
(this part is odd: the Liquid Glass controls at the top block the side drawer).

Before: one glass group (bell, Lock, drawer toggle) lay across the drawer's left edge, and the search field floated over the drawer's top, right above the ticket's first line.

## The rule
macOS divides the toolbar at a full-height inspector's leading edge (AppKit: inspector tracking separator; SwiftUI: toolbar items declared inside the inspector).
The content's items stay over the content. Only the inspector's own items sit over the inspector. Every glass group lies wholly over one column.

- Drawer open: content toolbar = ... [Back to Today, only while replaying] [bell, Lock] [search]. The search field ends 8 px left of the drawer.
  Drawer row (y 24 to 76) = drawer title on the drawer's text edge, then the toggle alone, 8 px from the window's edge.
- Drawer closed: ... [bell, Lock] [search] [toggle]. The toggle is at the same x open or closed (1396 to 1432 at 1440 wide).
- Title: "Order Ticket" (ticket or its empty state) or "Strategy Builder". Same type as the toolbar title (`tb-title`), one line.
- Width: the search field shrinks from 232 to 168 before anything else. Only if 168 is still not enough, the session words at the end of the title's second line end in an ellipsis.
- The drawer appears at once (no transition), so the toolbar items move at once. No motion added.
- Popovers anchor to their control's own rectangle (bell, search field), so they follow without change. They are overlays above the window, so they lie over the drawer where they overlap it.

## How to apply it to a copy of the board (e.g. a Q-L4-* lock board)
Four changes, all in the board's source. Nothing in the kit or in kit/app-snap/peek. The full diff of Q-Peek is `r13/toolbar-fix.diff`.
Assumes the copy still has: `.pk-win` window with `--w-insp` (300; 340 with `pk-wide`), `.tb` as a direct child of the window, and `PK.lay` returning `right`, `inTicket`, `draft`, `mod`.

### 1. Style rules (board's own `<style>`, replace the `.pk-search` line, add the rest after `.pk-search:empty`)
Before:
```
.keel .pk-search{flex:0 0 232px;display:flex;min-width:0}
.keel .pk-search:empty{display:none}
```
After:
```
.keel .pk-search{flex:0 1 232px;display:flex;min-width:168px}
.keel .pk-search:empty{display:none}
.keel .pk-win>.tb{right:44px}
.keel .pk-win.pk-open>.tb{right:var(--w-insp)}
.keel .pk-win>.tb.pk-dtb{left:auto;right:0;width:44px;gap:0;padding:0 8px 0 0;box-sizing:border-box;justify-content:flex-end}
.keel .pk-win.pk-open>.tb.pk-dtb{width:var(--w-insp)}
.keel .pk-win>.tb:not(.pk-dtb)>.tb-title{flex:0 .00001 auto;min-width:160px}
.keel .pk-sub>span{flex:none}
.keel .pk-sub>span:last-child{flex:0 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis}
.keel .pk-dtb .pk-dtitle{flex:1 1 auto;min-width:0;margin:0;padding:0 12px 0 14px;overflow:hidden;text-overflow:ellipsis}
.keel .pk-dtb .pk-dtitle.pk-dt12{padding-left:12px}
```
Why: `right:44px` = the toggle (36) + its 8 px gap, so the content toolbar always ends 8 px before the toggle or the drawer. The tiny shrink weight on the title makes the search field give first (flex freezes it at 168, then the title's last span takes the rest). The `:not(.pk-dtb)` matters: without it the drawer title gets the 160 px rule too.

### 2. Markup, the trailing end of the toolbar (inside `<div class="tb" data-k="tb">`)
Before:
```
<div class="tb-group"><!-- @@PART:notifications.bell --><button ... data-k="tb-lock" ...>...</button><button class="tb-btn" aria-label="Show or hide the inspector" data-k="tb-insp" data-tip="{{shell.inspTip}}" onClick="{{shell.toggleInsp}}"><svg class="ic"><use href="#k-inspector"/></svg></button></div>
<div class="pk-search"><!-- @@PART:palette.field --></div>
</div>
```
After (the toggle button leaves the group; a second `.tb` follows the first, as a sibling inside the window):
```
<div class="tb-group" data-k="tb-acts"><!-- @@PART:notifications.bell --><button ... data-k="tb-lock" ...>...</button></div>
<div class="pk-search"><!-- @@PART:palette.field --></div>
</div>
<div class="tb pk-dtb" data-k="dtb">
  <sc-if value="{{shell.right}}" hint-placeholder-val="{{ false }}"><div class="{{shell.inspTitleCls}}" data-k="insp-title">{{shell.inspTitle}}</div></sc-if>
  <div class="tb-group"><button class="tb-btn" aria-label="Show or hide the inspector" data-k="tb-insp" data-tip="{{shell.inspTip}}" onClick="{{shell.toggleInsp}}"><svg class="ic"><use href="#k-inspector"/></svg></button></div>
</div>
```
The toggle button itself is unchanged (same data-k, tooltip, handler). Keep the Lock button exactly as the copy has it.

### 3. View-model, `shell` in `PK.vals`
Before:
```
winCls: KU.cx('win pk-win', L.chain && 'pk-wide', st.ui.aux && 'inactive'),
```
After:
```
winCls: KU.cx('win pk-win', L.right && 'pk-open', L.chain && 'pk-wide', st.ui.aux && 'inactive'),
inspTitle: L.inTicket ? 'Order Ticket' : 'Strategy Builder',
inspTitleCls: KU.cx('tb-title pk-dtitle', L.inTicket && (L.draft || !!L.mod) && 'pk-dt12'),
```
If the copy's window class is built elsewhere, add `pk-open` wherever the drawer (`L.right`) shows.

### 4. Comment above the toolbar (optional)
"bell, Lock and the inspector toggle trailing" becomes "bell and Lock trailing"; the content part ends 8 left of the drawer.

## Measured after the change (1440 x 900, sidebar open unless said)
| State | Drawer | Content toolbar groups (x) | Drawer row | Search |
|---|---|---|---|---|
| Portfolio closed | none | lead 0-212, title 233-523, modes 738-815, eye 823-859, bell+Lock 1075-1148, search 1156-1388 | toggle 1396-1432 | 232 |
| Portfolio open | 1140 | modes 610-687, eye 695-731, bell+Lock 819-892, search 900-1132 | title text 1154, toggle 1396-1432 | 232 |
| Trade chart open / closed | 1140 / none | as Portfolio | as Portfolio | 232 |
| Option chain, builder or ticket | 1100 (340) | eye 633-669, bell+Lock 779-852, search 860-1092 | "Strategy Builder" / "Order Ticket" at 1114, toggle 1396-1432 | 232 |
| Ticket opened with B | 1140 | as Trade open | "Order Ticket" at 1152 (the ticket's text edge) | 232 |
| Sidebar collapsed, drawer open | 1140 | lead 0-144, title 165-455, eye 619-655, bell+Lock 819-892, search 900-1132 | as open | 232 |
| Replaying, chain, drawer open | 1100 | title 233-621, eye 637-673, Today 689-790, bell+Lock 798-871, search 879-1092 | as chain | 213 |
| Replaying, Trade chart, drawer open (tightest) | 1140 | title 233-621, modes 637-714, eye 722-758, Today 774-875, bell+Lock 883-956, search 964-1132 | as open | 168 |
| Charts / Notifications open | 1140 | eye 653-689, bell+Lock 819-892, search 900-1132 | as open | 232 |

Title and toggle centres are both at y 50 (the toolbar's centre line) in every state.
