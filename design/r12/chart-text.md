# The K-line (candlestick) data: NVDA, daily, 60 trading days ending Friday Dec 4

One made-up but consistent series for every board that draws a K-line. Use these numbers exactly; do not invent others. (Written by r12/mkchart.py.)

Each row: date, open, high, low, close, volume in millions of shares. The last row is today, still trading (1:52 PM ET): open 180.95, high 185.83, low 180.33, last 184.35, volume so far 171.79M. The close of the day before is 178.39, so today is +5.96 (+3.34%), as on the home page.

```json
@@ROWS@@
```

Facts you may rely on (they follow from the rows):
- Highest price of the 60 days: 185.83 (today). Lowest: @@LO@@ (@@LOD@@). Of the last 40 days the lowest is @@LO40@@ (@@LO40D@@).
- 20-day average of the close today: @@MA20@@; 5-day: @@MA5@@. Compute the averages from the closes; an average line starts where it has enough days.
- No trading on Sep 7 and Nov 26. Weekends are simply not there: candles are evenly spaced, and the time axis labels months (Sep, Oct, Nov, Dec).
- A small panel may show only the last 40 rows.

Levels that belong on the chart (the user's own things, from the home page's facts):
- **Sell stop 172.00**, 600 shares, working since Nov 18: an order line across the chart, labelled. The price has stayed above it (the low of Nov 20 was 172.55).
- **Average cost 176.20** of the position (600 shares): a quieter position line, labelled.
- **Alert above 190.00**: a thin line with a small bell, above all candles.
- **Last 184.35**: a tag on the price axis, in the day's colour (up, so green).

Rules of meaning for a K-line:
- A candle whose close is at or above its open is an up candle and green; otherwise it is a down candle and red: the same green and red as gains and losses elsewhere on the board. Volume bars take the colour of their candle.
- The body spans open to close, the wick spans low to high; a body is never thinner than 1 px (2 px in a pixel style). Candles are evenly spaced and do not touch each other.
- The price axis is on the right, with round values; grid lines are faint. The three levels and the last-price tag must be readable and must not sit on top of each other.
- A read-out line over the chart gives the day under the pointer; as a still picture it shows today: "Fri Dec 4 · O 180.95  H 185.83  L 180.33  C 184.35 · +5.96 (+3.34%) · Vol 171.79M".
- How to draw it in a board: keep the rows as an array in renderVals(), compute each candle's x, y and height there, and draw with <sc-for> (svg rects or divs whose position comes from the computed values). Nothing is built by script outside renderVals().
