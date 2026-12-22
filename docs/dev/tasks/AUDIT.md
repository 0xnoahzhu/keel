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
