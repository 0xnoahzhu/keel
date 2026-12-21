# Lock round 6: the review and the repair (2026-12-21)

Boards: Q-L6-Stock (a chosen stock's candles) and Q-L6-Axis (drawn candles). The review is r13/done/lock6-review.json (F1 to F12). The repair report is r13/done/lock6-repair.json; the verification r13/done/lock6-verify.json; the second repair r13/done/lock6-repair2.json.

How the locks are rebuilt (one way only, nothing else needed): `python3 tmp/l6gen.py`, then `python3 tmp/l6stock.py`, then `zsh tools/l4shell.sh Q-L6-Axis kit/app-snap/peek-l6-axis` and `zsh tools/l4shell.sh Q-L6-Stock kit/app-snap/peek-l6-stock`. The generators copy the round 5 lock parts and patch them. `tmp/l6stock.py` first dumps the mock data's 15-minute bars (KD.bars of kit/v11/keel-data.js, through node) into tmp/l6bars.json, so the drawn candles are the app's bars at build time. kit/v11 is shared and changes: when its bars change, run the second and fourth steps again. Copies: r13/lock6-axis-gen.py and r13/lock6-stock-gen.py (identical).

## Findings, decisions, what was done

| # | Finding | Decision | Done |
|---|---|---|---|
| F1 | Two highlighted rows in the menu; Return picked the keyboard row | One highlight | The pointer moves the same highlight as the arrow keys (onMouseEnter). The kit's :hover highlight is switched off in the lock menu. Return picks the highlighted row. |
| F2 | The keyboard could not reach the picker | Tab and Shift-Tab, Space/Return, aria | Tab cycles the PIN cells, the picker, Touch ID (skipped while it cannot be used), Forgot PIN?, with the kit's focus ring (.foc). Space or Return presses the focused control. Digits always go to the cells and clear the ring. aria-expanded on the picker, aria-checked on the rows. |
| F3 | Rising candles solid; the app draws them hollow | Draw as the app does, on both boards | Rising bodies: background fill, up stroke; filled when the user chooses filled candles; colours follow the up/down swap. Wicks stop at the body, as in the app. Checked by changing both settings in the app and locking again. |
| F4 | The lock's price was frozen at build time | Follow the app's quote | All bars but the last are fixed. lock.js draws the last candle (open, high, low from the bar; close from A.q, the quote the watchlist reads; high or low stretched), the tag, the last-price line and the price labels the tag would cover. Since the second repair the line is the app's last-price line (chart.css .ch-lastl, a fine dotted line). |
| F5 | Four texts under 4.5:1 | 4.5:1, measured | Picker name and menu names in --ink2 (dark) / --muted-g (light picker); highlighted name in the on-tint colour without opacity; K mark in light in --ink2. Lowest now: 4.72 (picker name, light). |
| F6 | Two earlier rules set aside without saying so | Record only | The centred colon cannot apply: there is no centre clock any more. The price scale and the tag are there because the owner asked for a stock's real candles. The owner is asked whether the tag stays. Written in the notes. |
| F7 | Two focus marks; typing dropped; Caps Lock stale | As decided | No cell cursor while the menu is open. A digit closes the menu and goes to the cells. A letter moves to the next symbol starting with it. Caps Lock is read before the menu handles the key. |
| F8 | Picker inert but not dimmed during the wait | Allow choosing during the wait | The menu opens during the wait after five wrong PINs. During the Touch ID or PIN check nothing changes. |
| F9 | Layout | (a)–(d) | (a) tag text and labels start at x 1369; (b) symbols left-aligned; (c) picker 236 px fixed, long names end in an ellipsis (TSM); (d) even hours, as the app's 15-minute chart; 2 PM keeps its grid line but no label (it would touch the time tag). Also applied to Q-L6-Axis. |
| F11 | Dashed horizontal line without a price on Q-L6-Axis | Remove | Removed; the vertical line of now stays. |
| F10 | No session bands; the Early bars cut off at the left | Open: a design question for the owner | No change. |
| F12 | The locked window is readable by accessibility | Open: a requirement for the real app | No change. The real app must hide the locked window from accessibility and give the lock the modal role. |

## Second repair (after the verification)

| # | What the verifier found | Done |
|---|---|---|
| R1 | Two focus rings: after a click on the picker (or Forgot PIN?, or Touch ID) the next key drew the browser's :focus-visible ring beside the cell cursor or the .foc ring | The browser's ring is off on the picker, Touch ID and Forgot PIN? (`:focus-visible:not(.foc)`); the lock's own marks (.foc and the cell cursor) are the only ones. Both boards. |
| R2 | The note said every stock above one trillion comes out of IB's scanner | Corrected: the filter is documented; whether all of them come out depends on IB's scan list and was never tried. |
| R3 | Nothing wrote tmp/l6bars.json | `tmp/l6stock.py` writes it itself from kit/v11/keel-data.js before it draws. |
| R4 | The note listed night 15-minute bars as documented | Corrected: night 15-minute bars were never tried; the Early hour (8 to 9 PM) has never come from SMART. |
| R5 | The lock's last-price line used the crosshair's dashes; the app's tag is coloured by the day's change | The line is now the app's last-price line. The tag stays neutral on purpose: colouring it would show the day's change, which the lock does not show. Whether the tag stays at all is the owner's question below. |

## Open points
- F10: whether the lock chart shows the trading sessions (Overnight, Pre-market, the regular open and close) as the app's chart does; the left edge starts at 9 PM, so the four Early bars (8:00 to 8:45 PM) are not shown.
- F12: as above, for the specification of the real app.
- Not designed yet: the lock chart when the market is closed (weekends, holidays) and when the connection is lost.

## Questions the IB research leaves for the owner (r13/LOCK6-IB.md)
- Does the last-price tag stay? LOCK-SPEC said no prices on the lock; real candles are prices. **Decided:** the owner answered "Keep it" on 2026-12-21 at 05:15 (message #163). The tag stays; rows F6 and R5 above were written before that answer.
- Delayed data must be marked, but the lock shows no status. Which rule gives way?
- The project shows no market value anywhere. Does the menu heading "Market cap above $1 trillion" count?
- Do ADRs such as TSM stay in the list?
- Which stock is the default on first use (NVDA was the assistant's choice)?
- Not tried on a real Gateway: the unit of the scanner's market-value filter (undecided), which scan returns all of them, live candles while locked (keepUpToDate is documented, never tried), and what shows without a market-data permission. IB gives no market-value figure, so there is nothing to sort by; whether an order by value can be had is unknown.
