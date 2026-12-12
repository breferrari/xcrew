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
        /// `ps` couldn't list the running processes, so a build there can't be ruled out.
        case processesUnread
        /// Without `--confirm`, `git worktree list` names no linked worktree at the path.
        case notListed(String)
        case prune(WorktreePrune.Refusal)

        public var description: String {
            switch self {
            case .runsHere: "That's the checkout this runs in: run it from another checkout of the repository."
            case .processesUnread: "The running processes couldn't be read, so a build or test there can't be ruled out."
            case let .building(path): "A build or test runs in \(path): remove it once that's done."
            case let .notListed(path): "git lists no linked worktree at \(path)."
            case let .prune(refusal): refusal.description
            }
        }
    }

    public struct Plan: Sendable, Equatable {
        /// The worktree's top folder, canonical.
        public let path: String
        /// Whether `--force` goes to git: a worktree with changes is removed, a locked one still isn't.
        public let force: Bool
        /// Its branch, none when detached.
        public let branch: String?
        /// The commits on its branch no other branch or remote has, or why git couldn't count them.
        public let unpushed: Result<Int, Uncounted>
        /// What goes once git removed it.
        public let parts: WorktreePrune.Plan
    }

    /// Why git couldn't count a branch's commits: the first line it said.
    public struct Uncounted: Error, Equatable, Sendable {
        public let reason: String
    }

    /// What removing it did, and the status to exit with: git's when git refused.
    public struct Outcome: Sendable, Equatable {
        public let text: String
        public let status: Int32
    }

    /// The plan for removing the worktree at `path`, relative to the folder the command works in when not absolute.
    /// Without `confirming`, a path `git worktree list` doesn't name as a linked worktree is refused; with it, git refuses it.
    public static func plan(path: String, force: Bool, confirming: Bool, project: Project, machine: Machine) async throws(Refusal) -> Plan {
        let runner = machine.runner
        let target = ProjectLayout.canonicalPath(URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: machine.workingDirectory.path, isDirectory: true)).absoluteURL.standardizedFileURL.path)
        let isIn = { (folder: String) in folder == target || folder.hasPrefix(target + "/") }
        guard ![project.root, machine.workingDirectory].contains(where: { isIn(ProjectLayout.canonicalPath($0.path)) }) else { throw .runsHere }
        async let listed = runner.run("git", "-C", project.root.path, "worktree", "list", "--porcelain")
        async let commands = runner.run("ps", "-axo", "pid=,ppid=,etime=,command=")
        async let programs = runner.run("ps", "-axo", "pid=,comm=")
        let checkout = Worktree.checkouts(listed: await listed.stdout).dropFirst().first { ProjectLayout.canonicalPath($0.top) == target && !$0.isBare }
        guard confirming || checkout != nil else { throw .notListed(target) }
        let (ps, comm) = await (commands, programs)
        guard ps.succeeded, comm.succeeded else { throw .processesUnread }
        let builds = ProcessList(ps: ps.stdout, comm: comm.stdout).processes.filter(\.isXcodebuild)
        let spellings = Set([target, path.hasPrefix("/") ? path : target] + (target.hasPrefix("/private/") ? [String(target.dropFirst("/private".count))] : []))
        let namesIt = builds.contains { build in
            spellings.contains { build.command.contains($0 + "/") || build.command.contains($0 + " ") || build.command.hasSuffix($0) }
                || build.command.split(whereSeparator: { $0 == " " || $0 == "=" }).contains { $0.hasPrefix("/") && isIn(ProjectLayout.canonicalCreating(URL(fileURLWithPath: String($0)))) }
        }
        if namesIt { throw .building(target) }
        guard let folders = await ProcessList.readFolders(of: builds, using: runner) else { throw .processesUnread }
        if folders.values.contains(where: isIn) { throw .building(target) }
        let parts: WorktreePrune.Plan
        do {
            parts = try await WorktreePrune.plan(project: project, machine: machine, removing: target)
        } catch {
            throw .prune(error)
        }
        if parts.checkouts.contains(where: { $0.workspaces.contains { $0.skipped == WorktreePrune.Workspace.building } }) { throw .building(target) }
        let branch = checkout?.branch
        var unpushed: Result<Int, Uncounted> = .success(0)
        if let branch {
            let counted = await runner.run(unpushedCount(branch: branch, in: project.root), stdin: nil)
            let count = Int(counted.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            unpushed = if counted.succeeded, let count { .success(count) } else { .failure(Uncounted(reason: WorktreePrune.reason(counted))) }
        }
        return Plan(path: target, force: force, branch: branch, unpushed: unpushed, parts: parts)
    }

    /// `git rev-list` counting the commits on `branch` no other branch or remote has, run in `checkout`. `--exclude` takes
    /// the branch's name without `refs/heads/` before `--branches` (git-rev-parse(1)); the full ref excludes nothing.
    static func unpushedCount(branch: String, in checkout: URL) -> [String] {
        ["git", "-C", checkout.path, "rev-list", "--count", "refs/heads/\(branch)", "--not", "--exclude=\(branch)", "--branches", "--remotes"]
    }

    /// What `plan` would do.
    public static func text(_ plan: Plan) -> String {
        var lines = ["Would run `\(command(plan).joined(separator: " "))`, which refuses as git does, a locked worktree included."]
        if let branch = plan.branch {
            switch plan.unpushed {
            case let .success(count) where count > 0:
                lines.append("Its branch \(branch) has \(count) commit\(count == 1 ? "" : "s") no other branch or remote has; removing the worktree keeps the branch.")
            case .success: break
            case let .failure(uncounted): lines.append("git couldn't count the commits only its branch \(branch) has: \(uncounted.reason)")
            }
        }
        let parts = plan.parts.checkouts.flatMap { checkout in [checkout.root] + WorktreePrune.lines(checkout).map { "  " + $0 } }
        lines.append(parts.isEmpty ? "xcrew made nothing for it that's left." : (["Then what xcrew made for it:"] + parts).joined(separator: "\n"))
        let deletes = plan.parts.checkouts.contains { $0.simulators.contains { if case .present = $0 { true } else { false } } }
        lines.append("Nothing is removed without `--confirm`." + (deletes ? " Deleting a simulator loses the apps on it and their data." : "")
            + " The run times and ledgers xcrew's hooks kept for it go at the next session's start.")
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
            let said = (removed.stderr.isEmpty ? removed.stdout : removed.stderr).trimmingCharacters(in: .newlines)
            return Outcome(text: said.isEmpty ? "git worktree remove exited with status \(removed.status), saying nothing" : said, status: removed.status)
        }
        let parts = await WorktreePrune.apply(plan.parts, machine: machine)
        let text = plan.parts.checkouts.isEmpty ? "Removed \(plan.path); xcrew had made nothing for it that was left." : "Removed \(plan.path).\n\n" + parts.text
        return Outcome(text: text, status: parts.failed ? 1 : 0)
    }
}
