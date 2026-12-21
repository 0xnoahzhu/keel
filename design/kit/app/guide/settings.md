# Part: settings (prefix `sg-`: `st-` belongs to the strip)
Three auxiliary windows drawn in the fragment `settings.overlay` (through `@@OVERLAYS@@`): Settings (720 x 520, sidebar of six panes), Keyboard Shortcuts (800 x 600, searchable, from `KG.SHORTCUTS(KA.menus(A))`) and About Keel (320 x 300).

## Opening
Core's commands open them: `settings` (⌘,) → aux `settings`; `shortcuts` → `settings.shortcuts`; `about` → `settings.about`. Directly: `A.do.settings(pane, focus)`. Panes: `general`, `trading`, `notifications`, `privacy`, `connection`, `budget` (KG's `data` maps to `budget`, `advanced` to `connection`). Focus `strip` rings the Market Strip group (the strip's Edit button).

## What the shell puts into KA.vals
`settings: true`. Nothing else: the windows place themselves in root coordinates. The shell may dim its main window while `st.ui.aux` is set.

## Slice
`st.settings = {q, add}`: the shortcut search and the symbol being typed for the strip.

## Behaviour
Every control writes one preference at once with `A.do.pref` and leaves a note with Undo at the top of the pane (area `settings`); ⌘Z undoes the same change. No Save button. Esc or the close button closes the window. Up / Down switch panes when no field has focus. Pop-up rows open core's context menu as a checked menu.

## Preferences written
All keys of `KG.settingsDefaults()` appear in a pane (read-only ones as text), plus Keel's own: `orderWords` (long|short), `unlockWith` (touch|pin), `lockAfter` (5|15|60|never), `lockSound`, `lockDesign` (glass|mirror|lens|poster|frost|plain: read by the lock part), `hideShare`, `flexQuery`, `nOrders`, `nOpt`, and per kind `mac<Kind>` / `snd<Kind>` (Kind = Fill Order Reject Price Opt Conn Sys).

## Panes
General (appearance previews Auto / Light / Dark, open at launch, language, candles, rise and fall, text size, market strip: show, symbols with remove / move / add up to 8, mini chart); Trading (default trading hours Regular or Extended only, quantity mode, risk, time in force, order wording, the statement "Every order goes through the review sheet.", stop and target); Notifications (seven kinds x In Keel / macOS / Sound, macOS switch, text privacy, 90 days); Privacy and Security (unlock with, Change PIN…, lock automatically, lock sound, six lock-screen previews, hide balances while sharing); Connection (Gateway settings read from IB Gateway, server version 10.53, Read-Only API state, nightly restart, Flex Query token / query id / Test, Reconnect Now); Data Budget (KD.BUDGET meters with one sentence each).

## Decisions
- The lock and theme previews use fixed colours: they picture a light or dark screen whatever the current theme is.
- Connection rows read from IB Gateway are text, not dimmed fields, so they stay readable.

- A focus (`A.do.settings('general', 'strip')`, the strip's Edit) puts the Market Strip groups first, ringed, so they are in view without scrolling.
- Undo for KG's keys: `A.do.pref` already queues an undo; the note's Undo calls `A.do.undo(thatId)`, so ⌘Z and the note agree.
- Connection and data figures are text read from IB Gateway; there is nothing to edit there except the Flex Query id.

## States
View only: Connection shows the Read-Only API line "View only: IB Gateway's Read-Only API is on. Orders and cancels are refused."; lost connection: Reconnect Now is enabled and the farms read Broken; replay and locked change nothing here (the lock closes the window through core).

## IB rows (docs/IB-INTERFACES.md 2.8)
| Row | Where | State |
|---|---|---|
| Gateway check: "Gateway settings (read from IB Gateway)"; "Auto restart at 11:45 PM (from IB Gateway's Lock and Exit settings)" | Connection, first group | always |
| View-only state | Connection › Read-Only API | text changes with `conn.viewOnly` |
| Market data lines "… of 100 (shared with TWS)"; "Chain rows stream only while visible" | Data Budget | always (figures are `prefs.bLines` etc. and `KD.BUDGET`) |

## Mock-only figures
Server version 10.53, Flex Query token and id, the Test answer, farm and permission states, budget counts (KG's defaults).

## Known limits
The settings window has a fixed size (720 x 520) and place; Change PIN… only explains the flow in an alert. Hard-coded colours in the theme and lock previews (they picture fixed screens).
