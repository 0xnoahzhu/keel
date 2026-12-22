# Task: audit completeness (the prompt names the round)

Every milestone of the plan has been built. Find what is still missing or wrong against the product. Write no code in this task.

1. Go through `design/docs/FEATURE-SPEC.md`, every document in `design/r13/`, `docs/dev/ANSWERS.md` and every part in `design/mockup-src/app/parts/` (each `.ready` file says what the part does). For each feature, control, menu item, shortcut, state and message, find the code that implements it. Use the table in PLAN.md as an index, not as proof: open the code.
2. Look at every picture in `reference/snap/current/` if you can view images.
3. Write `docs/dev/reports/AUDIT-<round>.md`, at most 150 lines: a table of what is missing, partly built or different from the mockup (feature; document or mockup file; what is there now; what is needed). No praise and no list of what is fine.
4. For the gaps, add milestones: a subsection each in PLAN.md under a heading "Gap milestones, audit <round>", and a line each in `docs/dev/milestones.tsv`, inserted BEFORE the first line whose kind is `ib` (at the end if there is none). Ids G<round>1, G<round>2 and so on; kind `ui` or `logic`; group the gaps so that one milestone is about 30 minutes of work; at most 8 milestones a round, the most important first.
If nothing is missing, add no milestone and say so in the report. Change nothing outside `docs/dev/`. Do not commit.

## Noted by the coordinator while accepting the steps
Check each; what still holds goes into the gap steps.
- Rows that are current or highlighted: `theme.selectedRowOverlay` on every surface (sidebar, popover, sheet, settings list); `glassSelectedPill` only for the chosen segment of a glass control; `selectedRowUnfocused` only where a fill must cover text. The icon of the Trade page is `KeelDrawing.candlesSymbolName`, also in menus and in the palette.
- The `IB` tag of the scanner lists in the list popover: the mockup's is lighter than the popover and its text has the ink colour; the app's is darker and grey (`reference/ui-shots/sidebar-list-popover-dark.png`).
- Order review (`reference/ui-shots/ticket-review-armed-dark.png`): the strip `If it fills` says `Est. $0.35` for the commission while the table above it says `Est. $0.35 – $0.65`; both must show the same figures, the mockup has the range in both. The same for the ticket itself: Keel's estimate is a range (`TicketCalculator.estimateWhatIf`).
- Palette with a typed order (`palette-typed-order-dark.png`): the lines are `Order  Limit 184.00 · stop 180.00`, `Time in force  Day`, `Trading hours`, `Amount`, `Loss at the stop`; the app has `Order type  Limit` and `day order`. The chosen card is filled as a whole.
- The points of the steps `A14` to `A22`, `T26` and `T27` in `PLAN.md`, and those of `A14` in `ANSWERS.md`: open the code and see whether each is really repaired.
- Every function of `KeelBroker` has a caller in `KeelCore` or `KeelApp`, and everything that is subscribed is given back. Every number that can change does change on screen when the broker sends a new one.
- Every item of the menu bar, every button and every key has an effect in the opened app, not only in a picture: follow each to what it does.
- A key that two receivers handle (the store and a view): Space, Return, Esc and the letters B, S, E. Follow each from the window's root view to the end.
- `docs/dev/reviews/WALK-1.md`, `docs/dev/reviews/CODE-1.md` and what the reports `A17` to `A37` name as not repaired, not checked, or a question: open the code, or use the app with the hidden hand (`docs/dev/hand/README.md`), and see what still holds. What needs a decision of the owner goes into a list "For the owner" at the end of the audit's report.
- Go through every page once with the hidden hand the way a person would on the first day: look at a stock, buy it, see the order fill, set a stop, change it, close the position, add an alert, lock and unlock. What does not work is the most important gap of all.
