import Foundation

/// What xcrew made for this repository's worktrees that are gone, as one Claude Code or `git worktree remove` removed:
/// the simulators `setup --worktree` recorded, the MobileBuildMCP workspace, the project cards and the launcher's stamp.
/// A checkout is found only through what names it, never by looking for missing folders, and counts when it's tied to
/// this repository (inside the main checkout, in the simulator record, or prunable in git's list), isn't a live
/// checkout, and the folder it went with is gone by `GoneFolders`' rule. Its run times and ledgers are the mod's, which
/// drops them at a session's start.
public enum WorktreePrune {
    public struct Simulator: Sendable, Equatable {
        public let udid: String
        /// Its name, when it's still on this Mac.
        public let name: String?
        public let isBooted: Bool
    }

    public struct Workspace: Sendable, Equatable {
        public let key: String
        public let bytes: Int
        /// A build writes into it now: MobileBuildMCP's purge has no sign of that, so it's left.
        public let isBuilding: Bool
    }

    public struct Checkout: Sendable, Equatable {
        /// The folder as what names it names it.
        public let root: String
        public var simulators: [Simulator] = []
        public var workspace: Workspace?
        public var cards: [URL] = []
        public var stamp: URL?
    }

    public struct Plan: Sendable, Equatable {
        public let checkouts: [Checkout]
        /// The simulator record's file, in the repository's common git folder.
        let record: URL
    }

    /// The plan for the repository `project` is in; nil outside git.
    public static func plan(project: Project, machine: Machine) async -> Plan? {
        let runner = machine.runner
        guard let recordFile = await WorktreeSimulatorRecord.file(for: project.root, using: runner) else { return nil }
        let listed = await runner.run("git", "-C", project.root.path, "worktree", "list", "--porcelain")
        let checkouts = listed.succeeded ? Worktree.checkouts(listed: listed.stdout).filter { !$0.isBare } : []
        guard let main = checkouts.first.map({ ProjectLayout.canonicalPath($0.top) }) else { return nil }
        let live = Set(checkouts.filter { !$0.isPrunable }.map { ProjectLayout.canonicalPath($0.top) })
        let record = WorktreeSimulatorRecord.read(recordFile)
        let tops = Set(record.entries.map(\.worktree) + checkouts.filter(\.isPrunable).map { ProjectLayout.canonicalPath($0.top) })

        /// Whether `path` is gone, with the folder its removal went with: a recorded or prunable worktree it's in, or the
        /// highest missing folder inside the main checkout above it.
        func isGone(_ path: String) -> Bool {
            let isIn = { (top: String) in path == top || path.hasPrefix(top + "/") }
            let removed: String
            if let top = tops.filter(isIn).max(by: { $0.count < $1.count }) {
                removed = top
            } else if path.hasPrefix(main + "/") {
                var folder = path
                while true {
                    let above = (folder as NSString).deletingLastPathComponent
                    guard above != main, machine.files.isMissing(URL(fileURLWithPath: above)) else { break }
                    folder = above
                }
                removed = folder
            } else {
                return false
            }
            return !live.contains(removed) && !live.contains(path) && machine.files.isMissing(URL(fileURLWithPath: path))
                && !GoneFolders.gone([removed], mounted: removed.hasPrefix("/Volumes/") ? machine.files.mountedVolumes() : [], files: machine.files).isEmpty
        }

        var found: [String: Checkout] = [:]
        func add(_ root: String, _ change: (inout Checkout) -> Void) {
            var checkout = found[root] ?? Checkout(root: root)
            change(&checkout)
            found[root] = checkout
        }

        let devices = await runner.run("xcrun", "simctl", "list", "devices", "--json")
        let catalog = SimulatorCatalog(json: Data(devices.stdout.utf8), includingUnavailable: true).devices
        for entry in record.entries {
            let device = catalog.first { $0.udid == entry.udid }
            add(entry.worktree) { $0.simulators.append(Simulator(udid: entry.udid, name: device?.name, isBooted: device?.state == "Booted")) }
        }
        let cards = ProjectCard.folder(on: machine)
        for name in (machine.files.names(in: cards) ?? []).sorted() where name.hasSuffix(".json") {
            let file = cards.appending(path: name)
            if let card = ProjectCard.read(file) { add(card.folder) { $0.cards.append(file) } }
        }
        let stamps = machine.cacheFolder.appending(path: "roots").resolvingSymlinksInPath()
        let walked = FileManager.default.enumerator(at: stamps, includingPropertiesForKeys: nil)
        while let file = (walked?.nextObject() as? URL)?.resolvingSymlinksInPath(), file.path.hasPrefix(stamps.path + "/") {
            let path = String(file.path.dropFirst(stamps.path.count))
            guard path.hasSuffix(".key"), path.firstMatch(of: /\.key\.[0-9]+\.key$/) == nil else { continue }
            add(String(path.dropLast(".key".count))) { $0.stamp = file }
        }
        if let report = await StorageReport.read(.all, using: runner) {
            let origins = await ProjectWorkspaces.origins(of: report, live: await ProjectWorkspaces.live(of: project, using: runner), machine: machine)
            let gone = report.workspaces.compactMap { workspace -> (StorageReport.Workspace, String)? in
                if case let .gone(root)? = origins[workspace.key] { (workspace, root) } else { nil }
            }
            let processes = gone.isEmpty ? ProcessList(ps: "") : await ProcessList.load(using: runner)
            for (workspace, root) in gone {
                let building = Space.isBuilding(into: workspace, processes: processes, home: machine.home)
                add(root) { $0.workspace = Workspace(key: workspace.key, bytes: workspace.bytes, isBuilding: building) }
            }
        }
        return Plan(checkouts: found.values.filter { isGone($0.root) }.sorted { $0.root < $1.root }, record: recordFile)
    }

    /// What `plan` would remove, each part on a line under its checkout.
    public static func text(_ plan: Plan) -> String {
        guard !plan.checkouts.isEmpty else { return "No gone worktree of this repository has anything xcrew made left." }
        let parts = plan.checkouts.map { checkout in
            ([checkout.root] + lines(checkout).map { "  " + $0 }).joined(separator: "\n")
        }
        return (["Worktrees of this repository that are gone, and what xcrew would remove for each:"] + parts
            + ["Nothing is removed without `--confirm`. Deleting a simulator loses the apps on it and their data."])
            .joined(separator: "\n\n")
    }

    static func lines(_ checkout: Checkout) -> [String] {
        checkout.simulators.map { simulator in
            guard let name = simulator.name else { return "simulator \(simulator.udid), no longer on this Mac: its line in the record" }
            return "simulator \(name) (\(simulator.udid))" + (simulator.isBooted ? ", booted: shut down, then deleted" : ": deleted")
        }
        + (checkout.workspace.map { workspace in
            workspace.isBuilding
                ? ["MobileBuildMCP workspace \(workspace.key): skipped, a build is writing into it"]
                : ["MobileBuildMCP workspace \(workspace.key), \(SpaceReport.size(workspace.bytes)): purged with its DerivedData; what the purge keeps stays, with the folder"]
        } ?? [])
        + (checkout.cards.isEmpty ? [] : [checkout.cards.count == 1 ? "its project card" : "its \(checkout.cards.count) project cards, one a branch"])
        + (checkout.stamp == nil ? [] : ["the launcher's stamp; the build it names goes at the launcher's next build"])
    }

    /// Removes what `plan` names, each part on its own: one that fails is said, and the rest go on. Returns what was done.
    public static func apply(_ plan: Plan, machine: Machine) async -> String {
        let runner = machine.runner
        var removed: Set<String> = []
        var said: [String] = []
        for checkout in plan.checkouts {
            var done: [String] = []
            for simulator in checkout.simulators {
                guard let name = simulator.name else {
                    removed.insert(simulator.udid)
                    done.append("dropped simulator \(simulator.udid)'s line from the record")
                    continue
                }
                if simulator.isBooted {
                    let shut = await runner.run("xcrun", "simctl", "shutdown", simulator.udid)
                    guard shut.succeeded else {
                        done.append("couldn't shut down simulator \(name) (\(simulator.udid)): \(reason(shut))")
                        continue
                    }
                }
                let deleted = await runner.run("xcrun", "simctl", "delete", simulator.udid)
                if deleted.succeeded {
                    removed.insert(simulator.udid)
                    done.append("deleted simulator \(name) (\(simulator.udid))")
                } else {
                    done.append("couldn't delete simulator \(name) (\(simulator.udid)): \(reason(deleted))")
                }
            }
            if let workspace = checkout.workspace {
                if workspace.isBuilding {
                    done.append("left MobileBuildMCP workspace \(workspace.key): a build is writing into it")
                } else {
                    let purged = await runner.run("mobilebuildmcp", "purge", "--delete", "--scope", "workspace", "--workspace-key", workspace.key, "--classes", "all,derivedData", "--confirm", "delete-mobilebuildmcp-storage", "--json")
                    if purged.succeeded {
                        let left = await StorageReport.read(.workspace(workspace.key), using: runner)?.bytes
                        done.append("purged MobileBuildMCP workspace \(workspace.key)" + (left.map { "; \(SpaceReport.size($0)) stays, what the purge keeps" } ?? ""))
                    } else {
                        done.append("couldn't purge MobileBuildMCP workspace \(workspace.key): \(reason(purged))")
                    }
                }
            }
            for file in checkout.cards + (checkout.stamp.map { [$0] } ?? []) {
                do {
                    try FileManager.default.removeItem(at: file)
                } catch {
                    done.append("couldn't remove \(file.path): \(error.localizedDescription)")
                }
            }
            if !checkout.cards.isEmpty { done.append(checkout.cards.count == 1 ? "removed its project card" : "removed its \(checkout.cards.count) project cards") }
            if checkout.stamp != nil { done.append("removed the launcher's stamp") }
            said.append(([checkout.root] + done.map { "  " + $0 }).joined(separator: "\n"))
        }
        if !removed.isEmpty {
            do {
                try WorktreeSimulatorRecord.read(plan.record).removing(removed).write(to: plan.record)
            } catch {
                said.append("couldn't update the simulator record at \(plan.record.path): \(error.localizedDescription)")
            }
        }
        return said.isEmpty ? text(plan) : said.joined(separator: "\n\n")
    }

    /// A failed command's reason: the first line of what it said.
    static func reason(_ result: CommandResult) -> String {
        let said = result.stderr.isEmpty ? result.stdout : result.stderr
        return said.split(separator: "\n").first.map(String.init) ?? "exit status \(result.status)"
    }
}
