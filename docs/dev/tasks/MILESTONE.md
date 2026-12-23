# Task: one milestone of the plan

The prompt names the milestone (for example T05 or A03). Read `docs/dev/RULES.md`, `docs/dev/ANSWERS.md`, `docs/dev/PLAN.md` (section 1 and your milestone), the reports in `docs/dev/reports/` of the milestones yours builds on, and the documents and mockup files your milestone names. The mockup's source is in `design/mockup-src/` (README first). Pictures of the mockup are in `reference/ui-shots/` (its README lists them); most have the names of the plan's snapshots with `-dark` or `-light` behind them.

For an interface milestone, open the pictures of your screens before you write code, and build what they show: the same parts in the same places, the same words, sizes and distances. The measures and colours are in `design/mockup-src/`. When your snapshots exist, open each one beside its picture and list the differences you left, with the reason, in your report. Prices and times may differ (the simulated market is not the mockup's data); the layout may not. A picture without a snapshot in the plan shows a state you must still build.

Do exactly that milestone: its files, its public interface, its tests. Keep everything that exists building and passing; change earlier code only where your milestone needs it, and say so in the report. Other sessions build other milestones at this moment, each in its own copy: "Working at the same time" in section 2 of `docs/dev/PLAN.md` says how to stay out of each other's way; it is binding for every milestone. Write only under `Package.swift`, `Sources/`, `Tests/`, `scripts/` and `docs/dev/`.

You are finished when the coordinator's check passes. It runs:
`zsh docs/dev/check.sh <milestone>` does all of this at once, in about four minutes, and prints one line for each part; run it at the end, and while you work only the tests you need:

`swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors`
`swift test --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors`
`zsh docs/dev/accept.sh`
and, for an interface milestone, `zsh scripts/snapshot.sh <folder>` followed by `python3 docs/dev/check-snapshots.py docs/dev/snapshots.tsv <folder> <milestone>`: every picture listed in `docs/dev/snapshots.tsv` must exist in light and dark and must not be blank, and your milestone must have registered its screens there. Run all of it yourself first, after your last change. The snapshot names in the plan are the minimum: register every window, pane, sheet, popover and notable state that your milestone builds.
For an interface milestone, also use the opened app before you call it finished (rule 19): `zsh docs/dev/hand/prepare.sh` after your last build, then `open.sh`, `do.sh` and `quit.sh` as `docs/dev/hand/README.md` describes. Click, type and drag through everything you changed and what stands beside it, look at the pictures, and write the tests with the real window (`Tests/KeelAppTests/Support/AppUser.swift`).
Then write `docs/dev/reports/<milestone>.md`, at most 40 lines: what was built, the public interface, the tests, what is not done, questions.

If `docs/dev/reports/<milestone>-gate.log` exists, an earlier attempt at this milestone failed the check: read it, look at what is already in the working tree, and repair that instead of starting again. Do not commit. Do not start the app with a window that anybody could see (rule 15): open it with the hidden hand.

Tests must not hang. A whole test run takes seconds; one that makes no progress for three minutes is stuck: the coordinator's watchdog ends it (signal 15) and writes what each thread was doing to `.build/stuck-test.txt`. Read that file, repair the deadlock in the code and say in your report what it was; do not simply run the tests again. Never block a thread inside async code: no semaphore, no `DispatchGroup.wait()`, no `FileManager.replaceItemAt` (it waits for Launch Services; `DiskStore` uses `rename`). Before you finish, make sure that no process you started is still running: a test left behind blocks every later build.

Stay inside your folder, the full copy of the repository you were given. Your shell may start in another one: begin every command with `cd <your folder> &&`, give your file tools paths inside it, and never change the main checkout or another copy. End only processes you started yourself, by their exact process id after looking at the command line; never `pkill`, `killall` or another way to end processes by name, because other work of the owner runs on this computer. Use no other model and no other AI tool: Opus does all the work (the owner, 2026-12-22).
