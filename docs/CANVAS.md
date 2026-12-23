# The design canvas and the working files

All of Keel's designs are clickable HTML mockups ("boards") on one design canvas. This page says where the canvas is, what is on it, where the files behind it are, and how a change gets there. Its earlier form, with the canvas of 180 boards and its history, is [CANVAS-2026-12-21.md](CANVAS-2026-12-21.md).

## 1. The canvas

| | |
|---|---|
| Address | <https://claude.ai/artifact/Rf1bgYdGyHkhvqqwQ4ykcM>; with `#play-Q-Peek` at the end the prototype opens alone and playing, with `#artboard-<Board>` the view jumps to a board, with `#page-<id>` to a page |
| Kind | A Claude artifact of the "design canvas" type, private to the owner |
| Identifier (slug) | `c7a9f5a8-cfc7-402f-91db-41c8cbca61de`; the artifact tools take this, not the address |

On 2026-12-23 the owner had the old designs cleared away ("You can clear away all the old ones and keep what is needed"). What stands there now:

| Page | Content |
|---|---|
| `now`, "the newest prototype" | Exactly one board, `Q-Peek`, and its note. Every change of the design goes into this board. Never a second board here: three times in an hour the owner could not find the prototype among others. |
| `sounds` | `Q-Sounds`: the families of sounds, to listen and choose. Goes when the choice is made. |
| `cards` | The result cards: `Q-C-Quiet` and `Q-C-Wick` (all styles at a glance), `Q-C-Cases` (every case once), and one large board for each of the 30 styles. |
| `icon` | `Q-Icon`, the icon that was decided. |

A design that is still to be judged gets a page of its own right behind the prototype, and leaves when it has been judged. The notes on the canvas are in Chinese and short; they are not in this repository. The 182 files that were removed are kept on the owner's Mac (`keel-work/canvas-archive/2026-12-23/`).

## 2. Where the files are

| Place | What is there |
|---|---|
| **The canvas** | Every board as a built file, and `project/canvas.json` (pages, boards, notes). It is the source of truth for what the owner sees. |
| **The design working tree**, `~/.claude/projects/-Users-<user>-GitHub-keel/keel-work/keel-canvas` | Everything the boards are made from: `src/<Board>.src.html`, the shared program and its parts in `kit/app-snap/peek`, the mock data and controls in `kit/v11`, the tools in `tools/`, the cards in `r13/cards/`, specifications in `docs/` and `r13/`. |
| **This repository** | `docs/`, and in `design/` a copy of the documents and of the prototype's sources (`design/mockup-src/`), made by the tools of section 7. |

Next to the working tree, in `keel-work`: `artifact-cache/` (dated copies of the canvas's runtime), `canvas-local-1223b/` (the canvas's own program, for section 5; it belongs to the canvas type and never goes into the repository), `canvas-archive/`, `icons-agy/chosen/` (the icon), `dev/` (the coordination of the development), `recovery/`, `record/`.

## 3. From source to board

1. Change `src/Q-Peek.src.html` or a part in `kit/app-snap/peek/parts/`. The form of a board: `design/docs/BUILD-RULES.md`.
2. `zsh tools/qshell.sh Q-Peek` builds `project/Q-Peek.dc.html`; `python3 tools/split.py Q-Peek` then takes its large pictures and the cards out into boards of their own that it mounts.
3. `node tools/kshot.js Q-Peek --w 1440 --h 900 --steps <file.js> --out <folder>` operates it in a headless Chrome with real clicks and keys, takes pictures and looks for text that is cut off. The runtime comes from `tools/serve.js`; use the newest copy (its hash stands in the canvas's file list).
4. Look at the pictures, in dark and in light.

The cards: `r13/cards/CASES.md` and `design/r13/cards/`. The sounds: `tools/sounds-board.py`.

## 4. What the canvas does with a board

Learned the hard way; the canvas says none of it:

- **A board of more than 2,097,152 bytes is left out without a word.** On 2026-12-23 the prototype had grown beyond it and was not to be seen for an hour. `clean-canvas.py` and `scan-stage.py` refuse anything above 95 % of it.
- A style sheet linked from a board is not found: styles stand inside the board. A board can mount another one (`<dc-import name="Card" item="{{it}}">`); that one's styles come along.
- Only a board with `"is_interactive": true` in `canvas.json` has the play button. A board that does not play reacts to nothing. Esc reaches the board and also ends the play, so a note never asks for Esc.
- Every `.dc.html` file outside `project/ds/` is a board, whether the index names it or not.
- At most 512 files, 256 MB, an index below 1 MB.

## 5. Putting a change on the canvas

1. `python3 tools/clean-canvas.py "<time for the note>"` writes `tmp/canvas-now/project/`: exactly the files the canvas is to hold, with a new index.
2. **Look at the whole canvas on this Mac before every change:** `KEEL_CANVAS_PORT=8798 KEEL_CANVAS_TYPE=canvas-local-1223b KEEL_CANVAS_TREE=<tree>/tmp/canvas-now node tools/serve-canvas.js`, then `kshot.js` on `http://127.0.0.1:8798/index.html#play-Q-Peek` (targets inside a board: `in=Q-Peek|css=…`) with `CHROME=tools/chrome-offline.sh`.
3. `python3 tools/scan-stage.py <folder>`: private words, paths, account numbers, keys, anything that loads from elsewhere, sizes, index and files. It has to say "hits 0".
4. Copy the changed files into the session's temporary folder, list the canvas's files for the live version, and send them with the artifact tools as a patch on that version, together with the index when it changed.
5. Tell the owner that the canvas was updated, with the link that opens the board. Not "published": people read that as shared with others.

## 6. What can and cannot be checked

Checked on this Mac: every board, and the whole canvas with its own program, by operating it. Not checkable: the canvas as the owner sees it (it needs the owner's sign-in; the assistant never signs in), and whether the browser or the Claude app takes a shortcut before the board gets it. Every report says on which of these it rests.

## 7. Keeping this repository current

- `KEEL_REPO=<copy of the repository> python3 tools/repo-sync.py`, run in the working tree, copies the documents into `design/` and writes `docs/OWNER-MESSAGES.md` and `design/MANIFEST.md` anew. Before it writes anything it looks through every text for a home folder, an email address, names, account numbers, addresses of the local network and keys; on a hit it writes nothing.
- `python3 tools/mockup-src.py <copy of the repository>` copies the sources of the prototype into `design/mockup-src/`.
- `python3 tools/repo-check.py` looks up every path that the documents name.
- Not copied, on purpose: tools, built boards, screenshots, the canvas's own program, and texts of others ([SOURCES.md](SOURCES.md)).

## 8. If the working tree is lost

The built boards can be fetched from the canvas with the artifact tools. The prototype's sources are in `design/mockup-src/`. `keel-work/recovery/` holds the scripts that rebuilt the tree once from the records of the sessions. The session's temporary folder is emptied by macOS from time to time: never keep the only copy of anything there.
