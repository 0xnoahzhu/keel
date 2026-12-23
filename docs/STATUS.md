# Keel: where the work stands

**As of 00:15 on 2026-12-23 Pacific time.** This page is rewritten at each milestone; the date says how old it is. What the owner decided is in [DECISIONS.md](DECISIONS.md), the past in [HISTORY.md](HISTORY.md). Older versions of this page: [STATUS-2026-12-21.md](STATUS-2026-12-21.md) (the whole time of the prototype, and the first day of development), [STATUS-2026-12-20.md](STATUS-2026-12-20.md).

## In short

Keel is a native macOS client for IB Gateway, for US stocks, ETFs and their listed options, written with AppKit. The design is settled (the prototype `Q-Peek` on the design canvas). The app exists and is built further by unattended Claude sessions with the Opus model: **68 of the 79 steps** in `docs/dev/milestones.tsv` are in `main`. It runs on a simulated market; `zsh scripts/make-app.sh` puts it into `build/Keel.app`. It has never been connected to a real IB Gateway, and no order has ever been sent by it.

## What the app can do

- **Portfolio** (positions, orders, today's fills, cancelled orders; list and gallery), **Trade** (chart, order book, trades, option chain, strategies, details, replay of a day), **Charts** (tiles, chart windows of their own), **Notifications**; the preview with Space; the large order window with 18 stock and 10 option order types, the review before sending, typed orders; 33 kinds of alerts; Settings; the lock screen with a candle chart, a PIN and Touch ID. English and Simplified Chinese, light and dark.
- **Under it:** the rules of orders, hours and money (`KeelDomain`), the storage with a database for the trades of imported statements (`KeelStorage`), the simulated market (`KeelSimulate`), and Keel's own IB client, written from IBKR's documentation and tested against a mock gateway that answers as the owner's paper Gateway did (`KeelWire`, `KeelIB`, `KeelMock`).
- How it is built: `docs/dev/PLAN.md` (architecture and every step), `docs/dev/README.md` (how the sessions work).

## What is being built

In the order of `docs/dev/needs.tsv`; each has its section in `docs/dev/PLAN.md`:

- **At work:** `A42` (a tab with the history of trades from imported statements, while Filled shows today only), `A44` (lists of the portfolio), `A46` (alerts). `A44` to `A47` repair what the second half of the second walk found; the repairs of the first half (`A38`, `A39`, `A40`) are in.
- **Next:** `A52`, `A53` (a log that explains a fault afterwards; until they are in, Keel writes none), `A43` (finished candles in a database, and a faster chart), `A45` (order window), `A47` (menus, keyboard, VoiceOver, settings, lock).
- **Then the rest of what was decided on 2026-12-22 and is in the prototype already:** `A48` fractions of a share; `A49` the data of each account apart; `A50` one file that takes Keel to another Mac; `A51` trading day and night and at weekends, as IBKR has it since 2026-12-17.
- **Last** `A23` (code that only the languages needed that are gone) and an audit that compares the whole with the specifications.

## What waits for the owner

- **The hookup to a real IB Gateway** is left out until the owner says so (2026-12-21). The questions that only a real one can answer are at the end of `docs/dev/GATEWAY-FACTS.md`.
- **Pushing:** later commits wait for the owner's word. The repository on GitHub is public.
- Questions about the design that the building sessions decided with care are in the section "Questions" of `docs/dev/reports/*.md`. The important ones are put to the owner when the steps are through.

## What was checked, and what was not

- Every step passes one check on top of all others before it goes in: build without warnings, all tests (1,365 at this point), pictures of every surface, `docs/dev/accept.sh`. The tests of the window click and type like a person (`Tests/KeelAppTests/Using/`).
- The opened app was used twice from end to end with a hidden copy of the keyboard and the mouse (`docs/dev/hand/`): 164 findings the first time, 99 the second (`docs/dev/reviews/WALK-1.md`, `WALK-2.md`). Of 159 old faults that were tried again, 156 were gone. One review read the lower layers line by line (`CODE-1.md`, 59 findings).
- The owner's paper Gateway was read by scripts of the assistant (hours, quotes, depth, candles, orders and fills that the owner had placed, previews): `docs/dev/GATEWAY-FACTS.md`.
- **Not checked:** Keel itself against a real Gateway; real sounds, notifications, Touch ID and Keychain beyond their code; VoiceOver with a person listening; two screens and full screen; the Chinese texts by a native reader; a real weekend of trading; a statement in Chinese.

## Going on with the work

1. Read `CLAUDE.md`, this page, the end of `docs/DECISIONS.md`, and `docs/dev/README.md`.
2. The run that builds: `docs/dev/run.sh`; `run.sh status` says what is going on. A complete check of one folder: `zsh docs/dev/check.sh <step>`.
3. Accept a step only after using it in the opened app; pictures and green tests did not show the faults of the first walk.
4. The canvas, its boards and how they are built: [CANVAS.md](CANVAS.md). A change of the design goes into the prototype first. Its sources are copied to `design/mockup-src/`.
