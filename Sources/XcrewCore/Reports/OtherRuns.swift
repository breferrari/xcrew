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
    /// `since`, when the previous read was asked, or with an xcodebuild running for its checkout. A log quiet since the last read and with
    /// no xcodebuild has ended without a verdict; MobileBuildMCP writes for a moment after xcodebuild exits, which a read
    /// with no previous one can miss (docs/findings.md, *How long a quiet run goes on*). The processes are read once,
    /// and only for a log unwritten since the last read. None outside git, and none from a worktree whose folder is gone
    /// or whose workspace can't be read.
    public static func going(project: Project, machine: Machine, since: Date?) async -> [Run] {
        let others = await others(of: project, machine: machine)
        let running = Once { runningRoots(await xcodebuildCommands(using: machine.runner), among: others.map(\.root) + [project.root.path], home: machine.home) }
        var runs: [Run] = []
        for (root, top) in others {
            guard machine.files.exists(URL(fileURLWithPath: root)),
                  let log = RunLog.find(since: .distantPast, project: URL(fileURLWithPath: root), home: machine.home, named: { $0.firstMatch(of: runLog) != nil }),
                  let tool = log.lastPathComponent.firstMatch(of: runLog).map({ String($0.1) }) else { continue }
            let followed = RunLog.follow(logAt: log, expectedTests: nil, kind: tool.hasPrefix("test") ? .test : .build, keptIn: RunLog.readingsKept(on: machine))
            guard followed?.outcome == nil else { continue }
            let written = (try? log.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let writtenSince = since.flatMap { since in written.map { $0 >= since } } ?? false
            if !writtenSince, await !running.value().contains(root) { continue }
            runs.append(Run(worktree: URL(fileURLWithPath: top).lastPathComponent, tool: tool, phase: followed?.phase))
        }
        return runs.sorted { $0.worktree < $1.worktree }
    }

    /// The command lines of the xcodebuild processes running, from `pgrep -lf xcodebuild`, which prints each whole.
    static func xcodebuildCommands(using runner: any CommandRunning) async -> [String] {
        await runner.run("pgrep", "-lf", "xcodebuild").stdout.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// The checkouts of `roots` an xcodebuild of `commands` runs for: in a build its arguments name the project in the
    /// checkout, and in a test run only MobileBuildMCP's workspace folder for it, where the test products and the result
    /// bundle go. A path counts where an argument or a setting's value starts with it, tried as given and as the file
    /// system spells it, as MobileBuildMCP keys its folder; a command naming a checkout nested in another, as a worktree
    /// under `.claude/worktrees` is, is the nested one's alone. A shell or a prompt that only names xcodebuild runs none.
    static func runningRoots(_ commands: [String], among roots: [String], home: URL) -> Set<String> {
        let workspaces = home.appending(path: "Library/Developer/MobileBuildMCP/workspaces")
        let paths = roots.map { root in
            let spellings = Set([root, ProjectLayout.canonicalPath(root)])
            return (root: root, named: spellings.map { "\($0)/" } + spellings.map { workspaces.appending(path: RunLog.workspaceKey(root: $0)).path + "/" })
        }
        var running: Set<String> = []
        for command in commands where command.prefixMatch(of: xcodebuildProgram) != nil {
            let named = paths.filter { $0.named.contains { startsAnArgument($0, in: command) } }.map(\.root)
            if let innermost = named.max(by: { ProjectLayout.canonicalPath($0).count < ProjectLayout.canonicalPath($1).count }) { running.insert(innermost) }
        }
        return running
    }

    /// A `pgrep -lf` line whose program is xcodebuild, by its path or its name: `<pid> /…/usr/bin/xcodebuild -scheme …`. A
    /// folder in the path may hold a space, as `Xcode 27.app` does, but not an option.
    static var xcodebuildProgram: Regex<Substring> { /\d+ (?:(?:\/(?:(?! -)[^\/])*)*\/)?xcodebuild(?: |$)/ }

    /// Whether `path` starts one of `command`'s arguments, or the value of a `NAME=value` one.
    static func startsAnArgument(_ path: String, in command: String) -> Bool {
        command.ranges(of: path).contains { range in
            range.lowerBound > command.startIndex && [" ", "="].contains(command[command.index(before: range.lowerBound)])
        }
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
        let others = await others(of: project, machine: machine)
        let running = Once { runningRoots(await xcodebuildCommands(using: machine.runner), among: others.map(\.root) + [project.root.path], home: machine.home) }
        let opened = { (name: String) -> Int? in name.firstMatch(of: runLog).flatMap { RunLog.openedAt(name, tool: String($0.1)) } }
        var names: Set<String> = []
        for (root, top) in others {
            let logs = RunLog.dated(project: URL(fileURLWithPath: root), home: machine.home).sorted { $0.modified > $1.modified }
            var went = logs.prefix { $0.modified >= from }.contains { opened($0.name).map { $0 < until } ?? false }
            if !went, let newest = logs.first(where: { opened($0.name) != nil }), opened(newest.name).map({ $0 < until }) == true,
               RunLog.follow(logAt: newest.folder.appending(path: newest.name), expectedTests: nil, kind: newest.name.hasPrefix("test") ? .test : .build, keptIn: readings)?.outcome == nil {
                went = await running.value().contains(root)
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
