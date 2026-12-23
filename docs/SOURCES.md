# Sources: where outside facts came from, and what is not in this repository

The design rests on four kinds of outside material. This page says what each is, when it was read, where the local copy is, and how the documents cite it. It also lists what was deliberately left out of the repository.

Nothing in this project was ever tested against a Gateway. Every statement about IB's behaviour comes from IBKR's pages or from what the owner's app Tape recorded on a real account. The documents keep the two apart: "verified" is used only for something a real Gateway answered.

## 1. Interactive Brokers

### 1.1 The API documentation (the "mirror")

- **What:** IBKR's TWS API documentation and market-data documentation, the pages under `https://www.interactivebrokers.com/docs/tws-api/` and `https://www.interactivebrokers.com/docs/market-data/`. The site publishes an index of its own pages for automated readers (`llms.txt` in each of the two folders) and serves every page as Markdown when `.md` is added to its address.
- **Read:** 2026-12-13. 539 addresses, all answered; 36 of them are the site's own index files. By folder: under `tws-api`, 183 in `protobuf` (wire messages), 137 in `doc` (guides), 81 in `order-types`, 35 in `ref` (reference structures), 33 in `changelog` (32 dated entries, the newest 2026-12-07), 22 in `contracts`, 17 in `sync-doc` (the synchronous wrapper) and the top index; under `market-data`, 30.
- **Local copy:** `keel-work/ib-api-docs/` (see CANVAS.md for where `keel-work` is). About 3 MB.
- **In this repository:** the list of the pages, addresses only: `design/ib-audit/ibkr-docs-pages.tsv`; and the names of every documented message, structure and field, without IBKR's descriptions: `design/ib-audit/inventory-names.json`.
- **How documents cite it:** `M tws-api/...` or `M market-data/...`, often with a line number, in `design/docs/IB-INTERFACES.md` and the audit parts. The path is the page's address after `/docs/`.
- **To read a cited page again:** open `https://www.interactivebrokers.com/docs/<path>`. To rebuild the whole copy: `keel-work/tools-ibdocs/mirror.py <folder>` walks the two index files. Line numbers in citations refer to the copy of 2026-12-13 and will drift as IBKR edits its pages.

### 1.2 Release notes and other IBKR pages

- **API release notes 2024, 2025, 2026** (versions 10.30 to 10.53), from `ibkrguides.com`, read 2026-12-13. Local copy: `keel-work/ib-audit/work/versions/pages/`. Cited as `RN24`, `RN25`, `RN26`.
- **Pages about the 23-hour trading day** (IBKR's site and guides, the user guides of IBKR's own order tickets, release notes of IBKR's mobile and web apps, Cboe's hours page for US options), read and re-checked 2026-12-13. Local copy: `keel-work/research-sessions/pages/`. They are cited inside `design/docs/IB-SESSIONS.md`.
- **IBKR's error-code table**, extracted from the mirror to `keel-work/ib-audit/extracts/error-codes.tsv`. Cited as `codes.tsv`.
- **Not obtained:** IBKR's TWS API software package. It sits behind a licence page that needs the owner's agreement; nobody downloaded it. Version constants ("server version 228" and the like) therefore come from Tape's code, not from IBKR's source.

### 1.3 The earlier IB research (2026-12-05 and 2026-12-06)

`design/docs/IB-CAPABILITIES.md` and `design/docs/IB-FEATURES.md` (2026-12-06, checked against IBKR's pages at the time). Both are superseded by `design/docs/IB-INTERFACES.md`, whose section 4 lists the statements in them that turned out wrong. They are kept because they show what was believed when.

## 2. The owner's app, Tape

- **What:** the Electron client Keel is to replace, in the folder `tape` beside this repository (`~/GitHub/tape` in documents written before 2026-12-22, when the owner moved both to another drive). Read as it stood at version 1.3.0, commit `89c321d`, released 2026-12-09.
- **Why it matters:** its `docs/ARCHITECTURE.md` records what real Gateways answered (a paper account, and one live account for the 23-hour checks). Where such an observation contradicts an IBKR page, the documents report the observation as the stronger evidence and still name the page. Tape is also the source of the owner's own wording (the four Trading hours labels, the session names, the lock screen's messages).
- **How documents cite it:** `T path` for a file in the Tape repository, `ARCH:line` for a line of its `docs/ARCHITECTURE.md`. Both refer to commit `89c321d`; Tape changes quickly, so a line number holds only for that commit (`git -C ../tape show 89c321d:docs/ARCHITECTURE.md` shows the file as it was). A path that begins `src/shared/`, `src/main/` or `src/renderer/` in a design document is a Tape file too.
- **What the 23-hour checks were:** on 2026-12-08 the owner's app sent what-if previews for the Early sessions on the live account, at 02:40 New York time. No order was placed. IB refused every Early + Day preview with error 10378 (`ARCH:258-270`); Early alone was accepted as a what-if (LMT DAY). The same day AAPL's trading hours and night bars on SMART were also checked live (`ARCH:236-237, 276`).
- **Rules:** read only. Never write, install, build or run tests there (its live tests talk to a real Gateway). It changes fast: between 2026-12-05 and 2026-12-09 it went from 1.0.0 to 1.3.0. Read its git log and documents again at the start of each session before trusting older notes, including the notes in this repository.

## 3. Apple

- **Documentation:** 97 numbered sources, almost all on `developer.apple.com` (Human Interface Guidelines, API documentation, release notes) plus a few `support.apple.com` pages and a few press articles marked as secondary. They are listed in `design/docs/LIQUID-GLASS-RULES.md` section 20, each rule ends with its source numbers, and the "Verification log" at the end of that file says what was re-read, what was reworded and what stayed unverified. Read up to 2026-12-06.
- **Real captures:** screenshots of standard macOS 27 controls on the owner's Mac (macOS 27.2.1), in `design/ref/macos27/` with an index. They were taken on 2026-12-06 by a small native program that the assistant compiled and ran without being asked; the owner then said the project is prototypes only. The program was not kept in use and must not be run again. The images already taken may be used as reference. The original files were lost later, when the temporary folder was emptied. The crops and single menus were restored from the session records at their original pixels, the whole-window views only as smaller JPEGs (0.84 of the original size), and some files not at all; the index lists each.
- **Measurements** taken from those captures with an image library: `design/docs/MACOS27-MEASURED.md`.

## 4. Reference apps the owner named

hopdrop and Inkway, on 2026-12-05, as examples of interaction with character. They are inspiration only (DECISIONS.md, rule 6). Nothing of them is in the repository.

## 5. The session records

The whole design session is recorded by the app that ran it, in `~/.claude/projects/-Users-<user>-GitHub-keel/` on the owner's Mac. From it come:

- `docs/OWNER-MESSAGES.md`: the owner's messages, extracted by `keel-work/record/extract-owner-messages.py` into `keel-work/record/owner-messages.json` and written out by `tools/repo-sync.py`. The log holds 127 messages. A message can be stored in the session record in three ways (typed between two answers; typed while the assistant was working; with a picture attached). The first version of the extractor missed five that were sent with a picture while the assistant was working; they were found and added on 2026-12-14, which moved the numbers of later messages by up to five.
- `keel-work/record/summaries/`: the seventeen progress summaries the assistant wrote for itself whenever its working memory ran out, and `keel-work/record/digests.json`, the dated facts extracted from them. `docs/HISTORY.md` was written from these.

The records are large and are not in the repository.

## 6. Not in this repository, on purpose

| What | Why | Where it is |
|---|---|---|
| The copy of IBKR's API documentation, the fetched IBKR and Cboe pages, IBKR's error table, IBKR's field descriptions | Third-party text. Analysis of it belongs here; the text itself does not, and a repository may be shared one day. | `keel-work/ib-api-docs/`, `keel-work/research-sessions/pages/`, `keel-work/ib-audit/extracts/`, `keel-work/ib-audit/inventory.json` |
| Board sources, shared kits, build and screenshot tools, scripts of the background jobs | The owner asked for documents, and the project is in its prototype phase. They can be added under `design/` with the same paths whenever the owner wants. | the design working tree |
| Screenshots taken while checking boards (about 115 MB on 2026-12-13) | Working material; the boards themselves are on the canvas | `shots/` in the design working tree |
| The built boards | They are on the canvas | the canvas (CANVAS.md) |
| Raw outputs of the background jobs | The documents distilled from them are here (`design/kit/CHART-KIT-REVIEW.md` and `design/kit/ICONS-REVIEW.md` for the two reviews that had no document of their own). The two largest extracts also quote the pages that were read. | `keel-work/journal-extracts/`, the session records |
| The scripts that rebuilt the working tree after its loss | One-off tools | `keel-work/recovery/` |
| The owner's screenshots attached to messages | Not kept as files | the session records |

Text copied into `design/` differs from the working tree in two respects only: machine-specific folder paths were replaced (`~/GitHub/tape`, `keel-work/...`, `<design working tree>`), and references to the audit files were pointed at their copies in this repository (a reference to `keel-work/ib-audit/inventory.json` now names `ib-audit/inventory-names.json`, which is that file without IBKR's descriptions).
