# Keel: where the work stands

**As of 19:40 on 2026-12-23 Pacific time.** This page is rewritten at each milestone; the date says how old it is. What the owner decided is in [DECISIONS.md](DECISIONS.md), the past in [HISTORY.md](HISTORY.md). Older versions of this page: [STATUS-2026-12-21.md](STATUS-2026-12-21.md) (the whole time of the prototype, and the first day of development), [STATUS-2026-12-20.md](STATUS-2026-12-20.md).

## In short

Keel is a native macOS client for IB Gateway, for US stocks, ETFs and their listed options, written with AppKit. The design is settled (the prototype `Q-Peek` on the design canvas). The app is built by unattended Claude sessions with the Opus model: **118 of the 123 steps** in `docs/dev/milestones.tsv` are in `main`. `zsh scripts/make-app.sh` puts it into `build/Keel.app`. It opens with a simulated market. Settings › Connection can point it at an IB Gateway, for viewing only until the person decides otherwise; so far that way has met only Keel's own mock gateway. A real one comes next. The repairs of a review that read the whole code for this moment (`docs/dev/reviews/READ-1.md`) are in; what a second reading of the joined code still found (`READ-2.md`) is being repaired, and the opened app is rehearsed on a mock gateway first. No order has ever been sent by Keel to IBKR.

## What the app can do

- **Portfolio** (positions, orders, today's fills, cancelled orders; IBKR's average cost and the diluted cost beside it), **Trade** (chart, order book, trades, option chain, strategies, news, details, replay of a day), **Charts** (tiles, chart windows of their own), **History** (every trade of imported Activity Statements, the result and the commissions of each stock, a curve), **Notifications**; the preview with Space; the large order window with 18 stock and 10 option order types and the review before sending; 33 kinds of alerts; result cards in 30 styles; Settings; the lock screen with a candle chart, a PIN and Touch ID; sounds of Keel's own. English and Simplified Chinese, light and dark.
- **Around it:** regular, extended and 24/7 hours with nights and weekends; the data of each account apart, by account number; one file that takes everything to another Mac; a log for each day that explains a fault afterwards, with Help › Note a Problem….
- **Under it:** the rules of orders, hours and money (`KeelDomain`), the storage with databases for trades and finished candles (`KeelStorage`), the simulated market (`KeelSimulate`), and Keel's own IB client, written from IBKR's documentation and tested against a mock gateway that answers as the owner's paper Gateway did (`KeelWire`, `KeelIB`, `KeelGateway`, `KeelMock`).
- How it is built: `docs/dev/PLAN.md` (architecture and every step), `docs/dev/README.md` (how the sessions work).

## What is being built

Several steps at the same time, each in a copy of its own; each has its section in `docs/dev/PLAN.md`:

- **Before the first real Gateway:** `A82` (IB's limits on messages and history at the start, while looking around and after a lost connection: the first rehearsal found prices missing), `A83` (what the second reading found about orders after Confirm, the strategy builder and the date until which alerts were watched). Two areas are still being read a second time: numbers and time, and the places where several steps changed the same thing.
- **The words:** `A81` (every text of both languages was read once more: 691 corrections, and the places in the code that put sentences together).
- **Small things:** `A84` (nineteen that the last steps named and left).
- **The rehearsal:** the whole opened app on a mock gateway behind a real socket on this Mac (`A77` built it, `docs/dev/hand/README.md` says how to open it); every page is walked through on it, with outages, before a real Gateway is touched.
- **Then** the first trial with the paper Gateway, reading only.
- **Last** `A23` (code that only the languages needed that are gone) and an audit that compares the whole with the specifications.

## What waits for the owner

- **The first trial with the paper Gateway** ([dev/HOOKUP.md](dev/HOOKUP.md)): the owner types the address in Settings › Connection, turns Read-Only API on in IB Gateway and stays near the Mac. The assistant only reads. Orders are placed by the owner alone. The questions that only a real one can answer are at the end of `docs/dev/GATEWAY-FACTS.md`.
- **Pushing:** later commits wait for the owner's word. The repository on GitHub is public.
- Questions about the design that the building sessions decided with care are in the reports (`docs/dev/reports/*.md`). The important ones are put to the owner when the steps are through.

## What was checked, and what was not

- Steps go into `main` in stacks: each stack passes one check (build without warnings, all tests, pictures of every surface, `docs/dev/accept.sh`), what it finds is repaired and tried again. The tests of the window click and type like a person (`Tests/KeelAppTests/Using/`).
- The opened app was used from end to end with a hidden copy of the keyboard and the mouse (`docs/dev/hand/`): 164 findings the first time, 99 the second (`docs/dev/reviews/WALK-1.md`, `WALK-2.md`). Every page was then put beside the prototype and brought in line (`A64` to `A71`), and all of it was compared once more after the join (`A78` to `A80`).
- Before the first real Gateway the code was read by ten sessions, five that searched and five that doubted (`READ-1.md`): 74 real problems, the heaviest in the trigger of option stops and in the date of intraday candles. After their repair the joined code was read again (`READ-2.md`): two of them were repaired by half, and 16 more were found, none as heavy.
- The owner's paper Gateway was read by scripts of the assistant (hours, quotes, depth, candles, orders and fills that the owner had placed, previews): `docs/dev/GATEWAY-FACTS.md`.
- A data folder of an older version was opened with the newest one: lists, alerts, settings and PIN stayed.
- **Not checked:** Keel itself against a real Gateway; real sounds, notifications and Touch ID beyond their code; VoiceOver with a person listening; two screens and full screen; a real weekend of trading; a statement in Chinese.

## Going on with the work

1. Read `CLAUDE.md`, this page, the end of `docs/DECISIONS.md`, and `docs/dev/README.md`.
2. A step is built in a copy of its own by two sessions, the second with fresh eyes; the coordinator joins finished steps into one stack and brings it into `main` after one complete check: `zsh docs/dev/check.sh <step> packaging`.
3. Accept a step only after using it in the opened app (`docs/dev/hand/README.md`); pictures and green tests did not show the faults of the first walk. Nobody starts the bare program: it opens the data of whoever is signed in.
4. The canvas, its boards and how they are built: [CANVAS.md](CANVAS.md). A change of the design goes into the prototype first. Its sources are copied to `design/mockup-src/`.
