# The base design (board `G-Base`, "Design 1 · Base")

Written 2026-12-14 from the board as built (`src/G-Base.src.html`, published on canvas page r11 at 01:39 and again at 01:45). There was no brief for it: the assistant assembled it by hand from the finished parts, so this page is the description of record. The six variants are measured against it.

## Window (1440 x 876 under a 24 px menu bar)

| Area | Size | Holds |
|---|---|---|
| Sidebar, edge-to-edge glass | 220 wide | the watchlist part (`watchlist.main`, layout `sections`: one folding section per list, All and Held folded at launch); at its foot four account figures (net liquidation, day P&L, excess liquidity, buying power: the account part's `column` layout, filtered in the shell), on every page except Portfolio |
| Toolbar | 52 high | sidebar toggle; title and subtitle (page, symbol and name); the tabs Portfolio, Trade, Charts; a group of three view buttons (Chart, Option Chain, Book) that act on Trade's upper area; Replay (text button, "Back to Today" while replaying); account and PAPER as bare text; a group with the bell (the notifications part) and the Lock button; the inspector toggle; New Order (the one tinted button, off with its reason while trading is not possible); the command field (the palette part, 232 wide, Cmd-K) |
| Market strip | 28 high, under the toolbar | the strip part (SPX, NDX, RUT, VIX and Edit) |
| Content | 900 wide with sidebar and inspector open | the page |
| Inspector, edge-to-edge glass | 320 wide | the inspector part for the selection; the ticket part while a draft is open; the option builder while legs exist. On Charts and Notifications it is closed unless asked (the shell keeps that choice apart from the saved preference) |

## Pages

- **Portfolio (launch).** Account tiles (76 high), the secondary account line, the What If pane (250 high, only while What If is on), then the portfolio part with its own tabs Positions, Orders, Filled, Cancelled.
- **Trade.** Quote header (44 high; hidden while the option chain is shown, which has its own); upper area 428 high showing one of: the chart (388) with the day timeline (40) under it, the option chain (it takes the header's 44 px as well: 472), or the symbol detail (Book, News, Facts, Activity); below it the portfolio part again.
- **Charts.** The grid part, full height.
- **Notifications.** The notifications part's page (View menu, Shift-Cmd-N, or from the bell).

## Decisions taken while assembling it (the assistant's, told to the owner in the board's notes)

1. The inspector is 320 wide (the style kit's default is 270): the ticket needs it.
2. The account figures sit at the sidebar's foot instead of beside the market strip: beside the strip only two of the four indices fitted.
3. The chart is 388 high so that the eight mock positions show without scrolling under it.
4. Charts and Notifications give the inspector's width to the content.
5. The watchlist part's "more" button on the selected row is hidden by the shell (the owner wants no buttons on watchlist rows); the bell's urgent badge shows the count alone on red (the part's exclamation mark read as a digit); the option chain's expiry buttons use tighter spacing so that their three figures fit.
6. Portfolio is the launch page, as the approved feature list says; the first publish at 01:39 still opened on Trade.

## What was checked and how

By operating the built board locally in the canvas runtime with real mouse and keyboard input and looking at the screenshots (`shots/gb-*.png`): see `docs/STATUS.md` in the repository for the list. An independent review by three agents started at 01:50 (`wf/base-review.js`); its findings are not in this page yet.
