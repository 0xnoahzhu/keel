# The Sounds of Keel

Chosen by the owner on 2026-12-23 by ear: the lock of a desk drawer, and strokes on a wood block. Before that ten families with tunes had been turned down as "too complicated": a lock sounds like a lock, everything else is one to three plain strokes.

| File | When | What one hears | Audible | Peak |
|---|---|---|---|---|
| `lock` | Keel is locked | the little key goes round: a small click, 40 ms later the cam lies against the drawer front | 76 ms | -5.1 dBTP |
| `unlock` | the PIN was right | the same back: the cam first and lighter, the click last | 63 ms | -5.1 |
| `fill` | an order was filled | high, once | 56 ms | -7.1 |
| `order` | an order was accepted, changed or cancelled | a tick, the stick on the edge | 15 ms | -8.5 |
| `systemNotice` | any other notice | middle, once, soft | 65 ms | -12.8 |
| `priceAlert` | an alert has come true | middle, high: up, 120 ms apart | 175 ms | -7.8 |
| `connectionLost` | the connection to IBKR is gone | high, low: down, 150 ms apart | 225 ms | -5.0 |
| `reject` | IBKR refused an order | low twice, quick, 105 ms apart | 179 ms | -7.6 |
| `optionRisk` | an option is about to expire | middle twice, calm, 230 ms apart | 295 ms | -5.6 |
| `marginWarning` | the margin gets thin | low three times, firm, 190 ms apart | 457 ms | -5.0 |

High means that something happened, low that something is wrong, the number how urgent it is. The three blocks have their lowest tone at 1030, 772 and 505 Hz.

- Everything is computed (`lock/`, `strokes/`): nothing was recorded, sampled or taken from a library. The random numbers are fixed, so `zsh make.sh <empty folder>` builds the same ten files again, byte for byte (48 kHz, 24 bit, stereo).
- "Audible" is the time until the sound has fallen 40 dB below its peak. All begin within 0.6 ms and end in silence.
- `docs/dev/sounds.sh <folder>` turns ten such files into the ones in the app. Another lock or other strokes need no change of code.
- Nobody but the owner has listened to them; everything else here is measured.
