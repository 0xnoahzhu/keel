# Task: review one milestone as a second engineer

The prompt names the milestone. Its code is committed (find it with `git log --oneline` and `git show --stat <commit>`). You did not write it. You work in a full copy of the repository, with its own `.git` and its own `reference/`; the author is already writing the next milestone, so change as little as a real defect needs.

Read `docs/dev/RULES.md`, the milestone's section in `docs/dev/PLAN.md`, its report in `docs/dev/reports/`, and the documents and mockup files it names. Then look for, in this order:
1. Behaviour that differs from the documents or the mockup. Cite document and section.
2. Rules in the documents that no test covers. Write those tests. A test that fails shows a defect: repair the code, never weaken the test.
3. Faults a trader would pay for: a wrong session or time zone (HOURS-SPEC; never assume 9:30 to 16:00), daylight-saving days, half days, prices not rounded to the tick, quantities, money in binary floating point, an order that could go out without the review step, stale data shown as live, a crash on empty or missing data.
4. Anything against RULES.md.
5. For an interface milestone: the pictures in `reference/snap/current/` (made by the coordinator's check) against the mockup source and `reference/ui-shots/`: missing controls, wrong wording, wrong order, clipped or overlapping text, light and dark, Chinese texts that are cut off.
Spend at most 25 minutes. Repair what you find, the most serious first. Do not rewrite working code to your taste, do not rename public types, do not start the next milestone.

Finish with the commands of `docs/dev/tasks/MILESTONE.md` passing, then write `docs/dev/reviews/<milestone>.md`, at most 40 lines: each finding (what, where, which document, repaired or left and why), the tests added, what you could not check. If you found nothing, say what you checked. Do not commit.

Tests must not hang. A whole test run takes seconds; one that makes no progress for three minutes is stuck: the coordinator's watchdog ends it (signal 15) and writes what each thread was doing to `.build/stuck-test.txt`. Read that file, repair the deadlock in the code and say in your report what it was; do not simply run the tests again. Never block a thread inside async code: no semaphore, no `DispatchGroup.wait()`, no `FileManager.replaceItemAt` (it waits for Launch Services; `DiskStore` uses `rename`). Before you finish, make sure that no process you started is still running: a test left behind blocks every later build.

Stay inside your folder, the full copy of the repository you were given. Your shell may start in another one: begin every command with `cd <your folder> &&`, give your file tools paths inside it, and never change the main checkout or another copy. End only processes you started yourself, by their exact process id after looking at the command line; never `pkill`, `killall` or another way to end processes by name, because other work of the owner runs on this computer. Use no other model and no other AI tool: Opus does all the work (the owner, 2026-12-22).
