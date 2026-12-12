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
        guard let plan = await WorktreePrune.plan(project: context.project, machine: context.machine) else {
            invocation.print("Not in a git repository: worktree prune cleans up after a repository's worktrees.")
            return 1
        }
        invocation.print(invocation.arguments.has("confirm") ? await WorktreePrune.apply(plan, machine: context.machine) : WorktreePrune.text(plan))
        return 0
    }
}
