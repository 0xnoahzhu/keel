# design/: the documents of the design working tree

This folder is a copy of the documents that the Keel mockups are built from. The originals live in the design working tree on the owner's Mac (`docs/CANVAS.md`, section 2), where the mockups are made. The copy is refreshed with `python3 tools/repo-sync.py`, run in that tree; `MANIFEST.md` lists every copied file with its size and the date it last changed there.

**Do not edit files in this folder.** Change the original in the working tree and run the copy again, or the next copy will overwrite the edit. (This `README.md` and the one in `ib-audit/` are the exception: they exist only here. `docs/concepts/README.md` is a copy like the rest.) Three documents are themselves generated in the working tree: `docs/PALETTES.md`, `docs/SHELL-BRIEFS.md` and `docs/PARTS-BRIEFS.md` (`docs/CANVAS.md`, section 7).

## What is here

| Folder | Content |
|---|---|
| `docs/` | Specifications (features, trading hours, lock screen, friendliness, the shared mock app), research (IB Gateway, Apple's macOS 27 rules, measurements), the fifteen colour palettes, the list of earlier designs, the rules for building a board, the briefs of the shared parts and of the six layout variants |
| `docs/concepts/` | The seven concepts of canvas page r11 and the critic's verdict on them. Its `README.md` lists their known errors. |
| `ib-audit/` | The record of the comparison of every IB Gateway interface with the design |
| `kit/` | Specifications, guides and review records of the material all boards share (mock data, chart geometry, interaction helpers, Liquid Glass styles, the icon sprite, the shared mock app) |
| `ref/macos27/` | Real macOS 27 captures with their index |
| `ref/old-lock-r8.png` | The lock state of the r8 boards, which the lock specification was written against |
| `r11/` | The description of canvas page r11 |
| `GLASS-BRIEF.md` | The brief of an earlier plan, superseded |

`docs/README.md` at the top of the repository says for each document what it contains and whether it is still in force.

## What is not here

Board sources (`src/`), the kits themselves (`kit/*.js`, `kit/*.css`, the icon sprite), tools (`tools/`), scripts of the background jobs (`wf/`), built boards (`project/*.dc.html`) and screenshots (`shots/`). Documents in this folder refer to them by paths relative to the working tree. They stay in the working tree: the owner asked for the documents, and the project is in its prototype phase. If they are wanted here later, they fit under this folder with the same relative paths.

Third-party text (IBKR's documentation and the pages fetched for research) is not here either; `docs/SOURCES.md` explains.

## Differences from the originals

Two things were changed in the copied text, nothing else. Machine-specific folder paths were replaced: the working tree's own location became `<design working tree>` or was dropped from the front of a path, the folder above it became `keel-work/...`, and the Tape repository became `~/GitHub/tape`. And references to the audit files were pointed at their copies here: `keel-work/ib-audit/parts/...`, `audit-results.json` and `verify-results.json` became `ib-audit/...`, and a reference to `keel-work/ib-audit/inventory.json` now names `ib-audit/inventory-names.json`.

`ib-audit/` is the one folder that does not come from the working tree itself: its originals are in `keel-work/ib-audit/`, next to the tree. `ib-audit/inventory-names.json` and `ib-audit/ibkr-docs-pages.tsv` are produced by the copy tool from larger files that stay outside the repository.
