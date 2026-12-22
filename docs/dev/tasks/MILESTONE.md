# Task: one milestone of the plan

The prompt names the milestone (for example T05 or A03). Read `docs/dev/RULES.md`, `docs/dev/ANSWERS.md`, `docs/dev/PLAN.md` (section 1 and your milestone), the reports in `docs/dev/reports/` of the milestones yours builds on, and the documents and mockup files your milestone names. The mockup's source is in `design/mockup-src/` (README first). Pictures of the mockup, if there are any, are in `reference/ui-shots/`.

Do exactly that milestone: its files, its public interface, its tests. Keep everything that exists building and passing; change earlier code only where your milestone needs it, and say so in the report. Write only under `Package.swift`, `Sources/`, `Tests/`, `scripts/` and `docs/dev/`.

You are finished when the coordinator's check passes. It runs, outside your sandbox:
`swift build --disable-sandbox -Xswiftc -warnings-as-errors`
`swift test --disable-sandbox -Xswiftc -warnings-as-errors`
`zsh docs/dev/accept.sh`
and, for an interface milestone, `zsh scripts/snapshot.sh <folder>` followed by `python3 docs/dev/check-snapshots.py docs/dev/snapshots.tsv <folder> <milestone>`: every picture listed in `docs/dev/snapshots.tsv` must exist in light and dark and must not be blank, and your milestone must have registered its screens there. Run all of it yourself first if your sandbox allows it. The snapshot names in the plan are the minimum: register every window, pane, sheet, popover and notable state that your milestone builds.
Then write `docs/dev/reports/<milestone>.md`, at most 40 lines: what was built, the public interface, the tests, what is not done, questions.

If `docs/dev/reports/<milestone>-gate.log` exists, an earlier attempt at this milestone failed the check: read it, look at what is already in the working tree, and repair that instead of starting again. Do not commit. Do not start the app with a window (rule 15).

Stay inside this folder. This is an unattended run: your session is ended at once, and your work is left without a report, when one of your tools asks for a path outside the folder you were started in. So: no absolute path that leads elsewhere, no `..`, no link that leads out.
