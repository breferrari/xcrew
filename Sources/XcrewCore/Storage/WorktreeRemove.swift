import Foundation

/// `xcrew worktree remove`: a linked worktree of this repository and what xcrew made for it. xcrew refuses two cases
/// itself, the checkout it runs in and one a build or test runs in; every other refusal is `git worktree remove`'s, said
/// as git says it. Once git removed the worktree, what `WorktreePrune` would remove for it goes, planned before, while
/// the worktree was there to plan from.
public enum WorktreeRemove {
    /// Why nothing is removed.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        /// The path is, or holds, the checkout the command runs in.
        case runsHere
        /// An xcodebuild builds or tests there.
        case building(String)
        /// Without `--confirm`, `git worktree list` names no linked worktree at the path.
        case notListed(String)
        case prune(WorktreePrune.Refusal)

        public var description: String {
            switch self {
            case .runsHere: "That's the checkout this runs in: run it from another checkout of the repository."
            case let .building(path): "A build or test runs in \(path): remove it once that's done."
            case let .notListed(path): "git lists no linked worktree at \(path)."
            case let .prune(refusal): refusal.description
            }
        }
    }

    public struct Plan: Sendable, Equatable {
        /// The worktree's top folder, canonical.
        public let path: String
        public let force: Bool
        /// Its branch and the commits on it no other branch or remote has; none when detached.
        public let branch: String?
        public let unpushed: Int
        /// What goes once git removed it.
        public let parts: WorktreePrune.Plan
    }

    /// What removing it did, and the status to exit with: git's when git refused.
    public struct Outcome: Sendable, Equatable {
        public let text: String
        public let status: Int32
    }

    /// The plan for removing the worktree at `path`, relative to the checkout `project` when not absolute. Without
    /// `confirming`, a path `git worktree list` doesn't name as a linked worktree is refused; with it, git refuses it.
    public static func plan(path: String, force: Bool, confirming: Bool, project: Project, machine: Machine) async throws(Refusal) -> Plan {
        let runner = machine.runner
        let target = ProjectLayout.canonicalPath(URL(fileURLWithPath: path, relativeTo: project.root).standardized.path)
        let here = ProjectLayout.canonicalPath(project.root.path)
        guard here != target, !here.hasPrefix(target + "/") else { throw .runsHere }
        async let listed = runner.run("git", "-C", project.root.path, "worktree", "list", "--porcelain")
        async let commands = runner.run("ps", "-axo", "pid=,ppid=,etime=,command=")
        async let programs = runner.run("ps", "-axo", "pid=,comm=")
        let checkout = Worktree.checkouts(listed: await listed.stdout).dropFirst().first { ProjectLayout.canonicalPath($0.top) == target && !$0.isBare }
        guard confirming || checkout != nil else { throw .notListed(target) }
        let processes = ProcessList(ps: await commands.stdout, comm: await programs.stdout)
        if processes.processes.contains(where: { $0.isXcodebuild && $0.command.contains(target + "/") }) { throw .building(target) }
        let parts: WorktreePrune.Plan
        do {
            parts = try await WorktreePrune.plan(project: project, machine: machine, removing: target)
        } catch {
            throw .prune(error)
        }
        if parts.checkouts.contains(where: { $0.workspaces.contains { $0.skipped == WorktreePrune.Workspace.building } }) { throw .building(target) }
        let branch = checkout?.branch
        var unpushed = 0
        if let branch {
            let counted = await runner.run("git", "-C", project.root.path, "rev-list", "--count", "refs/heads/\(branch)", "--not", "--exclude=refs/heads/\(branch)", "--branches", "--remotes")
            unpushed = Int(counted.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }
        return Plan(path: target, force: force, branch: branch, unpushed: unpushed, parts: parts)
    }

    /// What `plan` would do.
    public static func text(_ plan: Plan) -> String {
        var lines = ["Would run `\(command(plan).joined(separator: " "))`, which refuses as git does, a locked worktree included."]
        if let branch = plan.branch, plan.unpushed > 0 {
            lines.append("Its branch \(branch) has \(plan.unpushed) commit\(plan.unpushed == 1 ? "" : "s") no other branch or remote has; removing the worktree keeps the branch.")
        }
        lines.append(plan.parts.checkouts.isEmpty ? "xcrew made nothing for it that's left." : WorktreePrune.text(plan.parts))
        return lines.joined(separator: "\n\n")
    }

    /// `git worktree remove` for the plan, run from the checkout this runs in.
    static func command(_ plan: Plan) -> [String] {
        ["git", "worktree", "remove"] + (plan.force ? ["--force"] : []) + [plan.path]
    }

    /// Removes the worktree with git, then what xcrew made for it; git's refusal is said as git says it, and nothing
    /// else is touched.
    public static func apply(_ plan: Plan, project: Project, machine: Machine) async -> Outcome {
        let argv = command(plan)
        let removed = await machine.runner.run([argv[0], "-C", project.root.path] + argv.dropFirst(), stdin: nil)
        guard removed.succeeded else {
            let said = removed.stderr.isEmpty ? removed.stdout : removed.stderr
            return Outcome(text: said.trimmingCharacters(in: .newlines), status: removed.status == 0 ? 1 : removed.status)
        }
        let parts = await WorktreePrune.apply(plan.parts, machine: machine)
        let text = plan.parts.checkouts.isEmpty ? "Removed \(plan.path); xcrew had made nothing for it that was left." : "Removed \(plan.path).\n\n" + parts.text
        return Outcome(text: text, status: parts.failed ? 1 : 0)
    }
}
