# The Trade page (for the pixel style's K-line board)

The second of the app's three pages (Portfolio, Trade, Charts). Same moment, same account, same figures as r12/CONTENT.md; the K-line data and its rules are in r12/CHART.md. This sheet lists what the approved Trade page contains. Draw it once, 1440 × 900, in the pixel style of src/F-Pixel.src.html: the same window bar, palette, typefaces, panels, buttons and sprites (copy what you need from that file into your own; do not edit it).

## Must be on the board
1. The window bar exactly as on the pixel home page, with **Trade** as the current page (Portfolio and Charts beside it), the command field, U•••4821 with PAPER, bell (3) next to the lock, the gear, New Order. Under it the session strip and the four indexes as there.
2. Left: the watchlist. Lists by name with counts (All 12 · Held 8 · Mine 9 · Macro 6 · Semis 4 · Index ETFs 3 · With alerts 3), Mine selected; columns Symbol, Last, Chg %; the nine rows of Mine; NVDA is the selected row; a small mark on symbols that are held (NVDA, AAPL, MSFT, META, AMD, SPY, QQQ are held; AMZN and TSLA stock are not) and a bell on NVDA, AAPL, TSLA. No hover buttons on these rows.
3. Centre, the main thing: **the K-line chart of NVDA**, as large as the page allows (aim for 800 × 440 px or more for candles plus volume).
   - Header: NVDA · NVIDIA Corp · 184.35 ▲ +5.96 (+3.34%) · Bid × Ask 184.35 × 184.36 · Day range 180.33 to 185.83 · Volume 171.79M, 94% of usual.
   - Chart toolbar: timeframes 1m 5m 15m 1h **1D** 1W and a "more" chevron; average lines MA 5 · MA 20 · MA 50 (5 and 20 on, 50 off); Vol (on); the tools Measure and Patterns as two buttons.
   - The read-out line for today (CHART.md).
   - All 60 daily candles, the volume pane under them, the 5-day and the 20-day average lines.
   - The three levels with labels (Sell stop 172.00 · 600 with a small grip that says it can be dragged; Avg cost 176.20 · 600; Alert 190.00 with a bell) and the last-price tag 184.35.
   - The highest and the lowest price in view, each with a short leader line and its value (185.83 and the lowest low of CHART.md).
   - Price axis on the right, month labels below, faint grid.
   - Hover: the candle under the pointer is marked and the read-out line may stay on today (a still picture cannot follow the pointer; a hairline or a brighter candle on :hover is enough).
4. Under the chart, one row: the day strip of the replay feature: "‹  Fri, Dec 4  ›", the word **Live**, "Day P&L +1,809.90", "3 fills today" with three small marks on a time line of the day at 6:15 AM, 9:41 AM and 12:48 PM (pre-market, regular, regular), and the session's hours as a quiet band (regular hours 9:30 AM to 4:00 PM ET; now 1:52 PM).
5. Right: the order ticket for NVDA, drawn calm and exact:
   - Buy / Sell choice (Buy chosen), Quantity 100, Order type Limit, Limit price 184.36, Trading hours **Regular hours** (a choice among four: Regular hours, Extended hours, Early, Early + Day), Time in force DAY;
   - under the Trading hours choice, the coverage bar and the status sentence of ~/GitHub/keel/design/docs/HOURS-SPEC.md section 2 (read that section; it is the only source for hours): a thin bar for one trade date from 8 PM to 8 PM in five parts (Early 1 h, Overnight 7 h, Pre-market 5.5 h, Regular 6.5 h, After-hours 4 h), the part the choice covers filled (here: Regular), and the sentence "Working now. Ends at 4:00 PM ET.";
   - Estimated cost 18,436.00 · Buying power after 363,814.00;
   - one button: **Review Buy…** (nothing is ever sent in one click: the button opens a review). 
   - Under the ticket, the position: NVDA 600 shares · Avg cost 176.20 · Unrealized +4,890.00 (+4.63%) · Sell stop 172.00 working · Alert above 190.00.
   Buy and Sell are told apart by their words and shapes; red stays for losses and warnings, so no large red button.

## Must not be on the board
The must-not list of CONTENT.md, and: no second chart, no option chain, no news.
