# Result cards: what each case shows

The window Make Card (in the prototype `Q-Peek`: History, a trade, Make Card…, or ⇧⌘K). Board with one card for each case: `Q-C-Cases`; one board for each style: `Q-C-1` to `Q-C-30`. Every trade and every candle on the boards is invented.

**Rules for all cards**
- The language is the one of the app, which follows macOS. Nothing on a card can be edited; the amount and the shares can be left out. What is left out stands nowhere on the card, also not on an axis or a tag.
- Copy puts a picture on the clipboard, Save writes one into Pictures: a still picture of the card seen from the front, without its shadow. Only the preview moves.
- No account number, no name. The card of a paper account says PAPER beside Keel.
- The money is IBKR's realized result, commissions already taken off. The percent is that result by what was paid in (short: by what the short sale brought in).

| Case | What is different |
|---|---|
| Bought and sold | Bought at, Sold at, Held |
| Sold short, bought back | Tag SHORT; Shorted at comes first, then Covered at; the boat sails the other way; its own words for a gain and a loss |
| Part of it sold | The third field says how much is still held |
| Day of the purchase not known (not in the imported statements) | Commission instead of Held |
| Bought and sold on one day | "Same day" instead of a number of days |
| Bought option | Symbol of the stock, tag CALL or PUT, strike and expiry under it, contracts instead of shares; percent of the premium |
| Option expired worthless | At expiry: Worthless; −100 %; words of its own |
| Sold option bought back | Tag SHORT CALL or SHORT PUT, turned like a short sale; a loss can be more than 100 % |
| Sold option expired | +100 %: the whole premium is kept |
| Exercised or assigned | No card: it has no result of its own, the later sale of the shares has one |
| Several legs | One card for each leg for now; a card for the whole combination only if it was ordered as one in Keel (later) |
| Zero | Words of its own, no plus and no minus |
| Still held | "not sold yet", last price and diluted cost; live in the window, fixed when saved |
| Today | Day P&L live, number of trades, the best position; fixed with its time when saved |
| Month, year, all time | Realized result, trades, stocks, best trade. A percent only where IBKR's statement states the return |
| One stock in all | Every trade of it: result, commissions, first and last day |
| Very large and very long values | The text gets smaller in steps (`fit.js`), never cut |

## The styles

30, in two groups in the window: the twelve quiet ones first, then the ones with Wick, the blue candle in a boat with a keel. The person picks one each time.

| Style | What it draws | Needs candles |
|---|---|---|
| Chart | The candles of the trade; the water line is the cost | yes |
| Graphite | The lines of a yacht's hull, cut into dark metal | no |
| White | A slip of the trade with the line of the price | yes |
| Glass | Five candles of glass, as on the icon | yes |
| Ink | Hills in ink; the nearest ridge is the result day by day; sun for a gain, rain for a loss | yes |
| Engraved | A yacht cut in fine lines, as on old shares; green ink for a gain, red ink and a storm for a loss | no |
| Horizon | The sun over the water line for a gain, under it for a loss; the glitter is the path of the price | yes |
| Bauhaus | A yacht of simple shapes; a calm sea or a rough one | no |
| Flow | A ribbon of light that goes up or down | no |
| Depths | A sea chart in layers: an island for a gain, the deep for a loss | no |
| Sand | A raked garden from above: the furrows follow the trade, one stone where it began, one where it ended; moss on them for a gain, a red maple leaf beside them for a loss | uses them |
| Linen | The cover of a cloth-bound book: the symbol pressed into the cloth, the path and the number in gold foil; green cloth for a gain, dark red for a loss | uses them |
| 18 with Wick | Night, Stickers, Boat ticket, Sea chart, Pixels, Woodblock, Paper, Front page, To the moon, Terminal, Clay, Collector card, Ship in a bottle, Embroidery, Postage stamp, Travel journal, Comic page, River lanterns | no |

- **Where the candles come from:** Keel's own store or IBKR, from the first purchase to the last sale. A card of a period or of a stock draws the realized result added up trade by trade and needs no candles.
- **No candles** (IBKR has none for an expired option): the styles that need them are dimmed, and the reason stands beside them. Sand and Linen use them where they are there; without them their path goes straight from the first price to the last, the two that are known, so they are never dimmed. Nothing is invented.
- **Under the pointer** the preview behaves like a card in the hand: it tilts, the light moves, and only then its edge is seen, as thick as a sheet of paper.
- **Contrast:** every text at least 4.5 : 1 (large numbers 3 : 1), measured on the pictures, for the quiet styles. The styles with Wick have a few words a little under it; to be raised when they are built.
- The Dial, an instrument with a hand, was refused by the owner, and so was the oval of guilloche on Engraved: a scene tells the result, not an instrument or an ornament.
