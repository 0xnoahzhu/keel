import KeelCore

/// `Help › Note a Problem…` and its menu (`PLAN.md` A53).
public enum ProblemSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "problem") { ctx in
            _ = await ctx.store.dispatchCommand(.noteProblem)
        },
        SnapshotCase(name: "problem-noted") { ctx in
            ctx.store.tellThatProblemIsNoted(exportedTo: "Keel Log Dec 4.zip")
        },
        SnapshotCase(name: "menu-help") { ctx in
            ctx.store.setOpenMenu(.help)
        }
    ]
}
