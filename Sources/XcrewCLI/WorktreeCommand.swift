import Foundation
import XcrewCore

/// `xcrew worktree prune`: what xcrew made for this repository's worktrees that are gone (`WorktreePrune`), said, and
/// removed only with `--confirm`, as deleting a simulator loses the apps on it and their data.
struct WorktreeCommand: Command {
    let name = "worktree"
    let takesWords = true
    let flags: Set<String> = ["confirm"]
    let usage = [
        "worktree prune [--confirm]   what xcrew made for this repository's gone worktrees (simulators, MobileBuildMCP workspace, cards, the launcher's stamp); removes it only with --confirm",
    ]

    func run(_ invocation: Invocation) async throws -> Int32 {
        guard invocation.arguments.positional == ["prune"] else { throw UsageError(description: "worktree takes one verb: prune") }
        let context = invocation.context
        let plan: WorktreePrune.Plan
        do throws(WorktreePrune.Refusal) {
            plan = try await WorktreePrune.plan(project: context.project, machine: context.machine)
        } catch {
            invocation.print(error.description)
            return 1
        }
        guard invocation.arguments.has("confirm") else {
            invocation.print(WorktreePrune.text(plan))
            return 0
        }
        let outcome = await WorktreePrune.apply(plan, machine: context.machine)
        invocation.print(outcome.text)
        return outcome.failed ? 1 : 0
    }
}
