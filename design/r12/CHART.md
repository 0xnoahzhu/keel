# The K-line (candlestick) data: NVDA, daily, 60 trading days ending Friday Dec 4

One made-up but consistent series for every board that draws a K-line. Use these numbers exactly; do not invent others. (Written by r12/mkchart.py.)

Each row: date, open, high, low, close, volume in millions of shares. The last row is today, still trading (1:52 PM ET): open 180.95, high 185.83, low 180.33, last 184.35, volume so far 171.79M. The close of the day before is 178.39, so today is +5.96 (+3.34%), as on the home page.

```json
[["2026-09-11",153.06,154.53,151.8,152.4,230.73],
["2026-09-14",151.72,153.83,151.33,152.59,226.36],
["2026-09-15",153.49,154.65,148.49,149.73,199.48],
["2026-09-16",149.69,151.18,147.95,149.42,201.53],
["2026-09-17",149.57,151.65,148.92,151.06,160.31],
["2026-09-18",150.54,151.18,147.29,148.37,177.96],
["2026-09-21",147.91,150.51,147.59,149.1,149.01],
["2026-09-22",148.89,151.09,147.98,150.39,230.38],
["2026-09-23",150.66,153.06,149.05,151.69,145.4],
["2026-09-24",151.92,153.35,151.12,152.29,173.08],
["2026-09-25",151.84,154.95,150.5,154.06,208.99],
["2026-09-28",153.79,156.21,153.43,154.57,198.77],
["2026-09-29",155.16,156.31,153.31,154.77,168.92],
["2026-09-30",154.14,159.28,152.59,157.91,255.93],
["2026-10-01",158.6,159.89,158.11,158.7,204.3],
["2026-10-02",157.84,160.73,156.87,159.37,172.57],
["2026-10-05",159.97,160.33,157.59,159.04,223.51],
["2026-10-06",158.16,159.09,154.78,155.93,193.63],
["2026-10-07",155.24,157.29,154.37,156.98,208.49],
["2026-10-08",157.13,157.42,154.38,155.39,188.98],
["2026-10-09",155.74,156.31,153.84,155.2,226.76],
["2026-10-12",154.76,155.99,153.46,155.09,234.25],
["2026-10-13",155.32,158.82,153.74,158.13,255.93],
["2026-10-14",158.28,161.69,157.88,161.06,146.45],
["2026-10-15",160.63,161.88,158.67,160.08,172.87],
["2026-10-16",160.32,163.36,159.24,162.72,140.42],
["2026-10-19",162.58,166.03,161.57,165.23,163.05],
["2026-10-20",165.31,168.03,164.04,166.35,194.82],
["2026-10-21",165.57,167.23,165.2,166.9,208.49],
["2026-10-22",166.12,166.37,164.79,166.12,152.75],
["2026-10-23",166.18,167.1,164.31,165.57,183.73],
["2026-10-26",165.38,166.69,162.09,163.6,202.43],
["2026-10-27",164.17,166.56,162.62,165.34,223.74],
["2026-10-28",164.56,165.9,161.61,163.0,146.26],
["2026-10-29",162.83,166.37,161.8,166.04,252.57],
["2026-10-30",166.17,168.71,165.07,167.78,140.34],
["2026-11-02",167.55,168.34,166.57,167.21,142.0],
["2026-11-03",167.94,171.27,166.81,169.92,158.47],
["2026-11-04",170.59,171.91,169.47,170.92,159.09],
["2026-11-05",170.25,174.04,169.49,173.29,150.4],
["2026-11-06",172.45,175.38,170.83,174.6,183.26],
["2026-11-09",174.38,179.11,172.99,177.59,145.39],
["2026-11-10",177.9,178.67,175.13,176.63,143.68],
["2026-11-11",177.15,178.99,175.95,177.43,207.53],
["2026-11-12",177.22,182.02,176.07,181.33,180.71],
["2026-11-13",180.51,182.98,179.95,181.9,203.02],
["2026-11-16",181.66,181.97,178.26,178.77,274.72],
["2026-11-17",179.08,179.45,176.84,177.67,208.69],
["2026-11-18",177.65,178.09,176.27,176.74,187.39],
["2026-11-19",176.95,178.11,172.77,174.4,146.78],
["2026-11-20",173.82,174.96,172.55,173.4,182.15],
["2026-11-23",173.1,175.49,172.77,174.31,206.19],
["2026-11-24",174.19,178.03,172.95,176.66,190.25],
["2026-11-25",176.08,176.38,173.81,174.65,208.69],
["2026-11-27",174.49,178.86,174.02,177.2,169.03],
["2026-11-30",176.53,178.54,175.84,177.46,173.81],
["2026-12-01",177.56,177.94,176.39,177.16,178.83],
["2026-12-02",176.77,177.54,174.44,175.6,215.71],
["2026-12-03",175.67,179.0,174.27,178.39,221.23],
["2026-12-04",180.95,185.83,180.33,184.35,171.79]]
```

Facts you may rely on (they follow from the rows):
- Highest price of the 60 days: 185.83 (today). Lowest: 147.29 (2026-09-18). Of the last 40 days the lowest is 153.46 (2026-10-12).
- 20-day average of the close today: 177.31; 5-day: 178.59. Compute the averages from the closes; an average line starts where it has enough days.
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
