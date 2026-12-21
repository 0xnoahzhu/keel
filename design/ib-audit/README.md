# The IB Gateway interface audit: the record

On 2026-12-13 the owner asked for the design to be checked against all of IB Gateway's interfaces rather than against a few topics. This folder is the record of that comparison. Its result, written for reading, is `docs/IB-INTERFACES.md` (in this repository: `design/docs/IB-INTERFACES.md`). Read that first; come here for the row-by-row detail and the evidence.

Nothing here was tested on a Gateway. The comparison is between IBKR's published pages, the owner's app Tape (its code and its notes of what real Gateways answered), and the Keel design documents.

## How it was done

1. **Inventory.** Every item of IBKR's API documentation (the local copy of 2026-12-13, 539 pages) was listed: wire messages and their fields, reference structures, order-type pages, contract pages, guide pages, changelog entries.
2. **Eight areas, one auditor each.** For every item the auditor wrote one row: what IB gives, what Tape does with it, what the Keel design says, and a verdict. A checklist per area made sure no item was skipped; the auditors added rows for things the inventory did not name.
3. **Sceptics.** Four reviewers then re-checked the 54 capabilities the design wants to draw, each trying to find what the claim gets wrong. Result: 9 confirmed, 45 confirmed in part (with limits stated), none refuted. The master document's section 2 shows 53 of them as 9 confirmed, 35 partly and 9 untested: it splits "confirmed in part" into what rests on evidence and what still needs a test, and it lists the 54th (D14) in its section 6, "Not available".
4. **The master document** was written from both.

Verdicts used in the rows: `KEEP` the design already uses it correctly; `ADD` worth adding; `FIX` a design document states it wrongly; `HOLD` may be useful but must be tested first; `PLUMBING` client work the user never sees; `SKIPscope` outside stocks and options; `SKIP` no value for Keel.

## Files

| File | Content |
|---|---|
| `parts/ord-flow.md` | Placing, changing and watching orders; executions and fees. 109 rows. |
| `parts/ord-types.md` | Order types, algos, time in force and sessions. 106 rows. |
| `parts/ord-object.md` | The Order object and its companions (order state, conditions, cancel). 261 rows. |
| `parts/contracts-options.md` | Contracts, symbol search, option chains and option maths. 214 rows. |
| `parts/md-hist.md` | Historical data, scanners, news and events. 233 rows. |
| `parts/md-live.md` | Live market data: quotes, depth, ticks, bars, subscriptions. 296 rows. |
| `parts/acct-system.md` | Account, portfolio, connection, errors and Gateway settings. 321 rows. |
| `parts/versions.md` | What changed in which version, and who adopted it. 191 rows. |
| `audit-results.json` | Per area: the row count, the verdict counts, and the auditor's lists `add`, `fix`, `observed` (seen on a real Gateway by Tape), `conflicts` (IBKR's pages disagreeing) and `open`. |
| `verify-results.json` | The 54 sceptic verdicts (`claims`: id, verdict, evidence, what it needs, what is untested, the wording the UI may use, what the UI must not promise, corrections) and the writer's closing note. Ids: A orders, B order states, C market data, D account and system. |
| `inventory-names.json` | The names of every documented message, structure and page, with field names and types. IBKR's descriptions are left out. |
| `ibkr-docs-pages.tsv` | The addresses of the 539 IBKR pages that were read. |

The eight parts total 1,731 rows: 461 KEEP, 243 ADD, 49 FIX, 146 HOLD, 306 PLUMBING, 229 SKIPscope, 297 SKIP.

Three counts of corrections exist and they are not the same thing: 49 rows are marked FIX; the `fix` lists in `audit-results.json` hold 57 entries, because several areas report the same error; the master document's section 4 merges them into 42 numbered corrections. They were not reconciled one by one.

## Citations inside the files

- `M path` or a bare path starting `tws-api/` or `market-data/`: a page of IBKR's documentation, often with a line number of the local copy of 2026-12-13. The page is at `https://www.interactivebrokers.com/docs/<path>`.
- `T path`, `ARCH:line`: a file of the owner's app Tape, and a line of its `docs/ARCHITECTURE.md`, both as they stood in version 1.3.0 (commit `89c321d`, 2026-12-09). Tape changes quickly, so the line numbers hold only for that commit. The files are in the Tape repository, not in this one.
- `FS`, `IBF`, `IBC`, `IBS`, `HOURS`: the Keel documents `FEATURE-SPEC.md`, `IB-FEATURES.md`, `IB-CAPABILITIES.md`, `IB-SESSIONS.md`, `HOURS-SPEC.md` in `design/docs/`.
- `codes.tsv`: IBKR's error table.

## Not in this folder

The local copy of IBKR's pages, the error table, the full inventory with IBKR's field descriptions, the per-area checklists and the working files stay outside the repository, in `keel-work/ib-api-docs/` and `keel-work/ib-audit/` on the owner's Mac. `docs/SOURCES.md` at the top of the repository says why and how to get them again.
