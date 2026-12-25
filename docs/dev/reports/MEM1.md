# MEM1: The Memory of the Window

Built by agy (`gemini-4-neon-xhigh`) and, its first half, by a Claude session, which measured and tried all of it. The complete check comes after the join with the other steps.

## What took the memory
Not the candles, and not copies of the chart. macOS keeps two or three pictures of each view that draws itself, as large as the view. Behind every page, every sheet and every question lay one as large as the window, for nothing but its colour. The shadow, the blur and the mask of a menu were as large, and each tile of the Charts page had two of its own below the chart.

## Built
- `KeelGroundView` (`KeelUI/Layers`): the colour and the hairlines of a ground lie in layers. What is drawn besides goes into `paint(_:)`, and `paintedParts` says where: only these parts get a picture. Pages, panes, sheets, questions, the lock screen, the order window and the option chain stand on it, and so do News, Facts and the message page of Portfolio.
- The shadow, the blur and the mask of a card (`KeelLayerSurface`, `KeelSheetsAndAlerts`) cover the card with its shadow, not the window.
- A tile of the Charts page has its ground and its outline in layers. Above the candles only the head and the readout are painted.
- `ChartSeries` hands the candles on as they are when none has to be left out.

## The rule from now on
A view that fills itself with a colour is a `KeelGroundView` and has no `draw(_:)` of its own. `UsingTheGroundsTests` fails when any other view of a page, of the option chain or of the order window paints more than a third of the window. Charts and the rows of tables show something everywhere and go on drawing themselves.

## Measured
Hidden copies on the mock gateway, window 2560 x 1410 points, debug builds, the same steps in both; the middle one of three runs, the pictures of the window in brackets. macOS keeps two or three pictures of the chart (30.5 MB each) as it likes: single runs differ by that much.

| | before | after |
|---|---|---|
| Trade | 324 MB (136) | 298 MB (120) |
| News on Trade | 338 MB (151) | 238 MB (74) |
| Facts on Trade | 333 MB (159) | 277 MB (120) |
| Charts, small lines | 285 MB (107) | 226 MB (69) |
| Charts, three large tiles | 484 MB (302) | 289 MB (122) |
| alert window open | 330 MB (136) | 254 MB (89) |
| order window open | 467 MB (258) | 305 MB (132) |
| preview open | 313 MB (126) | 240 MB (69) |
| locked for two seconds | 458 MB (255) | 320 MB (144) |
| locked, its chart moved and zoomed | 503 MB (300) | 312 MB (144) |
| opened again | 360 MB (171) | 277 MB (96) |

## Tried and left out
- **Candles.** Nine symbols with five intervals each: what is alive in the heap grows from 35 to 55 MB, the candles in it from 7 to 12.5. A store on disk for them was built and taken out again.
- **The resting picture of the chart**, dropped after ten seconds: quotes use it all the time, and the memory of a dropped one stays with the allocator (`Malloc Large (empty)` in `vmmap`). `malloc_zone_pressure_relief` gives nothing back.
- **The charts of closed windows and sheets**, thrown away: macOS lets the pictures of hidden views go by itself.
- Every page and sheet opened and closed twice: 323 to 353 MB before the change, no more. Nothing piles up with use.

## Looked at
- 472 built-in pictures: 424 are the same to the pixel. In 44 (order window, Manage Lists) the shadow of the card falls downwards now, as it does in the window; in `lock-screen-reset` (2) it falls upwards now, and the window shows it right. `timeline-weekend` (2) is never twice the same, before the change either.
- 48 pictures of the real window, dark and light, before and after: every page, the order window and its review, the alert window, search, Manage Lists, large tiles, the lock and its question, a news article opened and closed. Only what moves with the market differs.

## Tests
- New: `GroundViewTests`, `UsingTheGroundsTests`, `UsingChartTeardownTests` (a popped-out chart and a removed tile are let go).
- After the last change: all suites of `KeelAppTests` and `KeelUITests` and the suites of `KeelCoreTests` that know the chart passed, and `accept.sh`. The other targets are unchanged and did not run.

## A long day on a real Gateway
A copy of the version before this one logged 660 to 770 MB there; the mock never brought the same version above 503. Its load lines, read later (one every five minutes, 17 hours), show no climb: 265 to 485 MB in the first two hours, 620 to 827 MB for nine hours, up and down in steps of 47 or 57 MB, 274 MB less at once in the evening, 359 MB from then on. Steps of that size fit pictures as large as the window, which this change takes away behind the pages and sheets. That it is so has to be seen in the same lines after this version has run for a day.

## Found on the way, not repaired
- `OptionsOnARealConnectionTests/oneVolatility` and `ListsFirstGatewayTests/questionOfTheOutage` fail now and then when many tests run at once, and pass alone.
- While only a small chart window is open, the whole grid of the Charts page is worked out all the same.
- "Cancel all orders?" lists the orders in a changing order.
