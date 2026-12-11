import Foundation

/// The MobileBuildMCP workspaces a project's checkouts use, and the root a workspace served. MobileBuildMCP keys a
/// workspace by its root (`RunLog.workspaceKey`) and records no root, and its family is the root's folder name alone, so
/// a project's worktrees are families apart (docs/findings.md, *Disk space*).
public enum ProjectWorkspaces {
    public struct Checkout: Sendable, Equatable {
        public let root: String
        public let key: String
        /// The checkout's top folder, the worktree as the person knows it; the root itself when the project is at it.
        public var top: String = ""
    }

    /// Where a workspace's project is: one of this project's live checkouts, a root its log names that's gone (its folder
    /// missing and the folder above it there, so a volume not mounted isn't taken for gone) or still here, or unknown.
    public enum Origin: Sendable, Equatable {
        case live(Checkout)
        case gone(String)
        case elsewhere(String)
        case unknown
    }

    /// Each live checkout of the project, the main one and every worktree `git worktree list` names but a bare or a
    /// prunable one, at the project's folder in it, with its key as written and as the file system spells it. Outside
    /// git, the project alone.
    static func live(of project: Project, using runner: any CommandRunning) async -> [Checkout] {
        let git = { (arguments: String...) in await runner.run(["git", "-C", project.root.path] + arguments, stdin: nil) }
        async let prefixed = git("rev-parse", "--show-prefix")
        let listed = await git("worktree", "list", "--porcelain")
        let prefix = await prefixed.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let tops = listed.succeeded ? Worktree.checkouts(listed: listed.stdout).filter { !$0.isBare && !$0.isPrunable }.map(\.top) : []
        let checkouts = tops.isEmpty ? [(top: project.root.path, root: project.root.path)] : tops.map { (top: $0, root: prefix.isEmpty ? $0 : URL(fileURLWithPath: $0).appending(path: prefix).path) }
        var seen: Set<String> = []
        return checkouts.flatMap { checkout in
            [checkout.root, ProjectLayout.canonicalPath(checkout.root)].map(RunLog.workspaceKey(root:)).filter { seen.insert($0).inserted }
                .map { Checkout(root: checkout.root, key: $0, top: checkout.top) }
        }
    }

    /// How many workspaces' logs are read at once. A chosen value, not measured: it sets only how fast `space` answers,
    /// and nothing it shows depends on it.
    static let readAtOnce = 8

    /// Each workspace's origin, its logs read a few workspaces at a time.
    public static func origins(of report: StorageReport, live: [Checkout], machine: Machine) async -> [String: Origin] {
        let (home, files) = (machine.home, machine.files)
        return await withTaskGroup(of: (String, Origin).self) { group in
            var pending = report.workspaces.makeIterator()
            func next() {
                guard let workspace = pending.next() else { return }
                group.addTask {
                    if let checkout = live.first(where: { $0.key == workspace.key }) { return (workspace.key, .live(checkout)) }
                    let folder = workspace.folder.hasPrefix("~/") ? home.appending(path: String(workspace.folder.dropFirst(2))) : URL(fileURLWithPath: workspace.folder)
                    guard let root = root(ofWorkspace: folder) else { return (workspace.key, .unknown) }
                    if files.exists(URL(fileURLWithPath: root)) { return (workspace.key, .elsewhere(root)) }
                    let above = URL(fileURLWithPath: root).deletingLastPathComponent()
                    return (workspace.key, files.exists(above) ? .gone(root) : .unknown)
                }
            }
            for _ in 0..<readAtOnce { next() }
            var origins: [String: Origin] = [:]
            while let (key, origin) = await group.next() {
                origins[key] = origin
                next()
            }
            return origins
        }
    }

    /// A report's workspaces by their origin, each kind largest first.
    public struct Grouped: Sendable {
        public var live: [(workspace: StorageReport.Workspace, checkout: Checkout)] = []
        public var gone: [(workspace: StorageReport.Workspace, root: String)] = []
        public var elsewhere: [StorageReport.Workspace] = []
        public var unknown: [StorageReport.Workspace] = []
    }

    /// The report's workspaces grouped by `origins`.
    public static func grouped(_ report: StorageReport, origins: [String: Origin]) -> Grouped {
        report.workspaces.sorted { $0.bytes > $1.bytes }.reduce(into: Grouped()) { grouped, workspace in
            switch origins[workspace.key] {
            case let .live(checkout)?: grouped.live.append((workspace, checkout))
            case let .gone(root)?: grouped.gone.append((workspace, root))
            case .elsewhere?: grouped.elsewhere.append(workspace)
            case .unknown?, nil: grouped.unknown.append(workspace)
            }
        }
    }

    /// The root a workspace served, from the container its build logs name, newest first, each read up to the line that
    /// names it: the container's folder, or one above it, whose key is the workspace's. None when no log names one, or
    /// none of its folders has the key.
    static func root(ofWorkspace folder: URL) -> String? {
        let key = folder.lastPathComponent
        let logs = (try? FileManager.default.contentsOfDirectory(at: folder.appending(path: "logs"), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for log in logs.sorted(by: { EvidencePack.modified($0) > EvidencePack.modified($1) }) {
            let named = TextFile.firstLine(in: log) { line, _ in
                line.firstMatch(of: /-(?:workspace|project) (?:'([^']+)'|"([^"]+)"|(\S+\.xc(?:workspace|odeproj)))/).map { String($0.1 ?? $0.2 ?? $0.3 ?? "") }
            }
            guard let named else { continue }
            var candidate = URL(fileURLWithPath: named).standardized.deletingLastPathComponent()
            while candidate.path != "/" {
                if RunLog.workspaceKey(root: candidate.path) == key { return candidate.path }
                candidate.deleteLastPathComponent()
            }
        }
        return nil
    }
}
