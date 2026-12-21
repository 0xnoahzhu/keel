# Part: timeline (prefix tl-)
Day replay along one trade date: 8:00 PM the evening before (Sunday 6:00 PM for a Monday) to 8:00 PM, with the five sessions, the day's P&L curve and the day's events.

## Fragments
| Fragment | Box |
|---|---|
| `timeline.main` | width 480-1200. Height 96: header line + track. Under 80 (Base: 900 x 40): one row, the track between the date and the controls |
| `timeline.line` | the collapsed form, any width, 28 high (date, day P&L, events, Live / Back to Today, expand) |
| `timeline.bar` | toolbar form 360-760 x 28: date button, track, Live / Return to Live |
| `timeline.days` | sidebar list 200-320 wide: Live and the six trade dates before, P&L, source (IB / Keel / Stmt), Earlier… |
| `timeline.overlay` | the calendar popover `timeline.calendar` (also opened by Trade › Replay Day…) |

## Options
`timeline: {box: {w, h}}`. One instance per window.

## Slice `st.timeline`
`{play, speed: 1|10|60, month: {y, m} | null}`. Collapse is core's `replay.collapsed` (⇧⌘R): show `main` or `line` from it.

## Behaviour (stage 1)
- A press on the track jumps the playhead there; dragging scrubs (`A.do.replay(day, minute)`); reaching now on today returns to live.
- Event marks: hover names the event and its time; a click selects it (`select('event', ref)`) and moves the playhead; right-click: Replay This Moment.
- Play / pause (Space with the timeline focused), speeds 1×, 10×, 60× (1, 10, 60 minutes of the day per second), stepping through `A.after` only.
- ‹ › step one trade day (`A.do.stepDay`, also ⌥← ⌥→ from core's menu); the date opens the calendar; Live / Back to Today.
- Calendar: weekdays, day P&L on a tint whose strength follows its size, sign always shown; holidays greyed with their name as help tag; ½ for half days; "no record"; "IB statement" for statement days; today ringed; the replayed day outlined; month arrows. A click replays that day at the same time of day.
- Left / Right step 5 minutes (Shift: 60) with the timeline focused.

- Narrow main (under 640 wide) hides the event count and shows one speed button that cycles.
- A half day hatches the rest after 5:00 PM as Closed; a lost connection is a hatched gap; the nightly restart a mark; today's future is dimmed.

## States
Live (Live tag), replaying (Back to Today; bar: tinted Return to Live), disconnected (still works: replay needs no connection), dark and light. While playing, Esc pauses.

## Commands
| Command | Does | Menu |
|---|---|---|
| Previous / Next Day | `A.do.stepDay(∓1)` | Trade (⌥← ⌥→) |
| Replay Day… | opens `timeline.calendar` | Trade |
| Back to Today | `A.do.live()` | Trade |
| Collapse Replay Timeline | `replay.collapsed` | View (⇧⌘R) |
| Play / Pause | Space, timeline focused | — |
| Replay This Moment | context menu of an event mark | — |

## What a shell provides
`box.w` (and `h` for main). Show `line` instead of `main` while `st.replay.collapsed`.

## IB rows
Fills of past days name their source (`KD.dayInfo(d).source`): days list "IB / Keel / Stmt" with the full words as help tag; calendar "IB statement".

## Known limits
Core's replay minute is clamped at −240, so a Monday's Sunday 6:00–8:00 PM is drawn but the playhead cannot go there (Core request). Event marks of a busy day overlap; the topmost takes the pointer.
