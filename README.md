# Keel

Keel is a planned native macOS app, written in SwiftUI, for trading US stocks, ETFs and their options through Interactive Brokers' IB Gateway. It is a rewrite of the owner's Electron app Tape: the same job, a new design.

**The project is in its design phase. There is no app code yet**, by the owner's decision. What exists:

- clickable HTML mockups on a design canvas, eleven pages of them;
- the specifications the mockups are built from;
- the research they rest on: a comparison of every IB Gateway interface with the design, the trading hours after the move to 23-hour trading, and Apple's macOS 27 design rules with real reference captures.

This repository is the record of that work, so that the project can be understood from the repository alone. To go on building the current round of mockups, the design working tree on the owner's Mac is needed as well (`docs/CANVAS.md`, section 2): the mockup sources and tools are not in the repository.

On 2026-12-14 this folder was not a git repository: nothing has been committed, and nothing will be unless the owner asks.

## Where to start

| Read | To learn |
|---|---|
| [docs/STATUS.md](docs/STATUS.md) | where the work stands and what comes next |
| [docs/DECISIONS.md](docs/DECISIONS.md) | what the owner has decided, and the rules every design keeps |
| [docs/README.md](docs/README.md) | the index of every document, with how far each can be trusted |
| [docs/HISTORY.md](docs/HISTORY.md) | what was tried, what was turned down, and why |
| [docs/CANVAS.md](docs/CANVAS.md) | the design canvas, the working files, how a board is made and published |
| [docs/SOURCES.md](docs/SOURCES.md) | where outside facts came from, and what is not in the repository |

The three specifications to know first: [`design/docs/FEATURE-SPEC.md`](design/docs/FEATURE-SPEC.md), [`design/docs/HOURS-SPEC.md`](design/docs/HOURS-SPEC.md), [`design/docs/IB-INTERFACES.md`](design/docs/IB-INTERFACES.md).

## The design canvas

<https://claude.ai/artifact/Rf1bgYdGyHkhvqqwQ4ykcM> (private to the owner). The artifact tools take a different identifier, the slug given in `docs/CANVAS.md`, section 1.

Page r6, "Keel · workflow-first", is the approved feature set. Page r11, "Keel · Liquid Glass (macOS 27)", is the round in progress: since 2026-12-20 it holds seven designs that can be operated (a base design and six variants as first cuts), and none has been chosen yet.

## Layout of the repository

```
README.md          this page
CLAUDE.md          the standing rules, for an assistant working here
docs/              the project record
design/            documents of the design working tree
  docs/            specifications and research
  docs/concepts/   the seven concepts of the current round
  ib-audit/        the record of the IB Gateway interface comparison
  kit/             specifications and guides of the shared mockup material
  ref/             real macOS 27 reference captures; a picture of an earlier lock screen
  r11/, project/   the description of canvas page r11; the canvas structure
```
