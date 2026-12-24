# Keel: where the work stands

**As of 7:50 AM on 2026-12-24 Pacific time.** This page is rewritten at each milestone; the date says how old it is. What the owner decided is in [DECISIONS.md](DECISIONS.md), the past in [HISTORY.md](HISTORY.md). Older versions of this page: [STATUS-2026-12-21.md](STATUS-2026-12-21.md) (the whole time of the prototype, and the first day of development), [STATUS-2026-12-20.md](STATUS-2026-12-20.md).

## In short

Keel is a native macOS client for IB Gateway, for US stocks, ETFs and their listed options, written with AppKit. The design is settled (the prototype `Q-Peek` on the design canvas). The app is built by unattended Claude sessions with the Opus model: **151 of the 155 steps** in `docs/dev/milestones.tsv` are in `main`. `zsh scripts/make-app.sh` puts it into `build/Keel.app`. It knows one market, IB Gateway: a person types host and port in Settings › Connection, and it may only read until they decide otherwise. The simulated market is there for the tests and the hidden copies only. Since 4:04 AM on 2026-12-24 a copy that may only read stands on the owner's real paper Gateway ([dev/HOOKUP.md](dev/HOOKUP.md)). No order has ever been sent by Keel to IBKR.

## What the app can do

- **Portfolio** (positions, orders, today's fills, cancelled orders; IBKR's average cost and the diluted cost beside it), **Trade** (chart, order book, trades, option chain, strategies, news, details, replay of a day), **Charts** (tiles, chart windows of their own), **History** (every trade of imported Activity Statements, the result and the commissions of each stock, a curve), **Notifications**; the preview with Space; the large order window with 18 stock and 10 option order types and the review before sending; 33 kinds of alerts; result cards in 30 styles; Settings; the lock screen with a candle chart, a PIN and Touch ID; sounds of Keel's own. English and Simplified Chinese, light and dark.
- **Around it:** regular, extended and 24/7 hours with nights and weekends; the data of each account apart, by account number; one file that takes everything to another Mac; a log for each day that explains a fault afterwards, with Help › Note a Problem….
- **When something fails:** Keel says since when a price stands still and why, notices a Gateway that hangs, connects again by itself, asks only for the candles that are missing, tells the fills and alerts of an outage once, and finds an order again whose answer was lost, also after a restart.
- **Under it:** the rules of orders, hours and money (`KeelDomain`), the storage with databases for trades and finished candles (`KeelStorage`), the simulated market (`KeelSimulate`), and Keel's own IB client, written from IBKR's documentation and tested against a mock gateway that answers as the owner's paper Gateway did (`KeelWire`, `KeelIB`, `KeelGateway`, `KeelMock`).
- How it is built: `docs/dev/PLAN.md` (architecture and every step), `docs/dev/README.md` (how the sessions work).

## What is being built

New in `main` with this version: `A102`, `A104`, `A107`, `A109`, `A111`, `A112` and `A114`, complete; `A110`, `A113` and `A115` as far as they were at 7:40 AM. Still being built: the second look at `A110`, `A113` and `A115`, and `A116` (the second list of what the paper Gateway showed). They come from three sources: the finds of the proof by hand (`docs/dev/reviews/PROOF-1.md`, 139), the fourth reading (`READ-4.md`), and what the first hours on the real Gateway showed. Then the app is walked once in Chinese.

## What waits for the owner

- **Test orders on the paper Gateway**: the trial by reading goes on without the owner ("Do as you like, test it for me"; the Read-Only box of the Gateway stays off). What only an order can show ([dev/HOOKUP.md](dev/HOOKUP.md), the list near the end) needs the owner's own hand in the new version; the assistant reads the log afterwards and never places an order.
- **Pushing:** later commits wait for the owner's word. The repository on GitHub is public.
- Questions about the design that the building sessions decided with care are in the reports (`docs/dev/reports/*.md`). The important ones are put to the owner when the steps are through.

## What was checked, and what was not

- Steps go into `main` in stacks: each stack passes one check (build without warnings, all tests, pictures of every surface, `docs/dev/accept.sh`), what it finds is repaired and tried again. The tests of the window click and type like a person (`Tests/KeelAppTests/Using/`). The last one: 7:08 AM on Dec 24, the steps of this version in one stack: 3,363 tests in 120 parts, 246 pictures. Ten tests failed: four were expectations of an older wording, number or description, three showed faults that are repaired (names of lists in Chinese, the columns of History, a price that comes after a refusal), three depended on the time or on the order in which the test did things. All of them passed afterwards, together with the tests of what was changed since.
- The opened app was used from end to end with a hidden copy of the keyboard and the mouse (`docs/dev/hand/`): 164 findings the first time, 99 the second (`docs/dev/reviews/WALK-1.md`, `WALK-2.md`). Every page was then put beside the prototype and brought in line (`A64` to `A71`, `A78` to `A80`).
- Before the first real Gateway the code was read three times, each find doubted by a second session: 74 real problems (`READ-1.md`), 42 (`READ-2.md`), and 56 after the last six order steps were joined (`READ-3.md`). An audit compared the whole with the owner's decisions, the specifications and IBKR's interface: 57 gaps (`AUDIT-1.md`).
- The opened app was then rehearsed on the mock gateway behind a real socket, with outages, restarts, sleep and a whole paper day: about 180 finds (`REHEARSAL-1.md`). The heaviest were candles that stayed away for minutes, a closing order that did not know a strategy with the same option, and prices that stood still without saying so. The steps `A85` to `A108` repair them.
- The owner's paper Gateway was read by scripts of the assistant (hours, quotes, depth, candles, orders and fills that the owner had placed, previews): `docs/dev/GATEWAY-FACTS.md`.
- A data folder of an older version was opened with the newest one: lists, alerts, settings and PIN stayed.
- **On the owner's paper Gateway (reading only, Dec 24, 7:04 to 10:20 AM ET):** positions, account, prices, order books, trades, search, facts, headlines, an alert, the lock, replay, charts from one minute to one day, scanner lists, sixteen charts at once, a fund's value, the opening auction, a halted stock, and coming back by itself after a real outage of 34 seconds and after the daily restart of the Gateway. Found there and repaired: the option chain waited for one question that the Gateway answers after 71 seconds (now 45 rows stand after 3 to 10); one refused line stopped the prices of the whole table; prices with four decimals; candles, scanners, trades and headlines all stand still while IBKR's history servers are away. All of it is in `docs/dev/GATEWAY-FACTS.md` and in the steps `A110` to `A115`.
- **Not checked:** an order on a real Gateway; the closing auctions; candles beside those of another program; real sounds, notifications and Touch ID beyond their code; VoiceOver with a person listening; two screens and full screen; a real weekend of trading; a statement in Chinese. What each step could not check stands in its report.

## Going on with the work

1. Read `CLAUDE.md`, this page, the end of `docs/DECISIONS.md`, and `docs/dev/README.md`.
2. A step is built in a copy of its own by two sessions, the second with fresh eyes; the coordinator joins finished steps into one stack and brings it into `main` after one complete check: `zsh docs/dev/check.sh <step> packaging`.
3. Accept a step only after using it in the opened app (`docs/dev/hand/README.md`); pictures and green tests did not show the faults of the first walk. Nobody starts the bare program: it opens the data of whoever is signed in.
4. The canvas, its boards and how they are built: [CANVAS.md](CANVAS.md). A change of the design goes into the prototype first. Its sources are copied to `design/mockup-src/`.
