import Foundation
import KeelRehearsalKit

// The mock gateway of a rehearsal behind a socket of this Mac (docs/dev/PLAN.md, A77). open.sh starts it; it is no part of the app.
do {
    try await RehearsalRun.run(RehearsalPlan(arguments: Array(CommandLine.arguments.dropFirst())))
} catch let mistake as RehearsalPlan.Mistake {
    FileHandle.standardError.write(Data("KeelRehearsal: \(mistake.text)\n".utf8))
    exit(2)
} catch {
    FileHandle.standardError.write(Data("KeelRehearsal: it cannot run (\(type(of: error)))\n".utf8))
    exit(1)
}
