# Keel development: how the work is organised

Standing: current. Started 2026-12-21 on the owner's instruction (`docs/DECISIONS.md`).

- **Who does what.** All code is written by `agy` (the Antigravity command-line agent) with the model Gemini Carbon (`gemini-4-carbon-high`). The assistant in this repository coordinates: it writes each task brief, starts agy, and accepts or returns the result. The assistant uses its own model as little as possible: it writes no code and starts no agents of its own for coding.
- **Order.** Logic first (no interface, no Gateway). The AppKit interface follows once the open prototype changes are done.
- **Rules for the coding agent:** `docs/dev/RULES.md`. **Plan:** `docs/dev/PLAN.md` (written by agy in task T00, accepted by the assistant).
- **A task** is a file `docs/dev/tasks/T<nn>-<name>.md`; its report is `docs/dev/reports/T<nn>.md`.
- **Starting a task** (from the repository root, in the background):
  `agy -p "Read docs/dev/tasks/T<nn>-<name>.md in this repository and do exactly what it says." --model gemini-4-carbon-high --mode auto --sandbox --print-timeout 0`
  Never `--dangerously-skip-permissions`. Never sign in on the owner's behalf. Logs are kept outside the repository.
- **Acceptance** (the assistant runs it; a task is not done before it passes): `swift build` and `swift test` clean; `zsh docs/dev/accept.sh`; the report read; the public interface and two or three files read by eye; the questions in the report answered or passed to the owner.
- **Never:** connect to IB Gateway or TWS, place an order, sign in to a brokerage account. The owner tests against a Gateway when they decide to.
- **Batches.** `KEEL_DEV_LOGS=<folder outside the repository> zsh docs/dev/run-batch.sh T01 T02 ...` runs milestones one after another: agy does one (`docs/dev/tasks/MILESTONE.md`), the script builds and tests with warnings as errors, runs `accept.sh`, checks that nothing outside `Package.swift`, `Sources/`, `Tests/` and `docs/dev/` changed, allows one retry with the failure log, and commits what passes on `main` (Conventional Commits; the owner, 2026-12-21: "put everything on main"). The assistant then reads the reports and the code it wants to see; what it does not accept is repaired in a following commit. The plan's questions are answered in `docs/dev/ANSWERS.md`.
- **While a batch runs, change nothing else in the repository** (no record update, no copy from the design tree): the driver's check treats any change outside its own paths as a failure, and its commit takes everything that is changed.
