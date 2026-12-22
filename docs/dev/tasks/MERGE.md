# Task: bring a finished milestone together with what others have built meanwhile

The prompt names the milestone. Its session finished it in this copy of the repository. Meanwhile other milestones have gone into `main`, and the coordinator has put this milestone's commit on top of them; the check runs there, once. `docs/dev/reports/<milestone>-gate.log` says what is left to do. Read it, then the reports of the milestones whose files are concerned (`docs/dev/reports/`) and "Working at the same time" in section 2 of `docs/dev/PLAN.md`.

- **It lists files with conflict markers.** The part above `=======` is what `main` has now, the part below is this milestone. Keep the work of both. Where both have solved the same thing, keep what `main` has and make this milestone's code use it. In a list (strings, menu entries, package targets) both parts usually stay, one after the other, each entry once. No marker may remain in any file.
- **It shows a check that fails.** Each half worked alone. Find out what does not fit together and repair it in this milestone's files. Change what others have built only where it is really wrong, and then with a test.

- **The five other languages are gone** (the owner, 2026-12-22, Rule 16). If `Sources/KeelCore/Resources/{ar,bn,es,fr,hi}.lproj` are here again because this milestone had added texts to them, delete these folders; the texts for `en` and `zh-Hans` stay. The same with code, tests and pictures for them or for right to left: `main` has taken them out, and they stay out.

- **A known issue that no longer occurs** (`withKnownIssue` in `Tests/KeelAppTests/Using/`) loses its wrapper, whoever repaired it.

Take nothing out that another milestone has built, do not weaken a test, and do not begin anything new. Then run what `docs/dev/tasks/MILESTONE.md` lists (build, tests, `accept.sh`, and the snapshots for an interface milestone). If this milestone's public interface has changed, correct its report in `docs/dev/reports/`.

Do not commit and do not run a git command that changes anything; `git status`, `git diff`, `git log` and `git show` are fine. Stay inside this folder, leave no process running.
