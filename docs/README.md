# Keel documentation: the index

Two folders hold documents.

- **`docs/`** (this folder) is the project record, written for this repository: where the work stands, what was decided, what happened, where things are.
- **`design/`** is a copy of the documents of the design working tree: the specifications the mockups are built from, the research behind them, and the reference captures. `design/README.md` explains the folder and what was changed in the copies; `design/MANIFEST.md` lists every file with the date it last changed.

**Standing** tells how far a document can be trusted today:
*current* = in force; *record* = a faithful account of the past; *generated* = produced by a script, do not edit; *background* = superseded, kept because it shows what was believed when; *to come* = not written yet.

## 1. The record (`docs/`)

| Document | What it answers | Standing |
|---|---|---|
| [STATUS.md](STATUS.md) | Where does the work stand, what is running, what comes next, what is open or untested? | current (dated at the top) |
| [STATUS-2026-12-21.md](STATUS-2026-12-21.md) | How did the prototype of Peek come about, what was on the canvas, what did the first day of development bring? | snapshot |
| [STATUS-2026-12-20.md](STATUS-2026-12-20.md) | Where did the work stand when all seven Liquid Glass designs were on the canvas, before the owner chose Peek? The review results of the seven, and the open points known then. | snapshot |
| [DECISIONS.md](DECISIONS.md) | What has the owner decided? Which rules does every design keep? Which assumptions are only the assistant's? | current |
| [HISTORY.md](HISTORY.md) | What was tried, round by round? What was rejected, and why? What went wrong? | record |
| [RELEASING.md](RELEASING.md) | How is a version released on GitHub, step by step, what is done when a run fails, and what has not been tried? | current |
| [CANVAS.md](CANVAS.md) | Where is the design canvas, what is on each page, where are the working files, how is a board built, checked and published? | current |
| [SOURCES.md](SOURCES.md) | Where did outside facts come from (IBKR, Tape, Apple)? What is deliberately not in the repository? | current |
| [dev/STATEMENT-CSV.md](dev/STATEMENT-CSV.md) | What does the activity statement of IBKR look like as a CSV file, and when does a trade count once? | current |
| [dev/GATEWAY-FACTS.md](dev/GATEWAY-FACTS.md) | What did a real paper Gateway answer on 2026-12-22, and what follows from it? | current |
| [dev/LOG.md](dev/LOG.md) | What does Keel write into its log, how does code write a line, what does not stand in it, and how is a fault read out of it? | current |
| [OWNER-MESSAGES.md](OWNER-MESSAGES.md) | What exactly did the owner say, and when? | generated |

## 2. What Keel has to do (`design/docs/`)

| Document | Content | Standing |
|---|---|---|
| `design/docs/FEATURE-SPEC.md` | The approved feature set: top bar, Portfolio, Trade, order ticket, Charts, Options, Notifications, shared rules. Sections 1 to 8 are the text approved for r6 and still describe r6 behaviour in places (for example the notice that hides after 5 seconds). Section 9 (an addendum headed 2026-12-13, last changed on 2026-12-14) adds the scope limit, the new trading hours, the fills question, the lock redesign, the top bar of the Liquid Glass round and the other changes that follow Apple's style, and wins where it differs from sections 1 to 8. | current |
| `design/docs/HOURS-SPEC.md` | The trading day after the 23-hour change, the order's three Trading hours choices, nights and weekends, what combines with what, the sentences shown, the mock model. The single source for hours. | current |
| `design/docs/LOCK-SPEC.md` | The lock screen: what must hold, what is open to design. `design/ref/old-lock-r8.png` is the earlier screen it was written against. | current |
| `design/docs/PALETTES.md` | The fifteen colour palettes of r1 to r3 with every value, light and dark. All boards from r6 on use Graphite. | generated |
| `design/docs/FRIENDLY.md` | The checklist of friendly operation that every design must pass. | current |
| `design/docs/EXISTING-DESIGNS.md` | The nineteen designs made before r11, so that a new one does not repeat their organising idea. | record |

## 3. IB Gateway (`design/docs/`, `design/ib-audit/`)

| Document | Content | Standing |
|---|---|---|
| `design/docs/IB-INTERFACES.md` | **The master.** Every IB Gateway interface compared with the design: what the design uses, what Tape observed on a real Gateway, what was wrong before, hours after the 23-hour change, what IB Gateway cannot give, the conflicts in IBKR's own pages, seventeen tests to run before development relies on them, the version line. | current |
| `design/ib-audit/` | The record behind it: eight part files (1,731 rows), the auditors' and the sceptics' structured results, the list of interface names, the list of IBKR pages read. Start with its `README.md`. | record |
| `design/docs/IB-SESSIONS.md` | The research on sessions and order time ranges after the 23-hour change. | background (for design work `HOURS-SPEC.md` holds) |
| `design/docs/IB-CAPABILITIES.md` | The capability inventory of 2026-12-06. | background (corrected by `IB-INTERFACES.md` section 4) |
| `design/docs/IB-FEATURES.md` | What every board was to use from IB, 2026-12-06. | background |

## 4. Apple's macOS 27 style (`design/docs/`, `design/ref/`)

| Document | Content | Standing |
|---|---|---|
| `design/docs/LIQUID-GLASS-RULES.md` | What Apple recommends for a Mac app in Liquid Glass, rule by rule, with 97 sources and a verification log. Section 16 is "Do not do this". Section 18 lists what changed since macOS 26. | current |
| `design/docs/TEXT-SIZES.md` | Every size of text, the heights of controls and rows that go with it, and the widths that grew, as the owner chose them on 2026-12-25. | current |
| `design/docs/MACOS27-MEASURED.md` | Sizes, radii and colours measured from the real captures. | current |
| `design/ref/macos27/` | The real captures of macOS 27 controls, with `INDEX.md`. They cannot be made again (no native code may be run). | record |

## 5. The Liquid Glass round, r11 (`design/docs/`, `design/kit/`, `design/r11/`)

One of its seven designs, Peek, was chosen on 2026-12-21; section 5a lists what belongs to its deep design.

| Document | Content | Standing |
|---|---|---|
| `design/docs/concepts/*.md` | The seven concepts: `harbor` (the base design, to be shown to the owner as "Base"), `pencil`, `sentence`, `transport`, `navigator`, `start`, `peek`. | record, with known errors: read `design/docs/concepts/README.md` first |
| `design/docs/SHELL-BRIEFS.md` | The instructions the builder of each of the six variants receives, word for word. They win over the concept notes. Run on 2026-12-14 for a first cut of each; what exists is in `design/docs/VARIANTS-AS-BUILT.md`. | generated; current |
| `design/docs/BASE-DESIGN.md` | The base design as built: the window's areas and sizes, the pages, six decisions taken while assembling it, how it was checked. | current (2026-12-14) |
| `design/docs/VARIANTS-AS-BUILT.md` | The six variants as they are on the canvas: layout, what works, what is not drawn, what the assistant changed, known small defects, and the names the screenshot tool uses. | current (2026-12-20) |
| `design/docs/PARTS-BRIEFS.md` | The instructions the builders of the shared parts receive, word for word. Run on 2026-12-14: all fourteen parts exist. | generated; current |
| `design/docs/concepts/_results.json` | The critic's verdict on the seven: required changes per concept, shared surfaces, lock screens, trading hours, overall. | record |
| `design/docs/PITCH-BRIEF.md` | The brief the concept designers worked from. | record |
| `design/docs/APP-KIT-SPEC.md` | The contract of the shared mock app that all seven designs wrap: state, actions, commands, parts, the nine rules, tests. | current, except its parts table (section 6), which was written before the parts existed and has errors: the parts' guides in `design/kit/app/guide/` are right |
| `design/docs/BUILD-RULES.md` | How a board is written, built, run and checked. | current |
| `design/kit/GLASS-KIT-SPEC.md` | The contract of the Liquid Glass style kit (classes, the menu and settings model). | current |
| `design/kit/GLASS-KIT.md` | The guide to the style kit for board builders. | current; copied on 2026-12-14 after the kit's job and after the assistant's hand corrections (Lock button, Settings row) |
| `design/kit/app/APP-KIT.md` | The guide to the shared mock app for the builders of parts and shells. | current; STATUS.md says whether the core's review had finished when it was copied |
| `design/kit/CHART-KIT-SPEC.md` | The contract of the chart-geometry kit and the interaction helpers. | current |
| `design/kit/CHART-KIT-REVIEW.md` | What the review of the chart kit found: 22 defects and 16 gaps, all but one (G9, which needs a render) re-run on 2026-12-14 against both versions, and what a board builder should do meanwhile. | record; the defects are open |
| `design/kit/ICONS-REVIEW.md` | What the review of the icon sprite found, checked against the current sprite's markup on 2026-12-14. | record |
| `design/kit/v11/DATA-KIT.md` | The guide to the shared mock data, version 1.1. | current |
| `design/kit/DATA-KIT-V11.md` | What version 1.1 was to change, and why. | record |
| `design/kit/DATA-KIT-SPEC.md` | The specification of mock data version 1.0. | background |
| `design/GLASS-BRIEF.md` | The brief of the earlier plan (nine boards by nine designers). | background |
| `kit/CHART-KIT.md`, `kit/DATA-KIT.md`, `kit/app/guide/*.md` | The guide to the chart kit was never written (use its specification and its review). The mock-data guide exists only for version 1.1, as `design/kit/v11/DATA-KIT.md`, until that version is put into use. The guides to the parts come when the parts exist. | to come |

## 5a. After r11: the style round r12 and the deep design of Peek, r13

| Document | Content | Standing |
|---|---|---|
| `design/docs/STYLES-R12.md` | The twelve playful style boards of canvas page r12 (2026-12-20 and 12-21): why, references, each style with its designer's report, the review of the first six. None was chosen. | record |
| `design/r12/CONTENT.md`, `design/r12/FORMAT.md`, `design/r12/CHART.md` | What every style board shows, how such a board is written and checked, and the K-line data of the second batch. | record |
| `r12/notes/*.txt`, `r12/page.json` | The Chinese notes of page r12 and its page description. | record |
| `design/r12/done/*.json`, `design/r12/review/*.json` | The designers' and reviewers' own reports. | record |
| `design/r13/PANEL.md` | **The specification of Peek's preview panel**: its regions, the twelve kinds of row and what each shows, the rules of placement and behaviour (R1 to R8), the project's fixed rules in short. | current |
| `design/r13/FORMAT.md` | How a board of page r13 is written, built and looked at. | current |
| `design/r13/done/*.json` | The reports of the Peek jobs (designers, checkers, builders, reviewer). | record, as they arrive |

## 6. Paths inside the `design/` documents

The documents under `design/` were written for people working inside the design working tree. A path such as `docs/HOURS-SPEC.md`, `kit/keel-data.js`, `src/G-Base.src.html`, `tools/kshot.js`, `project/...`, `shots/...`, `ref/...` or `wf/...` is relative to that tree.

- In this repository the same relative path under `design/` holds the file, **if it is a document**: `docs/HOURS-SPEC.md` is `design/docs/HOURS-SPEC.md`.
- STATUS.md and CANVAS.md use the same convention when they name a file of the working tree: `docs/APP-KIT-SPEC.md` is the working tree's file (copied here as `design/docs/APP-KIT-SPEC.md`), while `wf/seven-review.js`, `kit/app/t_core.js` and `kit/app/parts/` are files of the working tree that are not in this repository.
- `ib-audit/...` is `design/ib-audit/...`. Its originals are not inside the working tree but next to it, in `keel-work/ib-audit/`; the copy tool rewrote the references.
- A path marked `T`, or one that begins `src/shared/`, `src/main/` or `src/renderer/`, is a file of the owner's app Tape (`../tape`, beside this repository), not of this repository. `ARCH:n` is line n of Tape's `docs/ARCHITECTURE.md` at commit `89c321d` (SOURCES.md, section 2).
- `journal-extracts/...` is in `keel-work/` on the owner's Mac, not in the repository.
- Sources, kits, built boards, tools, screenshots and job scripts (`src/`, `kit/*.js`, `kit/*.css`, `kit/keel-icons.html`, `project/*.dc.html`, `tools/`, `shots/`, `wf/`) are not in the repository. CANVAS.md says where they are.
- `<design working tree>` and `keel-work/...` stand for folders on the owner's Mac outside the repository (CANVAS.md, section 2).
- Some captures named `.png` in older text exist only as `.jpg`; `design/ref/macos27/INDEX.md` says which.

## 7. Reading order

For a first visit: the repository's `README.md`, then STATUS, DECISIONS, `design/docs/FEATURE-SPEC.md`, `design/docs/HOURS-SPEC.md`, and the opening and sections 6 and 7 of `design/docs/IB-INTERFACES.md`. Read HISTORY before proposing a new direction: several have been tried and turned down.
