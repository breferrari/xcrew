import Foundation
import XcrewCore

/// `xcrew worktree prune`: what xcrew made for this repository's worktrees that are gone (`WorktreePrune`); `xcrew
/// worktree remove <path>`: a linked worktree and what xcrew made for it (`WorktreeRemove`). Each says what it would
/// remove, and removes it only with `--confirm`, as deleting a simulator loses the apps on it and their data.
struct WorktreeCommand: Command {
    let name = "worktree"
    let takesWords = true
    let flags: Set<String> = ["confirm", "force"]
    let usage = [
        "worktree prune [--confirm]   what xcrew made for this repository's gone worktrees (simulators, MobileBuildMCP workspace, cards, the launcher's stamp); removes it only with --confirm",
        "worktree remove <path> [--force] [--confirm]   git worktree remove (--force goes to git), then what prune removes for that worktree; only with --confirm",
    ]

    func run(_ invocation: Invocation) async throws -> Int32 {
        let words = invocation.arguments.positional
        if words.first == "remove" {
            guard words.count == 2 else { throw UsageError(description: "worktree remove takes the worktree's path") }
            return await remove(words[1], invocation)
        }
        guard words == ["prune"] else { throw UsageError(description: "worktree takes one verb: prune or remove") }
        guard !invocation.arguments.has("force") else { throw UsageError(description: "--force is remove's, for git") }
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

    func remove(_ path: String, _ invocation: Invocation) async -> Int32 {
        let context = invocation.context
        let confirming = invocation.arguments.has("confirm")
        let plan: WorktreeRemove.Plan
        do throws(WorktreeRemove.Refusal) {
            plan = try await WorktreeRemove.plan(path: path, force: invocation.arguments.has("force"), confirming: confirming, project: context.project, machine: context.machine)
        } catch {
            invocation.print(error.description)
            return 1
        }
        guard confirming else {
            invocation.print(WorktreeRemove.text(plan) + "\n\nNothing is removed without `--confirm`.")
            return 0
        }
        let outcome = await WorktreeRemove.apply(plan, project: context.project, machine: context.machine)
        invocation.print(outcome.text)
        return outcome.status
    }
}
