# Second batch: the home page WITH a K-line

Everything in r12/CONTENT.md holds, with these changes. The owner looked at the first six styles, stopped at the pixel one and asked what a K-line (candlestick chart) would look like in it. So every board of the second batch shows a K-line as part of the home page: the chart is where a trader looks most, and a style has to prove itself there.

## Added: must be on the board
13. **A K-line panel for the selected stock, NVDA**: daily candles from r12/CHART.md (all 60 days, or the last 40 in a smaller panel), drawn in your style. It carries:
    - a header: NVDA · NVIDIA Corp · 184.35 ▲ +5.96 (+3.34%), and the timeframe choice "5m 15m 1h 1D 1W" with 1D selected;
    - the candles, and volume bars under them if there is room;
    - one average line (20-day; a 5-day one as well if it stays readable);
    - the three levels with labels: Sell stop 172.00, Avg cost 176.20, Alert 190.00, and the last-price tag 184.35 on the price axis;
    - a price axis on the right and month labels under the chart;
    - the read-out line for today (text in CHART.md).
    The chart area itself (without header) is at least 420 × 230 px. Bigger is better: give it the place of honour next to or under the account figures.
    Hover: the candle under the pointer is marked (a brighter candle, or a vertical hairline); that is enough.

## Relaxed, to make room
- The four working orders may shrink to the count ("Orders 4") plus the order tags on the position rows; the four full lines are optional.
- The watchlist may show six rows of "Mine" instead of nine; the other lists stay, by name with their counts.
- The selected stock's quote merges into the K-line panel's header (Bid × Ask 184.35 × 184.36 may be shown there).
- The smaller account line may go into two rows or a compact strip, but all seven figures stay.
- All eight positions stay, with all their columns, in aligned columns.

## Unchanged
Everything else: the exact figures, the must-not list, the rules of meaning (gains green, losses red, signs kept, a rising VIX red: the approved design says so, numbers sharp and aligned), English interface.
