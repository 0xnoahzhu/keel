# The Sounds of Keel

Chosen by the owner on 2026-12-24 by ear: a set of glass and water, made after two sounds of macOS the owner likes (Glass and Purr), and the lock of a desk drawer with a little of that glass on it. The wood block of 2026-12-23 is given up. What stays from then: a lock sounds like a lock, and everything else is one to three plain strokes.

| File | When | What one hears | Audible | Peak |
|---|---|---|---|---|
| `lock` | Keel is locked | the little key goes round, 40 ms later the cam lies against the drawer front, with a glass note that is shut at once | 135 ms | -6.7 dBTP |
| `unlock` | the PIN was right | the same back: the cam first, the click last, and the click rings on in glass | 294 ms | -7.8 |
| `fill` | an order was filled | two glasses, 122 ms apart, the second higher | 688 ms | -15.1 |
| `order` | an order was accepted, changed or cancelled | a fingertip on the rim of a glass, twice, quiet | 289 ms | -17.3 |
| `systemNotice` | any other notice | two drops of water that rise and roll away | 488 ms | -15.7 |
| `priceAlert` | an alert has come true | a small high glass, three quick strokes that grow | 676 ms | -15.3 |
| `connectionLost` | the connection to IBKR is gone | two drops that fall, the second goes under | 630 ms | -11.5 |
| `reject` | IBKR refused an order | a low glass with a hand on it, twice, and nothing after it | 251 ms | -8.6 |
| `optionRisk` | an option is about to expire | one calm glass, twice, slow | 677 ms | -12.9 |
| `marginWarning` | the margin gets thin | a low bell, three times, firm | 696 ms | -10.0 |

Up means that something happened, down or low that something is wrong, the number how urgent it is. All tones belong together: G, A, B, D and E in whole-number ratios to a G of 392 Hz, and strokes and echoes are counted in its periods, so that a tone, the next stroke and the echo meet in step.

- Everything is computed (`lock/`: the drawer; `glass/`: the glass, the water, the room and the score of all ten): nothing was recorded, sampled or taken from a library. The two sounds of macOS were measured, no part of their files is used. The random numbers are fixed, so `zsh make.sh <empty folder>` builds the same ten files again, byte for byte (48 kHz, 24 bit, stereo).
- "Audible" is the time until the sound has fallen 40 dB below its peak. All begin within 1.2 ms and end in silence.
- `docs/dev/sounds.sh <folder>` turns ten such files into the ones in the app. Another set needs no change of code; the limits of the suite `SoundFileTests` say how long and how loud each one may be.
- Nobody but the owner has listened to them; everything else here is measured.
