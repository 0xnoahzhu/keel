# The buttons that show only an icon

Made in A189 as an audit, brought up to date in A194 (2026-12-27). Until A194 the icons were symbols of Apple and drawings of several hands, and
the audit judged many of them by eye as the same; its five differences were not the real ones. Now there is one set: `KeelIcon` in
`Sources/KeelUI/Icons/` has every shape letter by letter from the prototype's sheet, and `docs/dev/accept.sh` refuses any other.
`KeelIconTests` compares each with what macOS draws of the source; the sheets `a194-icons-*.png` show each button beside the prototype's.
The icons beside words stand in `A194-words.md`.

"24; icon 13" is a button of 24 points with the grid of the icon 13 points wide; "20 to 24" was 20 before A194.

| Button | Icon | Size | The prototype's |
|---|---|---|---|
| Show or hide the side bar | `sidebar` | 36; icon 22 | same |
| Notifications | `bell` | 36; icon 22 | same |
| Notifications, Do Not Disturb | `bell-slash` | 36; icon 22 | same |
| Lock Keel | `lock-open` | 36; icon 22 | same |
| Make Card | `card` | 20 to 24; icon 13 | same |
| List as tiles | `grid` | 26; icon 13 | same |
| Add a symbol | `plus` | 26; icon 13 | same |
| Rename a list, edit an alert | `pencil` | 20 to 24; icon 13 | same |
| Delete a list, an alert | `trash` | 20 to 24; icon 13 | same |
| Delete a notification | `trash` | 24 to 26; icon 13 | same |
| Portfolio as a list | `list` | 45 x 30; icon 16.5 | same |
| Portfolio as a gallery | `grid` | 45 x 30; icon 16.5 | same |
| Preview | `eye` | 30; icon 16.5 | same |
| Show an order on the chart | `chart-line` | 22 to 24; icon 13 | same |
| Drop a change that waits | `xmark` | no glass; icon 13 | same |
| Hide a column | `xmark` | 20; icon 13 | same |
| Show a column | `plus` | 20; icon 13 | same |
| Set in a window of its own | `pop-out` | 30; icon 16.5 | same |
| Open a chart in Trade | `arrow-up-right` | 20 to 24; icon 13 | same |
| Take a chart out of the set | `xmark` | 20; icon 13 | same |
| Dismiss a notification | `xmark` | 20 to 24; icon 13 | same |
| Pin an interval | `star` | no glass; icon 13 | same |
| Interval is pinned | `star-fill` | no glass; icon 13 | same |
| Drop a dragged line | `xmark` | 18; icon 13 | same |
| Day, month, expiry before | `chevron-left` | 24; icon 13 | same |
| Day, month, expiry after | `chevron-right` | 24; icon 13 | same |
| Play | `play` | 24; icon 13 | same |
| Pause | `pause` | 24; icon 13 | same |
| Hide the details | `chevron-down` | 24; icon 13 | same |
| Leg: one less | `minus` | 24 as it was; icon 13 | same |
| Leg: one more | `plus` | 24 as it was; icon 13 | same |
| Leg: take out | `xmark` | 24 as it was; icon 13 | same |
| Close a panel | `close` | 14; icon 14 | same |
| Preview: More | `ellipsis` | 32 to 30 x 32; icon 16 | same |
| Notification settings | `gear` | 30; icon 16 | same |
| Mark All Read, narrow page | `envelope-open` | 24; icon 16 | same |
| New Alert: number up, down | `chevron-up, chevron-down` | 20 to 18 x 26; icon 10 | same |
| Number fields: less, more | `minus, plus` | 48 x 26; icon 13 | same |
| Lock screen stocks: add | `plus` | 24 x 26; icon 13 | same |
| Lock screen stocks: remove | `minus` | 24 x 26; icon 13 | same |
| Take a chip away | `xmark` | 18; icon 13 | same |
| Clear a search field | `clear` | 18; icon 18 | same |
| Replay This Moment | Apple's `clock.arrow.circlepath` | 20 | words instead of an icon: a step of its own |

Three differences the audit named are none any more: the prototype has the bell with a stroke while Do Not Disturb is on, the envelope for Mark
All Read on a narrow page, and the cross that clears a search field.
The minus and plus of the common number field share a capsule of 42; the order window's own is 48 as in the prototype.
