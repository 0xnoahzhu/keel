# Task: one milestone of the plan

The prompt names the milestone (for example T03). Read `docs/dev/RULES.md`, `docs/dev/ANSWERS.md`, `docs/dev/PLAN.md` (sections 1 and 2 and your milestone), the reports of the earlier milestones in `docs/dev/reports/`, and the documents your milestone names. The mockup's source is in `design/mockup-src/` (read its README first).

Do exactly that milestone: its files, its public interface, its tests. Keep the earlier milestones building and passing; change their code only where your milestone needs it, and say so in the report. Write nothing outside `Package.swift`, `Sources/`, `Tests/` and `docs/dev/`.

You are finished when these three commands succeed, which is what the coordinator runs after you:
`swift build --disable-sandbox -Xswiftc -warnings-as-errors`
`swift test --disable-sandbox -Xswiftc -warnings-as-errors`
`zsh docs/dev/accept.sh`
Then write `docs/dev/reports/<milestone>.md` (rule 10 of `RULES.md`), at most 40 lines.

If `docs/dev/reports/<milestone>-gate.log` exists, an earlier attempt at this milestone failed the coordinator's check: read it and repair that first. Do not commit.
