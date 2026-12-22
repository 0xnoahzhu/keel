# The design canvas and the working files

All of Keel's designs are clickable HTML mockups ("boards") on one design canvas. This page says where the canvas is, what is on it, where the files behind it live, and how a board gets from a source file to the canvas. The notes written next to the boards are in Chinese, for the owner; they stay on the canvas and are not in the repository.

## 1. The canvas

| | |
|---|---|
| Address | <https://claude.ai/artifact/Rf1bgYdGyHkhvqqwQ4ykcM> |
| Kind | A Claude artifact of the "design canvas" type. Private to the owner: opening it needs the owner's claude.ai sign-in. |
| Identifier (slug) | `c7a9f5a8-cfc7-402f-91db-41c8cbca61de`. The artifact tools take this identifier, not the address. |
| Title | Keel — SwiftUI design |
| Opens on | page r13 (since 2026-12-21 01:20) |
| Last changed by the assistant | 2026-12-21 09:07 Pacific time, as version `1797872852-daf8` (152 files: the index only; page r13 rearranged and its notes cut, section 4). Before it: 08:55 `1797872152-9553` (152 files: `Q-Peek` with every order type and the icon's mark, `Q-L6-Stock`, `Q-L6-Axis`, and the index), 08:41 `1797871299-ba55` (152 files: `Q-A-Add` and the index), 08:33 `1797870834-cb87` (151 files: `Q-L6-List` and the index), 07:37 `1797867451-67bc` (`Q-Peek` with the one lock screen, and the index), 07:31 `1797867096-6e8a` (`Q-T-Window` with every order type, and the index), 07:17 `1797866226-09d6` (150 files: `Q-Icons3` and the index). Before them: 06:03 `1797861798-f332` (149 files: `Q-Icons2` and the index), 05:59 `1797861545-9a52` (148 files: the repaired `Q-L6-Stock` and `Q-L6-Axis`, and the index), 05:48 `1797860922-72c9` (148 files: the order-window prototype `Q-Peek`, the eleven `Q-P-*` boards rebuilt from the shared files, and the index), 04:55 `1797857753-8751` (148 files: `Q-L6-Stock`, `Q-Icons` and the index), 04:46 `1797857186-4106` (146 files: `Q-L6-Axis` and the index), 04:12 `1797855145-eeca` (22 boards rebuilt with the corrected mock data, notes updated). Before them: 03:50 `1797853826-b2e7` (section 2 of r13, lock round 5: `Q-L5-Chart`, `-Side`, `-Quiet`), 03:45 `1797853532-b968` (section 4 of r13, the three order ways `Q-T-Window`, `-Panel`, `-Bar`), 03:40 `1797853249-f10c` (the preview panel's stepper removed: the eleven previews, the three drawings, `Q-Peek`), 03:30 `1797852617-7eeb` (section 5 of r13, the eleven previews, and the index). Before them: 03:21 `1797852073-e6d8` (the prototype `Q-Peek` with the toolbar divided at the drawer; `Q-L4-Glass` moved to the last section, not taken). Before it: 03:03 `1797850999-bf61` (lock screens round 4, design A `Q-L4-Glass`, in section 2 of r13; the six lock boards of round 2 moved to a new last section 4). Before it: 02:03 `1797847428-1b0f` (the repaired prototype `Q-Peek` as section 3 of r13). Before it: 01:27 `1797845257-2565` (six lock boards `Q-Lock-…` on r13), 01:20 `1797844802-24a4` (page r13 with three boards of the preview panel; r12's title and first note say that no style was chosen; the canvas opens on r13), 00:22 `1797841348-0711` (the last two boards of the second style batch on r12, `F-PixelTrade` and `F-Terminal`), 00:14 `1797840861-a7ea` (four boards of the second batch), 2026-12-20 23:56 `1797839781-fa6e` (repairs after the review of the first six), 23:30 `1797838247-356d` and 23:26 `1797837966-b096` (page r12 with the first six styles), 22:11 `1797833481-7824` (r11: page tabs run the same command as their keys). The canvas also makes versions of its own; they are not edits of the owner. |
| Versions the assistant did not make | The canvas makes versions of its own. Seen so far: `1797236796-1f83` (12-14 00:26), `1797302599-1e25` (12-14 18:43), `1797336304-2153` (12-15 04:05) and `1797827652-7df0` (12-20, one second after a change by the assistant). Each time the canvas's own files were unchanged where they were compared (the index file by hash; on 12-14 the eight files sent last). The likely cause is that the canvas type's files were updated: its runtime file grew from 222,846 to 229,157 bytes between 2026-12-13 20:34 and 12-14 00:45, and to 232,161 bytes by 12-20 20:52 (section 3). A change sent with the assistant's last version as its base was still accepted after such a version. Again on 2026-12-21 at 00:15:06 (`1797840906-38e3`), 45 seconds after an update by the assistant: every design file was identical to the local copy afterwards, and the runtime file had grown to 233,266 bytes. Twice more that night: `1797842935-a1dc` (00:48:55) and `1797844673-c1c9` (01:17:53). After each the index file had the checksum of the assistant's copy; after the first, all 116 boards were compared by checksum with the working tree (two differed, both through the assistant's own local rebuilds: `G-Hours`, rebuilt on 12-21 to test the build tool, and `G-Lock-Glass`, changed locally on 12-13 after it was sent); the runtime file was unchanged. So these two versions changed nothing that could be compared, and what they are is not known. A fourth on 2026-12-21: `1797846867-c162` (01:54:27); the assistant's 02:03 update was applied over it (the tool reported it as `appliedOver`) and nothing was compared that time. Two more that night, 02:28 `1797848931-3d57` and 02:59 `1797850740-d646`; at 03:03 the file list showed the index and `Q-Peek` with the sizes and checksums of the assistant's version of 02:03, so nothing comparable had changed. On 2026-12-21 at about 07:23 `1797866579-3df9` and at about 08:56 `1797872184-a2a4`: each appeared between two of the assistant's updates; the assistant does not know what made them, and its next update was accepted on top of each. Nothing was compared. |
| Files of its own | 152 since 2026-12-21 08:41: 151 built boards and `project/canvas.json` (151 at 08:33, 150 at 07:17, 149 at 06:03, 148 at 04:55, 145 at 04:12, 105 on 2026-12-20). The index in the working tree (written 09:05) places 150 of the boards; `S-ReviewSheet` is still on the canvas but not placed on a page. The canvas type's own files (the runtime, the canvas application, its instructions, a file named SKILL.md) come on top and cannot be changed. |

A canvas has pages; a page holds boards (each board is one HTML file, usually 1440 × 900) and notes (titles and sticky notes). The notes addressed to the owner are in Chinese; text inside the mockups is English, as the app's would be.

### Pages

| Page | Name | Boards | What it is | Standing |
|---|---|---:|---|---|
| r1 | Round 1 · Styles | 8 | Four looks (A Graphite, B Paper, C Harbor, D Terminal), each light and dark | Palettes kept |
| r2 | Round 2 · Colors | 10 | Five more palettes (E Dusk, F Mist, G Midnight, H Linen, I Mono) | Kept |
| r3 | Round 3 · Colors | 12 | Six more palettes (J Arctic, K Charcoal, L Pine, M Olive, N Sepia, O Contrast) | Kept; colours declared final |
| r4 | Interaction models | 6 | Five ways of working (P1 to P5) and the shared order review sheet | Superseded by r6 |
| r5 | Keel concepts v1 | 6 | Concepts that imitated the reference apps | Rejected |
| r6 | Keel · workflow-first | 14 | Portfolio, Trade, Charts, Options, Notifications, Settings, Lock, toolbar, icon studies, a glass comparison | **The approved feature set** |
| r7 | Keel · journey concepts | 8 | Eight products with different user journeys | Rejected: the owner wanted the same features in new layouts |
| r8 | Keel · workflow-first variants | 10 | The r6 features in ten different layouts | No choice made |
| r9 | Keel · square corners | 11 | The r6 set with square corners | No decision |
| r10 | Keel · app icon (Tape style) | 3 | Icon studies in the style of Tape's icon | None chosen |
| r11 | Keel · Liquid Glass (macOS 27) | 15 | The current round. From the top: the seven designs (`G-Base`, `G-Pencil`, `G-Sentence`, `G-Transport`, `G-Navigator`, `G-Start`, `G-Peek`), each with a note above it, a blue note of steps to try and a grey side note; then `G-Kit` under the title "Look preview · Liquid Glass (macOS 27)", a preview of the look and not one of the seven; then the Trading hours study board `G-Hours` and the six lock designs | All seven designs are up as first cuts (2026-12-20). **On 2026-12-21 the owner chose `G-Peek`** (DECISIONS.md, section 2.12) |
| r12 | Keel · Playful styles (style studies) | 12 | Asked for on 2026-12-20 ("cute and fun"): six home pages in six styles (`F-Expressive`, `F-Clay`, `F-Pop`, `F-Pixel`, `F-Sketch`, `F-Candy`), then the pixel style's Trade page with a K-line (`F-PixelTrade`) and five more styles with a K-line on the home page (`F-Terminal`, `F-BlueScreen`, `F-OneBit`, `F-Flap`, `F-Neon`). `design/docs/STYLES-R12.md` | **None chosen** (2026-12-21) |
| r13 | Keel · Peek (in depth) | 35 | The deep design of the chosen design: boards `Q-…`. On the canvas since 2026-12-21 01:20; the canvas opens on this page. Since 09:07 eight sections, titled ① to ⑧ on the page, and 16 notes (a title, a short overview, eight section titles, six board notes from `r13/short/`). ① at y 0, the two boards the owner is asked to look at: `Q-A-Add` (alerts) at (0, 0) and `Q-L6-List` (the lock screen's new stock menu) at (2240, 0). ② the prototype `Q-Peek` at (0, 1500): since 08:55 with every order type, the option ticket and the one lock screen with the icon's mark. ③ at y 2940: the three ways of entering an order (`Q-T-Window`, since 07:31 with 18 stock and 10 option types; `-Panel`, `-Bar`). ④ at (0, 4440): `Q-L6-Stock`, the lock screen as it is now (old menu). ⑤ from y 5940: eleven previews (`Q-P-Position` and ten other kinds; `Q-P-Ticket` stays off). ⑥ icons: `Q-Icons3` (1900 x 1215) at (0, 10040), `Q-Icons2` at (0, 11460), `Q-Icons` at (0, 12880). ⑦ at y 14560: the three drawings of the preview panel (`Q-P-Position-a`, `-b`, `-c`). ⑧ from y 15780: eleven earlier lock screens kept for comparison (`Q-Lock-Peek`, `-Keel`, `-Chart`, `-Candle`, `-Tiles`, `-Eye` of round 2, `Q-L4-Glass`, `Q-L5-Side`, `-Quiet`, `-Chart`, `Q-L6-Axis`) | In progress. The owner chose the order way A at 04:13, kept the lock chart's last-price tag at 05:15, decided the icon concept at 07:23 ("Refinement 1"), one lock screen at 06:55 and a fixed stock list at 07:46. The lock menu `Q-L6-List` and the alerts board `Q-A-Add` wait for the owner's view (STATUS.md) |

### Board file names

| Prefix | Round |
|---|---|
| `Main`, `<Palette>-Light`, `<Palette>-Dark` | r1 to r3 |
| `P1-` to `P5-`, `ReviewSheet` | r4 |
| `K-` | r5 |
| `N-` | r6 and r10 |
| `J-` | r7 |
| `V-` | r8 |
| `S-` | r9 |
| `G-` | r11 |
| `F-` | r12 (`F-Template` is the designers' starting file and is never sent) |
| `Q-` | r13: `Q-Peek` is the interactive prototype (a copy of `G-Peek`, developed further); `Q-P-<Kind>` are design sheets of the preview panel; `Q-T-<Way>` are copies of the prototype with a way of entering an order; `Q-Lock-`, `Q-L4-`, `Q-L5-` and `Q-L6-` are lock screens of rounds 2, 4, 5 and 6 (`Q-L3-` sources were never finished; `Q-L6-Last` was dropped before it was sent and is kept in `tmp/l6-last/`); `Q-L6-List` is the lock screen with the stock menu of #174 (a board of its own, built from a frozen copy, not yet merged into `Q-L6-Stock`); `Q-A-` boards are the alerts design (`Q-A-Add`); `Q-Icons` is the board of icon round 2, `Q-Icons2` the board of icon round 3, `Q-Icons3` the refinement of C1 |
| `ZZ-`, `GK-` | scratch and test boards of the working tree. They are never published (for example `ZZ-Icons3v`, the stopped vector sketches of icon round 3, and `ZZ-L6-Stock-0750`, the lock board frozen at 07:50 as the reference of `Q-L6-List`). |

## 2. Where the files are

Three places hold material, and all three survive a restart of the Mac. The session's temporary folder (described below the table) does not.

| Place | What is there |
|---|---|
| **The canvas** (above) | Every published board as a built file, and `project/canvas.json` (pages, boards, notes). It is the source of truth for what the owner sees. |
| **The design working tree**: `~/.claude/projects/-Users-<user>-GitHub-keel/keel-work/keel-canvas` | Everything the boards are made from: sources, shared kits, tools, specifications, reference captures, screenshots. About 140 MB on 2026-12-13, about 115 MB of it screenshots. |
| **This repository** | The record: `docs/` and a copy of the working tree's documents under `design/`. No board sources, kits or tools (see section 7). |

The session's temporary folder does not survive: macOS empties it from time to time and at a restart (it happened twice, before 2026-12-13 and between 2026-12-14 and 12-20). Never keep the only copy of anything there (this happened once; see HISTORY.md). To make it usable again:

1. The link: `ln -s ~/.claude/projects/-Users-<user>-GitHub-keel/keel-work/keel-canvas <temporary folder>/keel-canvas`.
2. The staging folder for sending files to the canvas: `mkdir -p <temporary folder>/publish/project` (section 5).
3. The preview servers, each in the working tree, left running in the background: `node tools/serve.js` (port 8765, the oldest runtime copy), and one per newer runtime copy, `KEEL_PORT=8767 KEEL_RUNTIME=<keel-work>/artifact-cache/artifact-type/dc-runtime.2026-12-20.js node tools/serve.js` (section 3). The screenshot tool takes the same `KEEL_PORT`.

Next to the working tree, in the same `keel-work` folder:

| Folder | Content |
|---|---|
| `artifact-cache/` | The canvas runtime (`dc-runtime.js`, plus the dated copies of 2026-12-13 and 2026-12-14, section 3) and a few files fetched from the canvas |
| `ib-api-docs/` | A local copy of IBKR's API documentation (not in this repository: see SOURCES.md) |
| `ib-audit/` | The interface audit: part files, results, inventory, checklists, extracts |
| `research-sessions/` | Pages fetched for the trading-hours research |
| `journal-extracts/` | Saved journals of the earlier background jobs: full results for Apple's rules, IB capabilities, the chart and UI kits and the icons; only start records for the concepts, the data kit and the first glass kit |
| `tools-ibdocs/` | `mirror.py`, which rebuilds the copy of IBKR's documentation |
| `record/` | The owner-message log and the session summaries this record was written from; the copies of the four hand-written documents saved before each record update (`before-1221g/`, `-h/`, `-i/`, `-j/`) |
| `recovery/` | The scripts that rebuilt the working tree after it was lost, and the recovered reference images |
| `icons-agy/` | The icon pictures: the briefs and `README.md`, round 1's folders at the top level (`probe/`, `candles/`, `order/` and others), one folder per later round (`t2/` round 2; `t3/` the three agy drafts of round 3; `t3n/` round 3 as shown, with `cut/`, sheets, `curator.json`, `check.json`; `t3v/` the stopped vector sketches; `c1r/` the refinement of C1, with `curator.json`, `check.json`, `geometry.json`; `chosen/` the chosen pair "Refinement 1" with a README: two cut-outs, a size set from 512 to 16 px, the drawn pictures, `icon-layers.svg`), the helpers in `tools/` and the image log `nb3-calls.log` (64 calls, all ok, on 2026-12-21 at 09:10) |

### How icon pictures are made

- **agy, until 2026-12-22.** The owner on that day: "Do not use agy any more". Before: agy, the Antigravity command-line tool, draws with its own image generator (Nano Banana). Its brief names neither the app, the owner nor any path, and it runs only in a neutral scratch folder. Its image quota is separate from its text quota and is not shown by its usage command; on 2026-12-21 it ran out at about 05:12.
- **The helper.** Since 2026-12-21 (owner's #165) `keel-work/icons-agy/tools/nb3.py` draws one picture per call through Google's Gemini API with the model `gemini-nano-banana-3`, the model agy's image tool uses. It reads the owner's key from a private file outside the repository and outside what the copy tool reads; the key is never printed, copied or written into any document, note, board, prompt or memory note, and anyone using the helper must not read the key file. It stops after 90 successful pictures in all and writes one line per call (time, ok or fail, model, picture) into `keel-work/icons-agy/nb3-calls.log`. The prompts describe pictures only. Pictures are billed to the owner's key; the price is not known to the assistant.
- **After drawing.** The pictures are judged at small sizes and cut out (`keel-work/icons-agy/tools/iconprep.py` makes strips at 256, 64, 32 and 16 px and crops; the curator of round 3 made its cut-outs in its own way, described in `keel-work/icons-agy/t3n/curator.json`), put on a board with a mock Dock, and checked by an assistant that did not draw them. They are concept art: the chosen icon is rebuilt in the macOS 27 layered format. Since 2026-12-21 07:23 the concept is chosen ("Refinement 1", `keel-work/icons-agy/chosen/`); a flat mark drawn from its four candlesticks (an inline SVG, made by job `keel-proto-merge2`, `design/r13/done/merge2-mark.json`) stands in for the app's mark on the lock screen, and the 128 px cut-outs show in the About window.

### Layout of the working tree

| Path | Content |
|---|---|
| `docs/` | Specifications and research (copied to `design/docs/` here) |
| `kit/` | Shared material pasted into every board: mock data `keel-data.js` (KD), chart geometry `keel-chart.js` (KC), interaction helpers `keel-ui.js` (KU), styles `keel-glass.css` and the menu and settings model `keel-glass.js` (KG), the icon sprite `keel-icons.html`, their tests `t_*.js`, their specifications |
| `kit/v11/` | A staging folder: mock data version 1.1 with the matching chart and interaction helpers and their tests. Tested, waiting to replace the files in `kit/`. |
| `kit/app/` | The shared mock app: `core.js` (KA) and `parts/<name>.{html,css,js}` |
| `src/` | One source file per board: `<Board>.src.html` |
| `project/` | Built boards `<Board>.dc.html` and `canvas.json`: the r11 boards, the style kit's reference board `G-Kit`, scratch and test boards (`ZZ-*`, `GK-*`), and three older boards fetched back from the canvas (`Main`, `V-Columns`, `V-Sidebar`). The other built files of r1 to r10 exist only on the canvas. |
| `tools/` | `kbuild.js`, `kshot.js`, `serve.js`, `kpage.py`, `klock.py`, `ksheet.py`, `wfcheck.js`, `repo-sync.py`, `repo-check.py`, `palettes-export.js`, `briefs-export.js`, and older versions kept beside them (`kbuild.v1.js`, `kpage.v1.py`, `repo-sync.v1.py`) |
| `mockdesk.js` (in the root) | Runs a built board's script in node against a stand-in for the canvas runtime, for checks of logic without a browser |
| `wf/` | Scripts of the background jobs that build and review kits, parts and boards |
| `r11/page.json` | The description of page r11: sections, boards, Chinese notes |
| `ref/macos27/` | The real macOS 27 captures (copied to `design/ref/macos27/` here) |
| `ref/old-lock-r8.png` | The lock state of the r8 boards, the screen the lock specification was written against (copied to `design/ref/`) |
| `shots/` | Screenshots taken while checking boards |

## 3. From source to board

The rules are in `design/docs/BUILD-RULES.md`. In short:

1. Write `src/<Board>.src.html`. It is an HTML template with `{{holes}}` plus one script class whose `renderVals()` returns everything the template shows. Placeholders pull in the shared kits and parts.
2. Build it: `node tools/kbuild.js <Board>` writes `project/<Board>.dc.html` with the kits pasted in, checks the tags, and warns when the file passes 900 KB.
3. Run it: `node tools/kshot.js <Board> --do '<steps>'` loads the board in headless Chrome with the real canvas runtime and performs real mouse and keyboard events: click, right-click, drag, type, keys, screenshots (whole or zoomed), and an audit for clipped or overlapping text and for click targets that are too small. Screenshots go to `shots/`. The preview server it needs is `node tools/serve.js` (127.0.0.1:8765).
4. Look at the screenshots. A board is not done until it has been operated and looked at, in dark and in light.

What the tools need, and their options:

- **The canvas runtime.** `tools/serve.js` serves the working tree on 127.0.0.1:8765 and answers `/project/support.js` with the real runtime, `keel-work/artifact-cache/artifact-type/dc-runtime.js`. The copy in that file was fetched from the canvas on 2026-12-13 at 20:34 Pacific time (222,846 bytes, runtime contract 0.2.47, with React 18.3.1 inside); an earlier copy had been fetched on 2026-12-06. A newer runtime was fetched on 2026-12-14 at 01:01 (229,157 bytes, sha256 starting `473b208b`, the same hash the canvas lists for `artifact-type/dc-runtime.js`). Both are kept in the same folder as `dc-runtime.2026-12-13.js` and `dc-runtime.2026-12-14.js`; `dc-runtime.js` is still the older one. `tools/serve.js` takes the environment variables `KEEL_RUNTIME` (a file to serve as the runtime) and `KEEL_PORT`; a second preview server on port 8766 serves the newer runtime. On 2026-12-14 three boards were rendered under both runtimes: `G-Hours` and `G-Kit` were identical pixel for pixel, and `G-Lock-Glass` differed in 2 pixels of the moving clock. A click and typed keys worked under the newer runtime with a clean console. The other boards were not compared. **On 2026-12-20 at 20:52 the canvas served a third runtime** (232,161 bytes, sha256 starting `69fb41f3`; the type's instructions name contract 0.2.47). It is kept as `dc-runtime.2026-12-20.js`, and a third preview server on port 8767 serves it. All seven designs and the boards `G-Kit`, `G-Hours`, `G-Lock-Glass` and `G-Lock-Plain` were operated under it (launch, each design's own idea, an order through the review sheet, Charts): the same results as under the older copies, no console errors. The type's instructions (the file SKILL.md on the canvas) were fetched the same day and are kept as `artifact-cache/SKILL.2026-12-20.md`; the index format and the way of sending files are as this page describes them. **On 2026-12-21 at 00:23 a fourth runtime** was fetched (233,266 bytes, sha256 starting `ed5f8176`), kept as `dc-runtime.2026-12-21.js` and served on port 8768. Run under it so far: the six style boards of the first batch and `G-Peek`, with a clean console. **Check the runtime's size at the start of a session** (the file list of the canvas gives it) and fetch it again when it differs from the newest copy.
- **The browser.** `tools/kshot.js` drives an installed Google Chrome without a window. The environment variable `CHROME` sets another path to it, `KEEL_PORT` another port.
- **Build options.** `node tools/kbuild.js <Board> [...]`; `--all` builds every source; `--parts` lists the shared parts; `--kit <folder>` takes kit files from that folder first (the published `G-Hours` was built with `--kit kit/v11`); `--suffix -a` writes `project/<Board>-a.dc.html`; `--only a,b,c` pastes only the named parts, for building while other parts are unfinished.
- **Node and python only.** Building and checking use node (version 26 on the owner's Mac), python3 and headless Chrome. No native program is compiled or run (DECISIONS.md, rule 1).

Boards for r11 are not written one by one. They wrap a shared mock app (`design/docs/APP-KIT-SPEC.md`): the same state, actions and parts in seven different shells.

The lock boards are generated: `python3 tools/klock.py` writes the six `G-Lock-*` sources from one template and builds them.

### Putting mock data version 1.1 into use

Version 1.1 of the mock data and the matching chart and interaction helpers sit in `kit/v11/`, tested but not yet copied into `kit/`. To promote them: wait until no background job is reading `kit/`; keep the current files as backups; copy `kit/v11/keel-data.js`, `t_data.js`, `DATA-KIT.md`, `keel-chart.js`, `t_chart.js`, `keel-ui.js` and `t_ui.js` into `kit/`; run every test (`node kit/t_data.js`, `kit/t_chart.js`, `kit/t_ui.js`, `kit/t_glass.js`, `kit/app/t_core.js`); rebuild every r11 board; operate and look at each again; publish. Two things to correct on the way: the mock data's check for the two Early choices (`design/docs/HOURS-SPEC.md` now gates both on the Gateway's version; version 1.1 gates only Early + Day; version 1.0 has no Early choices), and the chart kit's known defects (`design/kit/CHART-KIT-REVIEW.md`).

Since 2026-12-21 (job `keel-kd-switch`, finished 04:09) `kit/v11/keel-data.js` is the copy with the corrected day figures (the file before it is `kit/v11/keel-data.before-kdfix.js`; STATUS.md, jobs table). The 23 boards rebuilt by that job build from it. `kit/keel-data.js` is still version 1.0.

### Background jobs

Larger pieces (a kit, the app core, a group of parts, a review) are not written in the main conversation. They run as background jobs: a script in `wf/` starts several assistant agents, each with a written brief, usually in the order build, attack (independent reviewers try to break the result), fix. The assistant's tool for this is called Workflow. What a later session needs to know:

- **Starting one.** The assistant passes the script's path to the Workflow tool. Check the script first with `node tools/wfcheck.js wf/<name>.js` (syntax only).
- **Limits used so far.** Fewer than ten agents per job, at most eight at once, and a cheaper model for agents whose brief is precise.
- **Where the results go.** Each job writes a journal, one JSON line per event; lines of type "result" hold an agent's full report: `~/.claude/projects/-Users-<user>-GitHub-keel/<session id>/subagents/workflows/<run id>/journal.jsonl`. The files an agent wrote are in the working tree. Extracts of older journals are in `keel-work/journal-extracts/`.
- **Resuming.** A stopped job can be continued only inside the session that started it. A later session starts the script again; the script then redoes its work, so read what is already in the working tree first.
- **Which scripts are current.** `wf/seven-review.js` (seven reviewers, one per design on r11, who only look; started 2026-12-20). Finished and kept for their briefs: `wf/app-core.js` (the shared app core and its review and fix pass), `wf/base-parts.js` (the fourteen shared parts), `wf/shells2.js` (the first cut of each of the six variants; two builders finished, four were cut off and the assistant finished their boards), `wf/glass-kit.js` (the style kit), `wf/record-verify.js` (readers who check this record). Written and never run: `wf/kit-fix.js` (the chart kit's open defects and the Early gating in the mock data). Cut off without a result: `wf/base-review.js`. The briefs inside the parts and variants scripts are exported to `design/docs/PARTS-BRIEFS.md` and `design/docs/SHELL-BRIEFS.md` by `node tools/briefs-export.js`. The part builders' reports are kept in `wf/base-parts.reports.md`. The other scripts in `wf/` belong to finished or abandoned steps.
- **The usage limit.** Twice (2026-12-06 and 2026-12-14) the assistant's weekly limit ran out while several large jobs ran at once; every agent stopped where it was and the session could not continue for days. Since then: one job at a time, at most about seven agents, each with a narrow brief; the assistant reads the account's usage before starting one; and a job's agents write nothing that would be lost if they stop (builders write marker files, reviewers change no file).
- **Jobs in stages, with marker files (since 2026-12-14).** After the owner said that hours had passed without a design to look at, a job no longer runs to completion before anything is shown. A builder first makes the smallest showable result and writes a marker file (`kit/app/parts/<part>.ready`, `src/G-<Name>.ready`) that says in a few lines what works; the assistant is told when a marker appears, checks the board by operating it and publishes it; the rest of the brief follows afterwards.
- **Building a full design while its parts are still changing.** `zsh tools/gbase.sh snap` copies the core and the parts to `kit/app-snap/cur` (a frozen copy) and builds `G-Base` from it; `zsh tools/gshell.sh <Board>` builds any design from that copy, with mock data 1.1 and only the parts that have a marker. Since 2026-12-21 the Peek prototype builds from a copy of its own, `kit/app-snap/peek`, with `zsh tools/qshell.sh Q-Peek`: changes made for Peek leave the seven boards of r11 as they are. Since 2026-12-21 04:20 that copy is the order-window version (a copy of `kit/app-snap/peek-t-window`) and `src/Q-Peek.src.html` a copy of `src/Q-T-Window.src.html`; the drawer version is kept as `kit/app-snap/peek-drawer` (STATUS.md, jobs table). The common base for merging work done on `kit/app-snap/peek-t-window` into the prototype is `tmp/a-base/`. Since 2026-12-21 05:43 the content of each kind of preview lives once in `r13/kinds/<kind>.js` and serves both its `Q-P-*` board and the prototype. The lock boards of round 6 have kit copies of their own (`kit/app-snap/peek-l6-axis`, `peek-l6-stock`), and their candles are drawn at build time by `r13/lock6-axis-gen.py` and `r13/lock6-stock-gen.py` (copies of `tmp/l6gen.py` and `tmp/l6stock.py`; the second writes the mock bars to `tmp/l6bars.json` itself; the four rebuild steps are in `design/r13/LOCK6-REVIEW.md`). Since 2026-12-21 07:31 the prototype's lock parts are byte-identical copies of `kit/app-snap/peek-l6-stock/parts` (`lock.*`, `redact.*`; job `keel-lock-one`), so a change to the lock is made through the generators and copied over; the steps are in `design/r13/done/merge2-mark.json` ("rebuild"). Since 08:55 the generators also write the flat mark. A plain `node tools/kbuild.js <Board>` takes the files as they are that second.
- **Two jobs never write the same generator files (since 2026-12-21).** When a second job has to change files that a running job is changing, it works from a frozen copy into new file names and marks its change for a later merge. Example: `keel-lock-list` built `Q-L6-List` from `tmp/l6list/base/` (frozen at 07:52) with `tmp/l6list/gen.py`, its changes in blocks marked `# list:`, while `keel-proto-merge2` changed `tmp/l6gen.py` and `tmp/l6stock.py`; the merge into the real generator waits for the owner.
- **Notes written by assistants are rewritten by the lead before they go on the canvas** (since 2026-12-21): owner sentences only word for word, design choices marked as the assistants' own, and who checked what.
- **Rule 1 applies to every job.** The briefs of the current scripts carry the mockup-only rule; two older scripts (`wf/data-v11.js`, `wf/concepts.js`) do not state it and must not be reused as they are. The job that compiled a native reference program on 2026-12-06 is not in `wf/` and must not be rebuilt.

STATUS.md says which jobs were running when it was last written and how to tell whether each one finished.

## 4. Putting boards on a page

`python3 r11/add-base.py` puts the base design at the top of page r11 and `python3 r11/add-variant.py <key>` puts one variant in its fixed place under it (pencil, sentence, transport, navigator, start, peek); both read their Chinese texts from files (`r11/base-sticky.txt`, `r11/base-missing.txt`, `r11/v/<key>.note.txt`, `.sticky.txt`, `.side.txt`) and only rewrite `r11/page.json`. Then:

`python3 tools/kpage.py r11/page.json` reads the page description and writes the boards, their positions, the title and the sticky notes into `project/canvas.json`. It can be run again at any time; it refuses a board file that does not exist. Since 2026-12-20 a board in the page description may carry `slot` (its fixed place in the section's grid, so that a board added later moves no other board) and a section `minRows` (rows kept free for boards still being drawn). Pages r12 and r13 are not written by hand: `python3 r12/mkpage.py` (and `r13/mkpage.py`) builds the page description from the notes in `r12/notes/` and runs `kpage.py`. `r13/mkpage.py` writes only `r13/page.json` (run `python3 tools/kpage.py r13/page.json` after it, then the measuring script, then `kpage.py` once more so that the measured note heights are used). It places a board when both its built file and its note exist, takes a grey note for a section from `r13/notes/_sec<N>.note.txt`, and gives such a section more room above its boards (`titleSpace`). Two settings at its top: `MERGE` names the sections whose boards get one note beside each (the board's note and its `.side.txt` note joined; on 2026-12-21 at 06:02 still `_sec2`, `_sec4` and `_secR`, whose boards are 1440 wide); `MINROWS` keeps rows free in a section for boards still being drawn (empty at 06:02, so each section takes the rows its boards need). Since 2026-12-21 07:15 a note file placed in `r13/notes-hold/` replaces the note of the same name at build time: the canvas keeps the note that matches the board it shows while that board is being rebuilt, and the file is deleted when the new board goes up (`r13/notes-hold/README.txt`). Since 09:04 `SECTIONS` starts with a section `_secNew` for the boards the owner is asked to look at (`Q-A-Add`, `Q-L6-List`), followed by `_sec3`, `_sec4`, `_sec2`, `_sec5`, `_sec6`, `_sec1`, `_secR` (shown as ① to ⑧). **While the folder `r13/short/` exists, the page shows only its notes**: a board without a file there gets no note, and section notes and side notes are left out; the long notes stay in `r13/notes/` as the record (`r13/short/README.txt`). This answers the owner's #175 (DECISIONS.md, section 1): what the owner is asked to look at sits in the first row; a canvas note is a title and a few lines; lists of what was checked stay off the canvas, in `r13/notes/` and in this repository.

`canvas.json` has this shape: `v`, `createdOnFiles`, `title`, `launch` (view and page), `pages` (`id`, `name`), `boards` (per file: `x`, `y`, `w`, `h`, `title`, `page`, `is_interactive`), `order`, `notes` (title notes with `kind` and `maxW`; sticky notes with `fill` blue or gray and `w`), `designSystems` (empty). Boards of page r1 carry no `page` value.

## 5. Publishing

"Publishing" on this page means sending files to the canvas. The canvas stays private to the owner; nothing is shared with anyone by it. **In messages to the owner say that the canvas was updated, or that something was put on the canvas, not that it was published**: the tool that sends the files asks for this, because people read "published" as "shared with others".

It goes through the Claude artifact tools, in this order:

1. List the canvas's files and read the **live version** from the answer. A version number remembered from earlier may be stale. The same answer gives the size of the canvas's runtime (section 3).
2. Copy the files to send into a plain folder (`<session temporary folder>/publish/project/`). The tool refuses files from the durable `keel-work` folder and files reached through the link to it.
3. Send the changed boards together with `project/canvas.json`, as a patch on the live version. Send the index only when the page's layout or notes changed.
4. Never send `ZZ-*` or `GK-*` boards, nor the review copies `G-Base-ref` and `G-Base-rev`.
5. Before the first change of a session, read the type's instructions (the file SKILL.md in the canvas's file list): they say how the index and the board files must look, and they change with the canvas type.

Sending changes what the owner sees at once. It is done when a board has been checked, and early: a finished board goes up without waiting for the others.

## 6. What can and cannot be checked

- Checked locally: every board, with the real runtime, by operating it and reading screenshots.
- Checked locally since 2026-12-20: the whole canvas page, drawn by the canvas's own program in its view-only state (section 9). The notes' sizes and positions are measured there, so they are no longer estimates.
- Not checkable: the hosted canvas as the owner sees it (it needs the owner's sign-in, and the assistant does not sign in), which includes the owner's editable state; and whether the browser or the Claude app takes a ⌘ shortcut before the board gets it.
- Every report to the owner says which of these a statement rests on.

**How a board is operated on the canvas** (found on the locally drawn page with the canvas's program of 2026-12-20; the notes on page r11 say this to the owner in Chinese):

- A board that is not playing does not react: a click on it only selects elements (blue outlines). The ▷ Play button on the board's name strip starts it; ⤢ opens the board alone in the whole window (← "Back to canvas" returns); ↺ "Reset prototype" puts the board back to its launch state.
- While it plays, clicks, double-clicks, right-clicks (the board's own menu shows), hovering, the wheel, dragging and every key reach the board. Forty key combinations were tried on Base; the canvas itself reacted to none of them except Esc.
- **Esc reaches the board and also stops the play.** The board keeps its state and continues from it when Play is pressed again. A board cannot prevent this (tried: preventDefault, stopping the event at several levels, focus in a field of the board). So every step in the notes closes things with a button, not with Esc.

## 7. Keeping this repository current

Three documents under `design/docs/` are generated in the working tree and have to be refreshed there first when their source changes: `node tools/palettes-export.js` writes the working tree's `docs/PALETTES.md` from the board `Main`, and `node tools/briefs-export.js` writes the working tree's `docs/SHELL-BRIEFS.md` and `docs/PARTS-BRIEFS.md` from the job scripts.

`python3 tools/repo-sync.py`, run in the design working tree, copies the documents into `design/` and regenerates `docs/OWNER-MESSAGES.md`, `design/MANIFEST.md` and the two generated files in `design/ib-audit/`. In the copies it replaces machine-specific paths and points references to the audit files at their copies in the repository. Before it writes anything it scans every text it is about to write for a home-folder path, an email address, the user's short name, an account number or an API key (since 2026-12-21 05:37: Google-style keys and one other common token form); on a hit it writes nothing and exits with an error. Afterwards it scans every text file of the repository the same way, the hand-written ones included. `--check` does all of this without writing. The other files under `docs/` are written by hand and are updated at milestones, `STATUS.md` first.

`python3 tools/repo-check.py`, run after the copy, looks up every path that the hand-written documents name (in the repository, in the working tree, in `keel-work/` and, for Tape's files, in the Tape repository, which it only reads) and lists those it cannot find.

The owner-message log is rebuilt in two steps: `python3 keel-work/record/extract-owner-messages.py <session record> keel-work/record/owner-messages.json` reads the session record, then `repo-sync.py` turns that file into `docs/OWNER-MESSAGES.md`. The extract replaces email addresses by "<email removed>" and, since 2026-12-21 05:37, API keys and tokens by "<key removed>", so a key the owner pastes in chat never reaches the record (#165 is quoted that way). Quote such a message only from the extract.

An extra scan after each copy, run in the repository: `grep -rIlE "AIza[0-9A-Za-z_-]{20,}" . | wc -l` must print 0. If it does not, name the files (never their matching lines) and stop.

Not copied, on purpose: board sources, kits, tools, background-job scripts and screenshots (so also `r13/alerts/`, with the alert readers' and designers' reports and the board's parts, `r13/short/`, `r13/notes-hold/` and the generators `r13/*.py`; they stay in the working tree) (the request was for documents, and the project is in its prototype phase), and third-party text (SOURCES.md).

## 8. If the working tree is lost

- Published boards can be fetched again from the canvas, file by file: the artifact tools list the canvas's files with sizes and hashes and can save any of them to disk, the runtime `artifact-type/dc-runtime.js` included. That gives the built boards, not their sources.
- If the owner's sign-in is needed (the canvas is private), the assistant asks the owner to open it; it never signs in itself.
- `keel-work/recovery/` holds the scripts that rebuilt the tree once, from the session records, by replaying the recorded file operations in a sandbox. The session records live in `~/.claude/projects/-Users-<user>-GitHub-keel/`.
- What could not be recovered that time: part of the macOS 27 reference set (`design/ref/macos27/INDEX.md` lists it). The captures that were recovered are in this repository because they cannot be made again without running native code.


## 9. The whole page, drawn locally

The canvas type's own files (its page, its program, its styles and fonts) were fetched once with the artifact tools into `keel-work/canvas-local/` (about 10 MB). They belong to the canvas type, not to this project: they stay in the working folder and are not copied into this repository. If they are lost, fetch them again from the canvas's file list.

- `KEEL_CANVAS_PORT=8791 node tools/serve-canvas.js` (design working tree) serves those files together with this tree's `project/canvas.json` and boards, and answers the file list the page asks for at start (a request named "_files.json": a version name and, per file, its hash and size). Read-only.
- `tools/chrome-fonts.sh` is the same with one exception: it lets Chrome fetch web fonts from Google, which the style boards of r12 use. Use it for a picture of page r12; the Peek boards use system fonts only.
- `tools/chrome-offline.sh` starts headless Chrome so that it can reach nothing but this machine. Use it as `CHROME=$PWD/tools/chrome-offline.sh node tools/kshot.js "http://127.0.0.1:8791/index.html#play-G-Peek" --w 1700 --h 1100 --do '[["wait",9000], …]'`. Addresses: the page "index.html" alone opens page r11 in the canvas view; with `#artboard-<Board>` after it the view jumps to a board, with `#play-<Board>` one board is shown alone and playing, with `#page-r11` a page.
- `tools/kshot.js` can act inside a board of that page: a target `in=G-Peek|css=…`, `in=G-Peek|text=…` or `in=G-Peek|@600,50` (a point in the board's own coordinates), and the step `["evalin", "G-Peek", "<script>"]`.
- `zsh tools/cv-measure.sh r11` measures every note and board of the drawn page, writes `r11/measured.json` (per note: height, width, a hash of its text) and prints overlaps, cut notes and each section note's distance to its board. `tools/kpage.py` uses a measured height while the note's text is unchanged, so after changing texts run: kpage, cv-measure, kpage, cv-measure (the last one should print "problems: 0").
- The page draws in the view-only state ("Editing isn't available in this view"). The only console lines are two warnings of the canvas program itself.