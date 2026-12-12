import Foundation

/// What xcrew made for this repository's worktrees that are gone, as one Claude Code or `git worktree remove` removed:
/// the simulators `setup --worktree` recorded, the MobileBuildMCP workspaces, the project cards and the launcher's stamp.
/// A checkout is found only through what names it, never by looking for missing folders. It counts when the simulator
/// record or git's prunable list names its worktree, or it's under the main checkout's `.claude/worktrees/`, where Claude
/// Code makes its worktrees; when git doesn't list it live; and when the folder it went with is gone by `GoneFolders`'
/// rule. A folder missing elsewhere in the main checkout, as after a switch to a branch without it, was never a worktree.
/// Its run times and ledgers are the mod's, which drops them at a session's start.
public enum WorktreePrune {
    /// Why there's no plan.
    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case notInGit
        /// `git worktree list` failed, with the first line it said.
        case gitFailed(String)

        public var description: String {
            switch self {
            case .notInGit: "Not in a git repository: worktree prune cleans up after a repository's worktrees."
            case let .gitFailed(reason): "git couldn't list this repository's worktrees: \(reason)"
            }
        }
    }

    /// A simulator the record gives a gone worktree, and what becomes of it.
    public enum Simulator: Sendable, Equatable {
        /// On this Mac, by its name and whether it's booted: deleted.
        case present(udid: String, name: String, booted: Bool)
        /// No longer on this Mac: only its line in the record goes.
        case absent(udid: String)
        /// A live worktree's config names it, by id or by name, as one moved or another of the same folder name: kept.
        case used(udid: String, name: String, by: String)
        /// simctl couldn't list the simulators: kept, line and all.
        case unknown(udid: String)
        /// On this Mac and used by no live worktree, but recorded without setup's mark, so it may be one two clones came
        /// to share under the earlier lookup by name: kept, line and all, and named with the commands that delete it.
        case unmarked(udid: String, name: String, booted: Bool)
    }

    /// A MobileBuildMCP workspace whose logs name a gone checkout.
    public struct Workspace: Sendable, Equatable {
        public let key: String
        public let bytes: Int
        /// Why it's left: MobileBuildMCP's purge has no sign of a build writing DerivedData, so one a build writes into,
        /// or every one when the running processes can't be read, is skipped.
        public let skipped: String?

        /// Why every workspace is skipped when `ps` fails, which leaves the cleanup unfinished.
        static let unreadProcesses = "the running processes couldn't be read"
        /// Why a workspace a build writes into is skipped.
        static let building = "a build is writing into it"
    }

    /// A gone checkout and what xcrew made for it.
    public struct Checkout: Sendable, Equatable {
        /// The folder as what names it names it.
        public let root: String
        public var simulators: [Simulator] = []
        public var workspaces: [Workspace] = []
        /// Its project cards, one a branch.
        public var cards: [URL] = []
        public var stamp: URL?
    }

    public struct Plan: Sendable, Equatable {
        public let checkouts: [Checkout]
        /// The simulator record's file, in the repository's common git folder.
        public let record: URL
    }

    /// What `apply` did, and whether any part failed.
    public struct Outcome: Sendable, Equatable {
        public let text: String
        public let failed: Bool
    }

    /// The plan for the repository `project` is in; or, `removing` the linked worktree whose top that is, the plan for it
    /// alone, as if gone already: it isn't live, and its own config naming its simulator keeps nothing.
    public static func plan(project: Project, machine: Machine, removing: String? = nil) async throws(Refusal) -> Plan {
        let runner = machine.runner
        guard let recordFile = await WorktreeSimulatorRecord.file(for: project.root, using: runner) else { throw .notInGit }
        async let listed = runner.run("git", "-C", project.root.path, "worktree", "list", "--porcelain")
        async let devices = runner.run("xcrun", "simctl", "list", "devices", "--json")
        async let report = StorageReport.read(.all, using: runner)
        async let liveWorkspaces = ProjectWorkspaces.live(of: project, using: runner)
        let git = await listed
        guard git.succeeded else { throw .gitFailed(reason(git)) }
        let checkouts = Worktree.checkouts(listed: git.stdout)
        let main = checkouts.first.flatMap { $0.isBare ? nil : ProjectLayout.canonicalPath($0.top) }
        let live = checkouts.filter { !$0.isBare && !$0.isPrunable }.map { ProjectLayout.canonicalPath($0.top) }.filter { $0 != removing }
        let isRemoved = { (path: String) in removing.map { path == $0 || path.hasPrefix($0 + "/") } ?? false }
        let record = WorktreeSimulatorRecord.read(recordFile)
        let tops = Set(record.entries.map(\.worktree) + checkouts.filter(\.isPrunable).map { ProjectLayout.canonicalPath($0.top) })

        var found: [String: Checkout] = [:]
        let listedDevices = await devices
        let isList = (try? JSONSerialization.jsonObject(with: Data(listedDevices.stdout.utf8)) as? [String: Any])?["devices"] is [String: Any]
        let catalog = listedDevices.succeeded && isList ? SimulatorCatalog(json: Data(listedDevices.stdout.utf8), includingUnavailable: true).devices : nil
        let prefix = await runner.run("git", "-C", project.root.path, "rev-parse", "--show-prefix")
        let used = liveSimulators(of: live, prefix: prefix.succeeded ? prefix.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : "", files: machine.files)
        for entry in record.entries {
            let simulator: Simulator
            if let catalog {
                if let device = catalog.first(where: { $0.udid == entry.udid }) {
                    let name = device.name
                    if let user = used.first(where: { $0.names.contains(entry.udid) || $0.names.contains(name) }) {
                        simulator = .used(udid: entry.udid, name: name, by: user.checkout)
                    } else if !entry.made {
                        simulator = .unmarked(udid: entry.udid, name: name, booted: device.state == "Booted")
                    } else {
                        simulator = .present(udid: entry.udid, name: name, booted: device.state == "Booted")
                    }
                } else {
                    simulator = .absent(udid: entry.udid)
                }
            } else {
                simulator = .unknown(udid: entry.udid)
            }
            found[entry.worktree, default: Checkout(root: entry.worktree)].simulators.append(simulator)
        }
        let cards = ProjectCard.folder(on: machine)
        for name in (machine.files.names(in: cards) ?? []).sorted() where name.hasSuffix(".json") {
            let file = cards.appending(path: name)
            if let card = ProjectCard.read(file) { found[card.folder, default: Checkout(root: card.folder)].cards.append(file) }
        }
        for (checkout, file) in LauncherStamps.all(in: machine.cacheFolder) {
            found[checkout, default: Checkout(root: checkout)].stamp = file
        }
        if let report = await report {
            let grouped = ProjectWorkspaces.grouped(report, origins: await ProjectWorkspaces.origins(of: report, live: await liveWorkspaces, machine: machine))
            let gone = grouped.gone + grouped.live.filter { isRemoved(ProjectLayout.canonicalPath($0.checkout.root)) }.map { ($0.workspace, ProjectLayout.canonicalPath($0.checkout.root)) }
            var processes: ProcessList?
            if !gone.isEmpty {
                async let commands = runner.run("ps", "-axo", "pid=,ppid=,etime=,command=")
                async let programs = runner.run("ps", "-axo", "pid=,comm=")
                let (listed, named) = await (commands, programs)
                processes = listed.succeeded ? ProcessList(ps: listed.stdout, comm: named.stdout) : nil
            }
            for (workspace, root) in gone {
                let skipped: String? = if let processes {
                    Space.isBuilding(into: workspace, processes: processes, home: machine.home) ? Workspace.building : nil
                } else {
                    Workspace.unreadProcesses
                }
                found[root, default: Checkout(root: root)].workspaces.append(Workspace(key: workspace.key, bytes: workspace.bytes, skipped: skipped))
            }
        }
        let gone = found.values.filter { checkout in
            if removing != nil { return isRemoved(ProjectLayout.canonicalPath(checkout.root)) }
            return removedFolder(of: checkout.root, tops: tops, main: main, files: machine.files).map { removed in
                !live.contains(removed) && machine.files.isMissing(URL(fileURLWithPath: checkout.root))
                    && !GoneFolders.gone([removed], mounted: removed.hasPrefix("/Volumes/") ? machine.files.mountedVolumes() : [], files: machine.files).isEmpty
            } ?? false
        }
        return Plan(checkouts: gone.sorted { $0.root < $1.root }, record: recordFile)
    }

    /// The folder whose removal took `path`, when it's one of this repository's worktrees: the recorded or prunable
    /// worktree it's in, else the folder it's in directly under the main checkout's `.claude/worktrees/`, when that's
    /// missing too: a folder missing inside one that's there, as after a switch to a branch without it, isn't one.
    static func removedFolder(of path: String, tops: Set<String>, main: String?, files: any FileReading) -> String? {
        if let top = tops.filter({ path == $0 || path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) { return top }
        guard let main else { return nil }
        let worktrees = main + "/.claude/worktrees"
        guard path.hasPrefix(worktrees + "/") else { return nil }
        var folder = path
        while true {
            let above = (folder as NSString).deletingLastPathComponent
            guard above != worktrees else { return folder }
            guard files.isMissing(URL(fileURLWithPath: above)) else { return nil }
            folder = above
        }
    }

    /// The simulators each live checkout's `.mobilebuildmcp/config.yaml` names, by id or by name: the one at its top, and
    /// the one in the project's folder `prefix` down in it, where setup writes it.
    static func liveSimulators(of checkouts: [String], prefix: String, files: any FileReading) -> [(checkout: String, names: Set<String>)] {
        checkouts.compactMap { checkout in
            let configs = Set(["", prefix]).compactMap { folder in
                files.data(at: URL(fileURLWithPath: checkout).appending(path: folder).appending(path: ".mobilebuildmcp/config.yaml"))
            }
            guard !configs.isEmpty else { return nil }
            let names = configs.flatMap { data in
                let lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                return WorktreeSimulator.mappings(in: lines).flatMap { [$0.id, $0.name].compactMap(\.self) }
            }
            return (checkout, Set(names))
        }
    }

    /// What `plan` would remove, each part on a line under its checkout.
    public static func text(_ plan: Plan) -> String {
        guard !plan.checkouts.isEmpty else {
            return "No gone worktree of this repository has anything xcrew made left. A gone folder no worktree of it names is the space command's to report."
        }
        let parts = plan.checkouts.map { checkout in ([checkout.root] + lines(checkout).map { "  " + $0 }).joined(separator: "\n") }
        return (["Worktrees of this repository that are gone, and what xcrew would remove for each:"] + parts
            + ["Nothing is removed without `--confirm`. Deleting a simulator loses the apps on it and their data. The run times and ledgers xcrew's hooks kept for these worktrees go at the next session's start."])
            .joined(separator: "\n\n")
    }

    /// What would become of each part of `checkout`.
    static func lines(_ checkout: Checkout) -> [String] {
        checkout.simulators.map { simulator in
            switch simulator {
            case let .present(udid, name, booted): "simulator \(name) (\(udid))" + (booted ? ", booted: shut down, then deleted" : ": deleted")
            case let .absent(udid): "simulator \(udid), no longer on this Mac: its line in the record"
            case let .used(udid, name, user): "simulator \(name) (\(udid)): kept: \(user) uses it"
            case let .unknown(udid): "simulator \(udid): kept, simctl couldn't list the simulators"
            case let .unmarked(udid, name, booted): unmarked(udid: udid, name: name, booted: booted)
            }
        }
        + checkout.workspaces.map { workspace in
            workspace.skipped.map { "MobileBuildMCP workspace \(workspace.key): skipped, \($0)" }
                ?? "MobileBuildMCP workspace \(workspace.key), \(SpaceReport.size(workspace.bytes)): purged with its DerivedData; what the purge keeps stays, with the folder"
        }
        + (checkout.cards.isEmpty ? [] : [checkout.cards.count == 1 ? "its project card" : "its \(checkout.cards.count) project cards, one a branch"])
        + (checkout.stamp == nil ? [] : ["the launcher's stamp; the build it names goes at the launcher's next build"])
    }

    /// Removes what `plan` names, each part on its own: one that fails is said, and the rest go on.
    public static func apply(_ plan: Plan, machine: Machine) async -> Outcome {
        let runner = machine.runner
        var removed: Set<String> = []
        var failed = false
        var said: [String] = []
        for checkout in plan.checkouts {
            var done: [String] = []
            for simulator in checkout.simulators {
                switch simulator {
                case let .absent(udid):
                    removed.insert(udid)
                    done.append("dropped simulator \(udid)'s line from the record")
                case let .used(udid, name, user):
                    done.append("kept simulator \(name) (\(udid)): \(user) uses it")
                case let .unmarked(udid, name, booted):
                    done.append(unmarked(udid: udid, name: name, booted: booted))
                case let .unknown(udid):
                    failed = true
                    done.append("kept simulator \(udid): simctl couldn't list the simulators")
                case let .present(udid, name, booted):
                    if booted, case let shut = await runner.run("xcrun", "simctl", "shutdown", udid), !shut.succeeded {
                        failed = true
                        done.append("couldn't shut down simulator \(name) (\(udid)), so it stays: \(reason(shut))")
                        continue
                    }
                    let deleted = await runner.run("xcrun", "simctl", "delete", udid)
                    if deleted.succeeded {
                        removed.insert(udid)
                        done.append("deleted simulator \(name) (\(udid))")
                    } else {
                        failed = true
                        done.append("couldn't delete simulator \(name) (\(udid)): \(reason(deleted))")
                    }
                }
            }
            for workspace in checkout.workspaces {
                if let skipped = workspace.skipped {
                    if skipped == Workspace.unreadProcesses { failed = true }
                    done.append("left MobileBuildMCP workspace \(workspace.key): \(skipped)")
                    continue
                }
                let purged = await runner.run("mobilebuildmcp", "purge", "--delete", "--scope", "workspace", "--workspace-key", workspace.key, "--classes", "all,derivedData", "--confirm", "delete-mobilebuildmcp-storage", "--json")
                if purged.succeeded {
                    let left = await StorageReport.read(.workspace(workspace.key), using: runner)?.bytes
                    done.append("purged MobileBuildMCP workspace \(workspace.key)" + (left.map { "; \(SpaceReport.size($0)) stays, what the purge keeps" } ?? ""))
                } else {
                    failed = true
                    done.append("couldn't purge MobileBuildMCP workspace \(workspace.key): \(reason(purged))")
                }
            }
            var cards = 0
            for file in checkout.cards {
                do {
                    try FileManager.default.removeItem(at: file)
                    cards += 1
                } catch {
                    failed = true
                    done.append("couldn't remove \(file.path): \(error.localizedDescription)")
                }
            }
            if cards > 0 { done.append(cards == 1 ? "removed its project card" : "removed its \(cards) project cards") }
            if let stamp = checkout.stamp {
                do {
                    try FileManager.default.removeItem(at: stamp)
                    done.append("removed the launcher's stamp")
                } catch {
                    failed = true
                    done.append("couldn't remove \(stamp.path): \(error.localizedDescription)")
                }
            }
            said.append(([checkout.root] + done.map { "  " + $0 }).joined(separator: "\n"))
        }
        if !removed.isEmpty {
            do {
                try WorktreeSimulatorRecord.read(plan.record).removing(removed).write(to: plan.record)
            } catch {
                failed = true
                said.append("couldn't update the simulator record at \(plan.record.path): \(error.localizedDescription)")
            }
        }
        return Outcome(text: said.isEmpty ? text(plan) : said.joined(separator: "\n\n"), failed: failed)
    }

    /// What's said of a simulator recorded without setup's mark, which prune leaves to the person.
    static func unmarked(udid: String, name: String, booted: Bool) -> String {
        let delete = (booted ? "xcrun simctl shutdown \(udid) && " : "") + "xcrun simctl delete \(udid)"
        return "simulator \(name) (\(udid)): kept, recorded without setup's mark (before marking began, or rewritten by an older xcrew), so another clone of this repository may use it; deleting it \(SimulatorDelete.loses("it")): `\(delete)`"
    }

    /// A failed command's reason: the first line of what it said.
    static func reason(_ result: CommandResult) -> String {
        let said = result.stderr.isEmpty ? result.stdout : result.stderr
        return said.split(separator: "\n").first.map(String.init) ?? "exit status \(result.status)"
    }
}
