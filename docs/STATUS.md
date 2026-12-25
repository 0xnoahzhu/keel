# Keel: where the work stands

**As of 9:00 PM on 2026-12-24 Pacific time.** This page is rewritten at each milestone; the date says how old it is. What the owner decided is in [DECISIONS.md](DECISIONS.md), the past in [HISTORY.md](HISTORY.md). Older versions of this page: [STATUS-2026-12-21.md](STATUS-2026-12-21.md) (the whole time of the prototype, and the first day of development), [STATUS-2026-12-20.md](STATUS-2026-12-20.md).

## In short

Keel is a native macOS client for IB Gateway, for US stocks, ETFs and their listed options, written with AppKit. The design is settled (the prototype `Q-Peek` on the design canvas). The app is built by unattended Claude sessions with the Opus model: **162 of the 165 steps** in `docs/dev/milestones.tsv` are in `main`. `zsh scripts/make-app.sh` puts it into `build/Keel.app`. It knows one market, IB Gateway: a person types host and port in Settings › Connection, and it may only read until they decide otherwise. The simulated market is there for the tests and the hidden copies only. Since 4:04 AM on 2026-12-24 a copy that may only read stands on the owner's real paper Gateway ([dev/HOOKUP.md](dev/HOOKUP.md)). Orders go to it by the owner's own hand only; what IBKR answered to the first ones stands in [dev/GATEWAY-FACTS.md](dev/GATEWAY-FACTS.md).

## What the app can do

- **Portfolio** (positions, orders, today's fills, cancelled orders; IBKR's average cost and the diluted cost beside it), **Trade** (chart, order book, trades, option chain, strategies, news, details, replay of a day), **Charts** (tiles, chart windows of their own), **History** (every trade of imported Activity Statements, the result and the commissions of each stock, a curve), **Notifications**; the preview with Space; the large order window with 18 stock and 10 option order types and the review before sending; 33 kinds of alerts; result cards in 30 styles; Settings; the lock screen with a candle chart, a PIN and Touch ID; sounds of Keel's own. English and Simplified Chinese, light and dark.
- **Around it:** regular, extended and 24/7 hours with nights and weekends; the data of each account apart, by account number; one file that takes everything to another Mac; a log for each day that explains a fault afterwards, with Help › Note a Problem….
- **When something fails:** Keel says since when a price stands still and why, notices a Gateway that hangs, connects again by itself, asks only for the candles that are missing, tells the fills and alerts of an outage once, and finds an order again whose answer was lost, also after a restart.
- **Under it:** the rules of orders, hours and money (`KeelDomain`), the storage with databases for trades and finished candles (`KeelStorage`), the simulated market (`KeelSimulate`), and Keel's own IB client, written from IBKR's documentation and tested against a mock gateway that answers as the owner's paper Gateway did (`KeelWire`, `KeelIB`, `KeelGateway`, `KeelMock`).
- How it is built: `docs/dev/PLAN.md` (architecture and every step), `docs/dev/README.md` (how the sessions work).

## What is being built

New in `main` with this version:

- `A110`, `A113` and `A115` to their end, and `A116` to `A118`: the second list of what the paper Gateway showed, and what the owner said while using the version of this morning (two decimals everywhere, one window button, names of days and prices).
- `A119`: the chart moves, zooms and reads as the hand expects it. `A120`: every field for a symbol offers matches, an address counts when `Connect` is pressed, "Your Market Data" says what the login really gets, a card asks for its folder. `A121` and `A122`: what three testers found in alerts, on Trade, in the gallery and in strategies.
- `A126`: when Keel hangs, it writes down by itself where its main thread stands and starts no other program for it.
- The icon on a true black and a clean white. The white one is the default: it is the only one the app carries for macOS, in light and in dark, and the Dock follows the look of Keel while it is open ([`design/icon/README.md`](../design/icon/README.md)). Less work at rest.
- The sounds of glass and water, chosen by the owner this evening, with the lock of the drawer and a short glass note ([`design/sounds/README.md`](../design/sounds/README.md)).
- Two faults as old as the IB client itself, found by the complete check. A farm of IBKR that went away while the connection began counted as there. And candles that were left in the very moment they were asked for kept a line without a reader: the next chart of the same candles stayed empty until Keel connected again.

Being built: `A123` (the columns of the positions), `A124` (messages that come out of the bell and go by themselves, no Undo but Command-Z) and `A125` (the word Close, black, folds that move as one, names of the hours).

## What waits for the owner

- **Test orders on the paper Gateway**: the trial by reading goes on without the owner ("Do as you like, test it for me"; the Read-Only box of the Gateway stays off). What only an order can show ([dev/HOOKUP.md](dev/HOOKUP.md), the list near the end) needs the owner's own hand; the first ones were sent with the version of this morning. The assistant reads the log afterwards and never places an order.
- **Pushing:** later commits wait for the owner's word. The repository on GitHub is public.
- Questions about the design that the building sessions decided with care are in the reports (`docs/dev/reports/*.md`). The important ones are put to the owner when the steps are through.

## What was checked, and what was not

- Steps go into `main` in stacks: each stack passes one check (build without warnings, all tests, pictures of every surface, `docs/dev/accept.sh`), what it finds is repaired and tried again. The tests of the window click and type like a person (`Tests/KeelAppTests/Using/`). The last one: 7:47 to 8:10 PM on Dec 24, the steps of this version in one stack: 3,571 tests in 150 parts and 248 pictures, all good; one test failed among the others and passed alone. The run before it, at 6:42 PM, had five failures. One was a real race of the IB client (the two faults above); four were weaknesses of tests: a made event of the wheel that carries the place of the real pointer, a width too narrow for the bodies of candles, and two that wanted the hub to be quicker than a connection that is back after a fiftieth of a second. All of them are repaired.
- The opened app was used from end to end with a hidden copy of the keyboard and the mouse (`docs/dev/hand/`): 164 findings the first time, 99 the second (`docs/dev/reviews/WALK-1.md`, `WALK-2.md`). Every page was then put beside the prototype and brought in line (`A64` to `A71`, `A78` to `A80`).
- Before the first real Gateway the code was read three times, each find doubted by a second session: 74 real problems (`READ-1.md`), 42 (`READ-2.md`), and 56 after the last six order steps were joined (`READ-3.md`). An audit compared the whole with the owner's decisions, the specifications and IBKR's interface: 57 gaps (`AUDIT-1.md`).
- The opened app was then rehearsed on the mock gateway behind a real socket, with outages, restarts, sleep and a whole paper day: about 180 finds (`REHEARSAL-1.md`). The heaviest were candles that stayed away for minutes, a closing order that did not know a strategy with the same option, and prices that stood still without saying so. The steps `A85` to `A108` repair them.
- The owner's paper Gateway was read by scripts of the assistant (hours, quotes, depth, candles, orders and fills that the owner had placed, previews): `docs/dev/GATEWAY-FACTS.md`.
- A data folder of an older version was opened with the newest one: lists, alerts, settings and PIN stayed.
- **On the owner's paper Gateway (reading only, Dec 24, 7:04 to 10:20 AM ET):** positions, account, prices, order books, trades, search, facts, headlines, an alert, the lock, replay, charts from one minute to one day, scanner lists, sixteen charts at once, a fund's value, the opening auction, a halted stock, and coming back by itself after a real outage of 34 seconds and after the daily restart of the Gateway. Found there and repaired: the option chain waited for one question that the Gateway answers after 71 seconds (now 45 rows stand after 3 to 10); one refused line stopped the prices of the whole table; prices with four decimals; candles, scanners, trades and headlines all stand still while IBKR's history servers are away. All of it is in `docs/dev/GATEWAY-FACTS.md` and in the steps `A110` to `A115`.
- The finished app of this version (the release build itself) was used by hand over the mock gateway, dark and light, in both languages: every page, the moving chart with both axes, the order window with one order filled there, PIN, lock and unlock, an outage. A data folder of the version of this morning opened in it with its list, alert, settings and PIN. At rest it takes 15 to 19 percent of a core; a frame of the moving chart takes 6 to 10 ms with 900 candles in view, and 26 to 38 ms with 4,000 (`docs/dev/reports/A119.md`).
- **Not checked:** the moving chart under real fingers on a trackpad (made events and the hidden hand only); the kinds of orders that nobody has sent to a real Gateway yet; the closing auctions; candles beside those of another program; real sounds, notifications and Touch ID beyond their code; VoiceOver with a person listening; two screens and full screen; a real weekend of trading; a statement in Chinese. What each step could not check stands in its report.

## Going on with the work

1. Read `CLAUDE.md`, this page, the end of `docs/DECISIONS.md`, and `docs/dev/README.md`.
2. A step is built in a copy of its own by two sessions, the second with fresh eyes; the coordinator joins finished steps into one stack and brings it into `main` after one complete check: `zsh docs/dev/check.sh <step> packaging`.
3. Accept a step only after using it in the opened app (`docs/dev/hand/README.md`); pictures and green tests did not show the faults of the first walk. Nobody starts the bare program: it opens the data of whoever is signed in.
4. The canvas, its boards and how they are built: [CANVAS.md](CANVAS.md). A change of the design goes into the prototype first. Its sources are copied to `design/mockup-src/`.
