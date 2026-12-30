# The activity statement of IBKR as a CSV file

What Keel reads for the tab History (`docs/DECISIONS.md`, 2026-12-22, evening). Sources: IBKR's report guide (https://www.ibkrguides.com/reportingreference/reportguide/trades_default.htm for the columns, .../codes_default.htm for the codes), and the structure of one real statement of a year, which was read on the owner's computer only: nothing of its content stands here or anywhere in the repository. The Chinese names come from public programs that read these files, second hand; no Chinese statement was seen. Tests use invented files only (account `DU0000000`).

## Which file

- Client Portal, Performance & Reports, Statements, Activity Statement, Custom Date Range (365 days at most), Download CSV. The file is called `<account>_<first day>_<last day>.csv`.
- **Not** the file of the page Transactions (`<account>.TRANSACTIONS.<period>.csv`): it has no time of day, no realized profit, no expired options and a masked account number. Its first section is also called `Statement`, but its title is `Transaction History`, and it has a section `Transaction History`. Keel names it and refuses it.

## The form of the file

- UTF-8 with a byte order mark, lines end in LF (CRLF is read as well), fields in double quotes when they hold a comma.
- One file holds many tables. The first field of a line is the name of the section, the second the kind of the line: `Header`, `Data`, `SubTotal`, `Total`, `Notes`. A section can have several `Header` lines, each with other columns: every `Data` line belongs to the last `Header` line above it in its section. Columns are found by name, never by place.
- `Statement`: `BrokerName`, `BrokerAddress`, `Title` (`Activity Statement`), `Period` (`January 1, 2026 - December 22, 2026`; one day: `December 22, 2026`), `WhenGenerated` (`2026-12-23, 01:25:23 EST`).
- `Account Information`: `Name`, `Account`, `Account Type`, `Customer Type`, `Account Capabilities`, `Base Currency`. The name is never read, stored or shown.
- `Trades` for stocks and options: `DataDiscriminator`, `Asset Category`, `Currency`, `Symbol`, `Date/Time`, `Quantity`, `T. Price`, `C. Price`, `Proceeds`, `Comm/Fee`, `Basis`, `Realized P/L`, `MTM P/L`, `Code`. A second `Header` with the same columns stands before the options. The table for currencies has other columns (`Comm in USD`, `MTM in USD`, some names empty).
- `Financial Instrument Information`: two tables. Stocks: `Asset Category`, `Symbol`, `Description`, `Conid`, `Security ID`, `Underlying`, `Listing Exch`, `Multiplier`, `Type`, `Code`. Options: `Asset Category`, `Symbol`, `Description`, `Conid`, `Underlying`, `Listing Exch`, `Multiplier`, `Expiry`, `Delivery Month`, `Type` (`C` or `P`), `Strike`, `Code`. One `Symbol` field can hold several names of one stock, with commas between them (`OLD, NEW`).
- `Open Positions` has a `DataDiscriminator` as well (`Summary`, with more detail also `Lot`). Its lines are no trades: a table whose name Keel does not know counts as trades only by lines that say `Order`, `Trade`, `Execution` or `ClosedLot`.
- `Net Asset Value` holds two tables: the values of the account, which are passed over, and one with a single column and a single line, IBKR's own rate of return for the period of the statement (`A61`; the place is from public descriptions of the file, not seen by the assistant). An invented example: `Net Asset Value,Header,Time Weighted Rate of Return` and `Net Asset Value,Data,6.2%`. The result card of a finished year and of all time shows it when the statement is about exactly these days. The Chinese words are not known: from a Chinese statement there is no rate.
- `Dividends`, `Withholding Tax` and `Payment In Lieu Of Dividends` (`A238`; the form comes from public descriptions of the file and was confirmed on 2026-12-30 with a real statement, of which only counts and shapes were read: the sums of the lines are those of its `Total` lines): columns by name `Currency`, `Date`, `Description`, `Amount`, USD only; `Total` and `SubTotal` lines (which IBKR also writes with `Data` in the second field, such as `Total` or `Total in USD` with an empty date) are passed over. The stock stands only in `Description`, e.g. `ABC(US0000000000) Cash Dividend USD 0.25 per Share (Ordinary Dividend)`: a withheld tax ends with the code of its country (` - US Tax`), and the bracket at the end can say more than one thing (`(Ordinary Div - NRA Withholding Exempt)`). Keel takes the symbol before the bracket and, where `Financial Instrument Information` gives `Security ID`, prefers that so a renamed stock finds its own. A correction or reversal is a line of its own with the opposite sign and counts as it stands. Unreadable lines are left out and counted in the log, never guessed. `Change in Dividend Accruals` is passed over.
- Many other sections (fees, lending, …) are passed over.

## The lines of the trades

- `DataDiscriminator` is `Order` (one line for each order, its fills together), and in statements with more detail also `Trade` or `Execution` (single fills) and `ClosedLot`. When a statement has `Order` lines, only they count; when it has none, `Trade`, then `Execution`. `ClosedLot`, `SubTotal` and `Total` never count.
- `Asset Category`: `Stocks`, `Equity and Index Options`; others (`Forex`, `Futures`, `Bonds`, `Warrants`, …) are left out, and so is every line in another currency than `USD`. The import says how many were left out.
- `Date/Time`: `2026-07-07, 13:38:05`, Eastern Time, to the second. An expiry is booked at `16:20:00` with price 0.
- `Quantity`: negative for a sale; thousands separators (`1,200`) and fractions (`0.0371`) occur.
- `Proceeds` is minus quantity times price times multiplier. `Comm/Fee` is negative for a cost and can be positive (a rebate). `Realized P/L` of a closing line is proceeds plus commission plus basis; an opening line has 0.
- An option's symbol is `NVDA 20NOV26 200 C`.
- `Code`: signs with a semicolon between them. Used: `O` opening, `C` closing (both on one line when an order closes and turns the position), `A` assigned, `Ex` exercised, `Ep` expired, `P` partial execution, `R` dividend reinvested, `RI` recurring investment, `FP` the fraction was executed against IBKR, `SL` specific tax lot, `L` ordered by IBKR (margin), `Ca` cancelled, `Co` corrected. All others are kept as they stand and not shown.
- A trade that is cancelled later stands in the file twice: the line itself and one with `Ca` and the opposite quantity. Both leave the history.

## The same trade twice

- The same trade: same account, same second, same contract, same signed quantity, same price. The n-th such line of one file is number n, so two orders that really are alike stay two, and the same file again adds nothing.
- A statement that was made later (`WhenGenerated`) wins: commission, realized profit and codes of a trade that is there already are replaced (IBKR corrects them for some days). An older one, imported afterwards, changes nothing of them.
- Nothing is taken out because another file lacks it: trades of the evening belong to the next trade date, and where IBKR draws the line of a period is not known. Only a line with `Ca` takes out a trade, also one that came from an earlier file.
- A statement whose period covers an older one takes its place in the list of statements; the trades of the older one stay and belong to it.
- Every trade is kept with its account. The statement of an account other than the one on show is filed under its own account, and the page says so with the masked number.

## Chinese statements (second hand)

The words `Header`, `Data`, `Order` and the column `DataDiscriminator` stay English, so the table of the trades is found by them in every language.

| English | Chinese (as escapes) |
|---|---|
| Account Information | `\u8d26\u6237\u4fe1\u606f`, `\u5e10\u6237\u4fe1\u606f` |
| Trades | `\u4ea4\u6613`, `\u6210\u4ea4` |
| Financial Instrument Information | `\u91d1\u878d\u4ea7\u54c1\u4fe1\u606f` |
| Period, Account, Base Currency | `\u671f\u95f4`, `\u8d26\u6237`, `\u57fa\u7840\u8d27\u5e01` |
| Asset Category, Currency, Symbol | `\u8d44\u4ea7\u5206\u7c7b`, `\u8d27\u5e01`, `\u4ee3\u7801` (the first of the two columns with this name) |
| Date/Time, Quantity, T. Price | `\u65e5\u671f/\u65f6\u95f4`, `\u6570\u91cf`, `\u4ea4\u6613\u4ef7\u683c` |
| Proceeds, Comm/Fee, Basis | `\u6536\u76ca`, `\u4f63\u91d1/\u7a0e`, `\u57fa\u7840` |
| Realized P/L | `\u5df2\u5b9e\u73b0\u7684\u635f\u76ca`, `\u5df2\u5b9e\u73b0\u76c8\u4e8f` |
| Code | `\u4ee3\u7801` (the second one) |
| Stocks | `\u80a1\u7968` |
| Equity and Index Options | `\u80a1\u7968\u548c\u6307\u6570\u671f\u6743`, `\u671f\u6743` |
| Forex | `\u5916\u6c47` |
| Total | `\u603b\u6570`, `\u5408\u8ba1` |

A period in Chinese reads `<month in Chinese> 2, 2025 - <month in Chinese> 1, 2026`. A table that has the columns by place but unknown names is refused with a sentence that asks for the statement in English, never guessed.
