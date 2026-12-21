# The seven concept notes: how to read them

`harbor.md`, `pencil.md`, `sentence.md`, `transport.md`, `navigator.md`, `start.md` and `peek.md` are the ideas chosen for the Liquid Glass round (canvas page r11), written on 2026-12-13 before the last corrections. `_results.json` holds the scores and the reviewers' remarks. They are a record of the ideas, not instructions: the instructions are `docs/SHELL-BRIEFS.md`, and where a note and a brief differ the brief wins.

"Harbor" is the base design. It was renamed **Base** (board `G-Base`), because "Harbor" is also the name of a colour palette of page r1.

Known errors in the notes (left as written):

- **Market strip.** `harbor.md` and `start.md` list US10Y. The strip is SPX, NDX, RUT and VIX, with SPY, QQQ and IWM outside regular hours and no bond yield (`docs/FEATURE-SPEC.md` 9.1; this is the assistant's reading of "stocks and options only" and has not been put to the owner).
- **Fills "from IB, 7 days".** Five notes promise seven days of fills from IB Gateway. Whether IB returns more than the current day is untested (`docs/FEATURE-SPEC.md` 9.3): a design labels each day with where its fills really came from and promises nothing.
- **Trading hours.** `harbor.md` points to `docs/IB-SESSIONS.md` section 3. The single source is `docs/HOURS-SPEC.md`.
- **Lock.** The design review asked for "Lock in the Keel menu". The owner asked for a Lock button in the top bar on 2026-12-05, so every design has the button in the window's toolbar and Keel › Lock Keel (⌘L) as well; the briefs say so.
- **Settings.** No toolbar button in this round (Apple's rule; `docs/FEATURE-SPEC.md` 9.5): Keel › Settings… (⌘,).
