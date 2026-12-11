import Foundation

/// The MobileBuildMCP runs going in the project's other worktrees, read from the logs MobileBuildMCP writes as a run goes.
public enum OtherRuns {
    public struct Run: Sendable, Equatable, Codable {
        /// The worktree's folder name, as the person knows it, whatever folder the project sits in within it.
        public let worktree: String
        /// The tool that writes the log, from its name: `test_sim`.
        public let tool: String
        /// What the run is doing, as the band says it for this session's own run; nil when the log doesn't say yet.
        public let phase: String?
    }

    /// The xcodebuild tools whose logs end on a verdict (`build_sim`, `build_run_device`, `test_macos`) and the time their
    /// log's name starts with; a Swift package's build (`build_spm`) never prints one.
    static var runLog: Regex<(Substring, Substring)> { /^((?:build|test)(?:_run)?_(?:sim|device|macos))_\d{4}-\d{2}-\d{2}T/ }

    /// Each of the project's other worktrees' newest xcodebuild log with no verdict yet whose run goes on: written since
    /// `since`, the previous read, or with an xcodebuild running for its checkout. A log quiet since the last read and with
    /// no xcodebuild has ended without a verdict; MobileBuildMCP writes for a moment after xcodebuild exits, which a read
    /// with no previous one can miss (docs/findings.md, *How long a quiet run goes on*). The processes are read once,
    /// and only for a log unwritten since the last read. None outside git, and none from a worktree whose folder is gone
    /// or whose workspace can't be read.
    public static func going(project: Project, machine: Machine, since: Date?) async -> [Run] {
        let xcodebuilds = Once { await xcodebuildCommands(using: machine.runner) }
        var runs: [Run] = []
        for (root, top) in await others(of: project, machine: machine) {
            guard machine.files.exists(URL(fileURLWithPath: root)),
                  let log = RunLog.find(since: .distantPast, project: URL(fileURLWithPath: root), home: machine.home, named: { $0.firstMatch(of: runLog) != nil }),
                  let tool = log.lastPathComponent.firstMatch(of: runLog).map({ String($0.1) }) else { continue }
            let followed = RunLog.follow(logAt: log, expectedTests: nil, kind: tool.hasPrefix("test") ? .test : .build, keptIn: RunLog.readingsKept(on: machine))
            guard followed?.outcome == nil else { continue }
            let written = (try? log.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let writtenSince = since.flatMap { since in written.map { $0 >= since } } ?? false
            if !writtenSince, !isRunning(root: root, home: machine.home, in: await xcodebuilds.value()) { continue }
            runs.append(Run(worktree: URL(fileURLWithPath: top).lastPathComponent, tool: tool, phase: followed?.phase))
        }
        return runs.sorted { $0.worktree < $1.worktree }
    }

    /// The command lines of the xcodebuild processes running, from `pgrep -lf xcodebuild`, which prints each whole.
    static func xcodebuildCommands(using runner: any CommandRunning) async -> [String] {
        await runner.run("pgrep", "-lf", "xcodebuild").stdout.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// Whether one of `commands` is an xcodebuild run of the checkout at `root`: in a build its arguments name the project
    /// in the checkout, and in a test run only MobileBuildMCP's workspace folder for it, where the test products and the
    /// result bundle go. Each is tried as given and as the file system spells it, as MobileBuildMCP keys its folder.
    static func isRunning(root: String, home: URL, in commands: [String]) -> Bool {
        let workspaces = home.appending(path: "Library/Developer/MobileBuildMCP/workspaces")
        let roots = Set([root, ProjectLayout.canonicalPath(root)])
        let named = roots.map { "\($0)/" } + roots.map { workspaces.appending(path: RunLog.workspaceKey(root: $0)).path + "/" }
        return commands.contains { command in named.contains { command.contains($0) } }
    }

    /// The other worktrees whose xcodebuild run went while this checkout's went, from `from` to `to`: one whose log opened
    /// before `to` and was last written at or after `from`, ended since or not; or, quiet since before `from` as through a
    /// long link, the worktree's newest log, with no verdict and its xcodebuild still running. A run that ended without a
    /// verdict while this one went isn't counted, as when it ended can't be told. Their folder names, sorted; none outside
    /// git. A run in this time shares the Mac's cores, so its length says nothing of a run on its own. It runs after every
    /// build and test, so each worktree's logs are listed once with their dates, and the processes are read only for a
    /// quiet log (docs/findings.md, *Runs that overlap another checkout's*).
    public static func overlapped(project: Project, machine: Machine, from: Date, to: Date) async -> [String] {
        let until = Int(to.timeIntervalSince1970 * 1000)
        let readings = RunLog.readingsKept(on: machine)
        let xcodebuilds = Once { await xcodebuildCommands(using: machine.runner) }
        var names: Set<String> = []
        for (root, top) in await others(of: project, machine: machine) {
            let logs = RunLog.dated(project: URL(fileURLWithPath: root), home: machine.home).compactMap { log -> (log: (folder: URL, name: String, modified: Date), opened: Int)? in
                guard let tool = log.name.firstMatch(of: runLog)?.1, let opened = RunLog.openedAt(log.name, tool: String(tool)) else { return nil }
                return (log, opened)
            }
            let before = logs.filter { $0.opened < until }
            var went = before.contains { $0.log.modified >= from }
            if !went, let newest = logs.max(by: { $0.log.modified < $1.log.modified }), newest.opened < until,
               RunLog.follow(logAt: newest.log.folder.appending(path: newest.log.name), expectedTests: nil, kind: newest.log.name.hasPrefix("test") ? .test : .build, keptIn: readings)?.outcome == nil {
                went = isRunning(root: root, home: machine.home, in: await xcodebuilds.value())
            }
            if went { names.insert(URL(fileURLWithPath: top).lastPathComponent) }
        }
        return names.sorted()
    }

    /// The project's other live worktrees: each one's project root, and the worktree's top folder.
    static func others(of project: Project, machine: Machine) async -> [(root: String, top: String)] {
        let here = ProjectLayout.canonical(project.root)
        var tops: [String: String] = [:]
        for checkout in await ProjectWorkspaces.live(of: project, using: machine.runner) { tops[checkout.root] = checkout.top }
        return tops.filter { ProjectLayout.canonicalPath($0.key) != here }.map { (root: $0.key, top: $0.value) }
    }
}
