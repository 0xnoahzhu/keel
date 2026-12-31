# Diluted cost of a stock

The owner, 2026-12-23: "I bought a stock at 100 the first time and sold it at 150, then bought it again at 125: what is my diluted cost?" It is 75.00.

**Name.** "Diluted cost" is the word brokers use for money paid less money received over the shares held; the owner chose it on the same day. Most of them begin again after a position was closed; Keel counts the closed rounds too, because the owner asked for that. It is also the price at which selling everything evens out all that was ever paid and received for the stock, before the fee of that sale.

**Formula.** (all money paid for buying − all money received from selling, commissions in both) ÷ shares held now. It goes across the moments with no shares; a partial sale counts at once.
With 100 shares each time: (10,000 − 15,000 + 12,500) ÷ 100 = **75.00**. Avg cost stays as it is: IBKR's number for the shares held now.
Check: Diluted cost = Avg cost − everything realized with the stock ÷ shares held (to the rounding of IBKR's average).

**What counts.** Trades of the stock itself in the account that is shown: the imported statements (tab History) and today's fills, in the order of their time. A trade counts once. A trade in shares that comes from an assigned or exercised option, or from a reinvested dividend, stands in the statement as a trade and counts at its price. **Not counted:** money of options, dividends, interest and fees that are not commissions.

**The line below it: with options and dividends** (the owner, 2026-12-30). The number itself, the column and the head of the preview stay the stock alone, because it is compared with the price of the stock. In the explanation one line follows the sum:
`With options and dividends | Options −143.90, dividends +127.50 | 145.49`
= Diluted cost − (money of the settled options + dividends) ÷ shares held now, signed for a short position as the formula above.
- *Options:* those of this stock that are settled: closed, expired, assigned or exercised, over the same statements and today's fills. What they brought in less what they cost, commissions included, **by the money of their trades, never by IBKR's Realized P/L**: an assigned option has 0 there, because IBKR moves its premium into the basis of the shares. The shares of the assignment stand among the trades of the stock at the strike, so the premium is counted here once and nowhere else. Example: a put of 100 sold at 3.00 and assigned: Diluted cost 100.00, with options 97.00. Of a part that was closed only that part counts, at the average of its opening; what is open does not.
- *Dividends:* as they were paid, less the withholding tax, from the statements alone: IB Gateway does not tell of paid dividends. What is announced or accrued does not count. A payment in lieu counts like a dividend; for a short position it is money paid. A reinvested dividend is income here and a purchase above.
- With only one of the two the line says "With options" or "With dividends"; with neither it is not there. When the diluted cost has no number, neither has this line, and it is not there.
- "Options and dividends are not counted." goes. "Open options are not counted." stands there only while an option of this stock is open.
- When the trades of an option do not add up (it was closed in the statements and opened before them), the line has a dash and says why.

## Where it stands
1. *Preview of a stock position, head, on every tab:* "Held 600 @ 176.20 · Diluted cost 145.46 ›". The share of net liquidation left this line; it is a fact of Overview already.
2. *A click on it* opens the tab Details, where the group stands under Position. The other tabs lead back. The number is not repeated among the facts of Position.
3. *Positions, column Diluted cost* after Avg cost, on by default; Columns… lists it, a click on its head sorts, rows without a number come last in both directions. With the default columns it is the first to go when not all fit, also beside the open preview. Once the person has changed the columns it is a column like the others. Its room is 82 points, so that the head also fits with the sign of sorting.
4. Options have none: the cell has a dash, their preview no line.

**The explanation,** at most ten lines: one line for each round (from no shares to no shares) with its days, average prices without commission and what it earned after commissions; the round of the shares held now with what was paid less what was received; the sum; the line of what is not counted. With more than five closed rounds the last four keep their lines and the older ones become one.

## Fills that Keel keeps (`A247`, 2026-12-31)
A fill counts from the moment Keel hears of it and stays: it is kept in `history.sqlite` (table `fill`), with its commission and corrections. A day that an imported statement covers counts as the statement says it. A fill that IB still lists today counts as IB's. So the number stays the next day without a statement, as long as Keel heard of every fill since the last one; otherwise the sum does not fit the position and the dash stands with its reason, as before.

## Cases
| Case | What Keel shows |
|---|---|
| The trades do not add up to the shares held | A dash. The reason stands in the group and as the help of the cell, with the days that are missing after the last statement, or, when none are, "Import earlier statements." |
| No statement, shares from before today | A dash, "The trades before today are not imported." |
| No statement, all bought today | The number, "Since today", "Earlier trades are not imported." |
| They add up, but days after the last statement are not imported | The number, and the line names those days. Shares bought and sold again within them cannot be noticed. |
| They add up, but the stock was also traded before the first statement | Cannot be noticed: "Since Apr 1, 2026" says what the number rests on. |
| Below zero | The number with its minus, and one sentence. |
| Short | The same formula: what one share may cost at most when bought back without a loss on the whole. Gains raise it, losses lower it. |
| One trade closes and turns the position | It is split, its commission by shares: one part ends the round, the other begins the next. |
| Fraction of a share | Exact quantities, up to four decimals shown. The comparison with the position is exact, on decimals. |
| Split of the stock | The money does not change, the number of shares does. Keel reads only the trades of a statement, not its section of corporate actions, so with a split while shares were held the sum does not fit: a dash. A split between two rounds does no harm. The same holds for shares moved in or out, mergers and spin-offs. The sentence stays the general one; Keel does not guess. |
| Replay of today | Positions and fills of that moment. An earlier day has no positions. |

## Words
| English | Chinese |
|---|---|
| Diluted cost | `\u644a\u8584\u6210\u672c` |
| How the diluted cost came about | `\u644a\u8584\u6210\u672c\u662f\u600e\u4e48\u6765\u7684` |
| Since Apr 1, 2026, commissions included | `2026\u5e744\u67081\u65e5\u8d77\uff0c\u542b\u4f63\u91d1` |
| Bought 400 @ 216.59, sold @ 274.05 | `\u4e70\u5165 400 @ 216.59\uff0c\u5356\u51fa @ 274.05` |
| Bought 350 @ 214.50, sold 50 @ 222.80 | `\u4e70\u5165 350 @ 214.50\uff0c\u5356\u51fa 50 @ 222.80` |
| Sold 100 @ 50.00, bought back @ 40.00 | `\u5356\u7a7a 100 @ 50.00\uff0c\u4e70\u56de @ 40.00` |
| 4 earlier rounds | `\u66f4\u65e9\u7684 4 \u8f6e` |
| Since Oct 26 / Today | `10\u670826\u65e5\u8d77 / \u4eca\u5929` |
| 105,720.25 paid / received | `\u5171\u4ed8 105,720.25 / \u5171\u6536` |
| ÷ 600 shares | `÷ 600 \u80a1` |
| With options and dividends / With options / With dividends | `\u542b\u671f\u6743\u548c\u80a1\u606f / \u542b\u671f\u6743 / \u542b\u80a1\u606f` |
| Options −143.90, dividends +127.50 | `\u671f\u6743 −143.90\uff0c\u80a1\u606f +127.50` |
| Open options are not counted. | `\u672a\u5e73\u4ed3\u7684\u671f\u6743\u4e0d\u8ba1\u5165\u3002` |
| Dec 1 – Dec 3 are not imported yet. | `12\u67081\u65e5\u81f33\u65e5\u5c1a\u672a\u5bfc\u5165\u3002` |
| Earlier trades are not imported. | `\u66f4\u65e9\u7684\u6210\u4ea4\u6ca1\u6709\u5bfc\u5165\u3002` |
| The imported trades add up to 100 shares, not 200. | `\u5bfc\u5165\u7684\u6210\u4ea4\u5408\u8ba1 100 \u80a1\uff0c\u4e0d\u662f 200 \u80a1\u3002` |
| Import earlier statements. | `\u8bf7\u5bfc\u5165\u66f4\u65e9\u7684\u7ed3\u5355\u3002` |
| The trades before today are not imported. | `\u4eca\u5929\u4ee5\u524d\u7684\u6210\u4ea4\u8fd8\u6ca1\u6709\u5bfc\u5165\u3002` |
| Below zero: NVDA earned more than these shares cost. | `\u4f4e\u4e8e\u96f6\uff1aNVDA \u8d5a\u5230\u7684\u94b1\u591a\u4e8e\u8fd9\u4e9b\u80a1\u7968\u7684\u82b1\u8d39\u3002` |
| Below zero: NVDA lost more than these shares brought in. | `\u4f4e\u4e8e\u96f6\uff1aNVDA \u4e8f\u6389\u7684\u94b1\u591a\u4e8e\u8fd9\u4e9b\u80a1\u7968\u7684\u6240\u5f97\u3002` |
| (tip of the column) What the shares cost after all earlier trades of the stock. Sold at this price, nothing is won or lost | `\u8ba1\u5165\u8be5\u80a1\u7968\u6b64\u524d\u5168\u90e8\u6210\u4ea4\u540e\u7684\u6bcf\u80a1\u6210\u672c\u3002\u6309\u6b64\u4ef7\u5356\u51fa\uff0c\u4e0d\u8d5a\u4e0d\u8d54` |

## What the app needs (tests by example; no commission unless given)
100 @ 100, −100 @ 150, 100 @ 125 → 75.00. · −100 @ 250 instead → −25.00 with its sentence. · 100 @ 100, −50 @ 250 → −50.00. · −100 @ 50, 100 @ 40, −100 @ 60 → 70.00. · 100 @ 100 (1.00), −150 @ 120 (1.50) → short 50 at 159.95. · 1 @ 100, 0.2345 @ 110 → 101.90. · 100 @ 100 with 1,000 held → a dash.
Sample account with both statements: NVDA 145.46, AAPL 218.19, MSFT 407.98, META 588.00, QQQ 390.33, AMD 133.38, SPY a dash. As it starts (through Nov 30) only NVDA and AAPL have a number.
