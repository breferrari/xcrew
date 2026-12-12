import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// The other worktrees' runs the band shows, read from MobileBuildMCP's logs in their workspaces.
@Suite struct OtherRunsTests {
    /// In the temporary folder as the file system spells it, `/private` included, as `git worktree list` gives it.
    let base = URL(fileURLWithPath: ProjectLayout.canonicalPath(FileManager.default.temporaryDirectory.path)).appending(path: "xcrew-tests-\(UUID().uuidString)")
    var home: URL { base.appending(path: "home") }
    var main: URL { base.appending(path: "App") }
    func worktree(_ name: String) -> URL { base.appending(path: "trees/\(name)") }
    static let now = Date(timeIntervalSince1970: 1_793_577_600)

    /// A log in `root`'s workspace, written `ago` seconds before now.
    func log(_ name: String, in root: URL, ago: TimeInterval, text: String) throws {
        let folder = home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(RunLog.workspaceKey(root: root.path))/logs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Self.now.addingTimeInterval(-ago)], ofItemAtPath: url.path)
    }

    /// The MobileBuildMCP workspace folder of `root`, where its logs, test products and result bundles go.
    func workspace(_ root: URL) -> String { home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(RunLog.workspaceKey(root: root.path))").path }

    /// The xcodebuild processes `pgrep -lf xcodebuild` lists, each `<pid> <command line>`, as MobileBuildMCP spawns them.
    static func pgrep(_ lines: [String]) -> [String: CommandResult] {
        ["pgrep -lf xcodebuild": lines.isEmpty ? CommandResult(status: 1) : CommandResult(status: 0, stdout: lines.enumerated().map { "\(500 + $0.offset) \($0.element)\n" }.joined())]
    }

    /// This checkout is `main`; `worktrees` are its linked ones, made on disk unless named in `missing`. With `prefix`, the
    /// project sits that folder down in each. `since` is the previous read, seconds before now; `xcodebuilds`, the
    /// command lines of the xcodebuild processes running. Also what was asked of the runner.
    func read(worktrees: [String], missing: Set<String> = [], prefix: String = "", since: TimeInterval? = 10, xcodebuilds: [String] = []) async throws -> (runs: [OtherRuns.Run], asked: [String]) {
        let here = prefix.isEmpty ? main : main.appending(path: prefix)
        try FileManager.default.createDirectory(at: here, withIntermediateDirectories: true)
        for name in worktrees where !missing.contains(name) { try FileManager.default.createDirectory(at: worktree(name).appending(path: prefix), withIntermediateDirectories: true) }
        let project = Project(root: here)
        let responses = FakeRunner.worktreeResponses(project: project, main: main.path, linked: worktrees.map { worktree($0).path }, prefix: prefix).merging(Self.pgrep(xcodebuilds)) { $1 }
        let runner = RecordingRunner(FakeRunner(responses: responses))
        let machine = Machine(environment: [:], home: home, runner: runner, now: { Self.now }, files: RootedFiles(roots: [base]))
        let runs = await OtherRuns.going(project: project, machine: machine, since: since.map { Self.now.addingTimeInterval(-$0) })
        return (runs, runner.asked)
    }

    func going(worktrees: [String], missing: Set<String> = [], prefix: String = "", since: TimeInterval? = 10, xcodebuilds: [String] = []) async throws -> [OtherRuns.Run] {
        try await read(worktrees: worktrees, missing: missing, prefix: prefix, since: since, xcodebuilds: xcodebuilds).runs
    }

    /// The other worktrees whose run overlapped this checkout's from `from` to `to` seconds before now.
    func overlapped(worktrees: [String], from: TimeInterval, to: TimeInterval = 0, prefix: String = "", xcodebuilds: [String] = []) async throws -> [String] {
        let here = prefix.isEmpty ? main : main.appending(path: prefix)
        try FileManager.default.createDirectory(at: here, withIntermediateDirectories: true)
        for name in worktrees { try FileManager.default.createDirectory(at: worktree(name).appending(path: prefix), withIntermediateDirectories: true) }
        let project = Project(root: here)
        let machine = Machine(environment: [:], home: home, runner: FakeRunner(responses: FakeRunner.worktreeResponses(project: project, main: main.path, linked: worktrees.map { worktree($0).path }, prefix: prefix).merging(Self.pgrep(xcodebuilds)) { $1 }), now: { Self.now }, files: RootedFiles(roots: [base]))
        return await OtherRuns.overlapped(project: project, machine: machine, from: Self.now.addingTimeInterval(-from), to: Self.now.addingTimeInterval(-to))
    }

    /// Another worktree's run overlapped this one when it went while this one did: started before or during it, ended
    /// since or not. One that ended before this run started, or started after it ended, didn't.
    @Test func anotherWorktreesRunThatWentMeanwhileOverlapped() async throws {
        try log("test_sim_2026-11-01T23-50-00-000Z_pid100_a.log", in: worktree("before"), ago: 120, text: Self.testing + "** TEST SUCCEEDED **\n")
        try log("build_sim_2026-11-01T23-58-00-000Z_pid100_a.log", in: worktree("during"), ago: 5, text: "Build started\n")
        try log("test_sim_2026-11-01T23-40-00-000Z_pid100_a.log", in: worktree("earlier"), ago: 400, text: Self.testing)
        try log("test_sim_2026-11-01T23-59-30-000Z_pid100_a.log", in: worktree("later"), ago: 5, text: Self.testing)
        #expect(try await overlapped(worktrees: ["before", "during", "earlier", "later"], from: 300, to: 60) == ["before", "during"])
    }

    /// Only another worktree's xcodebuild run overlaps: this checkout's own, a Swift package's build and other logs don't.
    @Test func onlyAnotherWorktreesXcodebuildRunOverlaps() async throws {
        try log("test_sim_2026-11-01T23-58-00-000Z_pid100_a.log", in: main, ago: 5, text: Self.testing)
        try log("build_spm_2026-11-01T23-58-00-000Z_pid100_a.log", in: worktree("feature"), ago: 5, text: "Build complete!\n")
        try log("app_oslog_2026-11-01T23-58-00-000Z_pid100_a.log", in: worktree("feature"), ago: 5, text: "log\n")
        #expect(try await overlapped(worktrees: ["feature"], from: 300).isEmpty)
    }

    /// A run in a quiet stretch, as through a link or a long test, wrote nothing while this one went, yet went on: one
    /// with no verdict whose xcodebuild still runs overlapped it, however long quiet. One that ended with a verdict didn't,
    /// and nor did one that ended without one: when it ended can't be told, so it isn't counted.
    @Test func anotherWorktreesRunQuietWhileThisOneWentOverlappedWhileItsXcodebuildRuns() async throws {
        try log("build_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("linking"), ago: 1_200, text: "Build started\n")
        try log("build_sim_2026-11-01T23-50-00-000Z_pid100_a.log", in: worktree("built"), ago: 360, text: "Build started\n** BUILD SUCCEEDED **\n")
        try log("build_sim_2026-11-01T23-40-00-000Z_pid100_a.log", in: worktree("stopped"), ago: 400, text: "Build started\n")
        let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project \(worktree("linking").path)/App.xcodeproj -scheme App build"
        #expect(try await overlapped(worktrees: ["linking", "built", "stopped"], from: 300, to: 280, xcodebuilds: [xcodebuild]) == ["linking"])
    }

    /// An xcodebuild running now is the worktree's newest run: one that started after this run ended doesn't make an
    /// older log with no verdict a run that overlapped it.
    @Test func aRunStartedAfterThisOneEndedDoesntMakeAnOlderLogOverlap() async throws {
        try log("build_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("feature"), ago: 1_200, text: "Build started\n")
        try log("build_sim_2026-11-01T23-59-50-000Z_pid100_a.log", in: worktree("feature"), ago: 100, text: "Build started\n")
        let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project \(worktree("feature").path)/App.xcodeproj -scheme App build"
        #expect(try await overlapped(worktrees: ["feature"], from: 300, to: 200, xcodebuilds: [xcodebuild]).isEmpty)
    }

    /// This checkout's own runs aren't another's, wherever the project sits in it.
    @Test func thisCheckoutsRunDoesntOverlapItAFolderDown() async throws {
        try log("test_sim_2026-11-01T23-58-00-000Z_pid100_a.log", in: main.appending(path: "App"), ago: 5, text: Self.testing)
        try log("test_sim_2026-11-01T23-58-00-000Z_pid100_a.log", in: worktree("feature").appending(path: "App"), ago: 5, text: Self.testing)
        #expect(try await overlapped(worktrees: ["feature"], from: 300, prefix: "App") == ["feature"])
    }

    static let testing = "Test Suite 'All tests' started at 2026-10-31 04:19:12.301.\nTest Case '-[AppTests.GreetingTests testHello]' started.\n"

    @Test func anotherWorktreesRunIsListedWithItsToolAndPhase() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 5, text: Self.testing)
        let runs = try await going(worktrees: ["feature"])
        #expect(runs.map(\.worktree) == ["feature"])
        #expect(runs.first?.tool == "test_sim")
        #expect(runs.first?.phase != nil)
    }

    /// A run that printed its verdict has ended, its xcodebuild running or not.
    @Test func aRunWithItsVerdictIsNotListed() async throws {
        try log("build_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("done"), ago: 5, text: "Build started\n** BUILD SUCCEEDED **\n")
        let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project \(worktree("done").path)/App.xcodeproj -scheme App build"
        #expect(try await going(worktrees: ["done"], xcodebuilds: [xcodebuild]).isEmpty)
    }

    /// A run quiet since the last read, as through a link or a long test, goes on while its xcodebuild runs, however long
    /// quiet: in a build, xcodebuild's arguments name the checkout; in a test run, only MobileBuildMCP's workspace folder.
    /// One with no xcodebuild was stopped, or ended unread.
    @Test func aQuietRunIsListedWhileItsXcodebuildRuns() async throws {
        try log("build_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("linking"), ago: 1_200, text: "Build started\n")
        try log("test_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("testing"), ago: 1_200, text: Self.testing)
        try log("test_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("stopped"), ago: 1_200, text: Self.testing)
        let xcodebuilds = [
            "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project \(worktree("linking").path)/App.xcodeproj -scheme App -derivedDataPath /work/DerivedData build-for-testing",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -testProductsPath \(workspace(worktree("testing")))/test-products/a.xctestproducts -resultBundlePath \(workspace(worktree("testing")))/result-bundles/a.xcresult test-without-building",
        ]
        #expect(try await going(worktrees: ["linking", "testing", "stopped"], xcodebuilds: xcodebuilds).map(\.worktree) == ["linking", "testing"])
    }

    /// xcodebuild running in a worktree whose folder's name starts with another's is not the other's.
    @Test func anXcodebuildInASimilarlyNamedWorktreeIsNotAnothers() async throws {
        try log("build_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("feature"), ago: 1_200, text: "Build started\n")
        let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project \(worktree("feature2").path)/App.xcodeproj -scheme App build"
        #expect(try await going(worktrees: ["feature"], xcodebuilds: [xcodebuild]).isEmpty)
    }

    /// A checkout nested in another, as a worktree Claude Code makes under `.claude/worktrees` is, has its own runs: an
    /// xcodebuild of the nested one isn't the outer one's, though its path starts with the outer one's.
    @Test func anXcodebuildInANestedWorktreeIsNotTheOuterOnes() async throws {
        let nested = main.appending(path: ".claude/worktrees/x")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try log("build_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: main, ago: 1_200, text: "Build started\n")
        let project = Project(root: nested)
        let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -project \(nested.path)/App.xcodeproj -scheme App build"
        let responses = FakeRunner.worktreeResponses(project: project, main: main.path, linked: [nested.path]).merging(Self.pgrep([xcodebuild])) { $1 }
        let machine = Machine(environment: [:], home: home, runner: FakeRunner(responses: responses), now: { Self.now }, files: RootedFiles(roots: [base]))
        #expect(await OtherRuns.going(project: project, machine: machine, since: nil).isEmpty)
        #expect(await OtherRuns.overlapped(project: project, machine: machine, from: Self.now.addingTimeInterval(-300), to: Self.now).isEmpty)
    }

    /// Only an xcodebuild process says a run goes on: a shell or a prompt whose arguments name xcodebuild and the
    /// checkout doesn't.
    @Test func aProcessThatOnlyNamesXcodebuildIsNotARun() async throws {
        try log("build_sim_2026-11-01T23-30-00-000Z_pid100_a.log", in: worktree("feature"), ago: 1_200, text: "Build started\n")
        let shell = "/bin/zsh -c xcodebuild -project \(worktree("feature").path)/App.xcodeproj -scheme App build"
        #expect(try await going(worktrees: ["feature"], xcodebuilds: [shell]).isEmpty)
    }

    /// MobileBuildMCP writes a run's verdict after xcodebuild exits (docs/findings.md, *How long a quiet run goes on*): a
    /// log written since the last read goes on with no xcodebuild running; the same log at the next read, unwritten since,
    /// has ended without a verdict.
    @Test func aLogWrittenSinceTheLastReadGoesOnUntilTheNextReadFindsItUnwritten() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 3, text: Self.testing)
        #expect(try await going(worktrees: ["feature"], since: 5).map(\.worktree) == ["feature"])
        #expect(try await going(worktrees: ["feature"], since: 1).isEmpty)
    }

    /// A log written since the last read is a run going whatever runs: the processes aren't read for it.
    @Test func aLogWrittenSinceTheLastReadAsksForNoProcesses() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 3, text: Self.testing)
        let read = try await read(worktrees: ["feature"], since: 5)
        #expect(read.runs.map(\.worktree) == ["feature"])
        #expect(!read.asked.contains { $0.hasPrefix("pgrep") }, "\(read.asked)")
    }

    /// With no earlier read, only a running xcodebuild says a run goes on, however lately its log was written.
    @Test func withNoEarlierReadOnlyARunningXcodebuildSaysARunGoesOn() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("ended"), ago: 1, text: Self.testing)
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("busy"), ago: 1, text: Self.testing)
        let xcodebuild = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -testProductsPath \(workspace(worktree("busy")))/test-products/a.xctestproducts test-without-building"
        #expect(try await going(worktrees: ["ended", "busy"], since: nil, xcodebuilds: [xcodebuild]).map(\.worktree) == ["busy"])
    }

    /// A run is named by its worktree, not by the project's folder in it.
    @Test func aProjectAFolderDownIsNamedByItsWorktree() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature").appending(path: "App"), ago: 5, text: Self.testing)
        try log("build_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("spike").appending(path: "App"), ago: 5, text: "Build started\n")
        #expect(try await going(worktrees: ["feature", "spike"], prefix: "App").map(\.worktree) == ["feature", "spike"])
    }

    /// Only xcodebuild's logs end on a verdict: a Swift package build's never does, so it's no run of this line's.
    @Test func aSwiftPackageBuildIsNotARun() async throws {
        try log("build_spm_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 5, text: "Build complete! (1,92 secs)\n")
        #expect(try await going(worktrees: ["feature"]).isEmpty)
    }

    /// A parser's debug log written after the run's own doesn't hide the run.
    @Test func aNewerDebugLogBesideARunLeavesTheRun() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 10, text: Self.testing)
        try log("test_sim_parser-debug_2026-11-01T23-59-05-000Z_pid100_a.log", in: worktree("feature"), ago: 1, text: "debug\n")
        #expect(try await going(worktrees: ["feature"]).map(\.tool) == ["test_sim"])
    }

    /// This session's own runs are on its band already; other logs MobileBuildMCP keeps aren't runs.
    @Test func thisCheckoutsRunsAndOtherLogsAreLeftOut() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: main, ago: 5, text: Self.testing)
        try log("build_sim_parser-debug_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 5, text: "debug\n")
        try log("app_oslog_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("feature"), ago: 5, text: "log\n")
        #expect(try await going(worktrees: ["feature"]).isEmpty)
    }

    /// A worktree whose folder is gone, or a workspace that can't be read, is skipped, never shown as a run.
    @Test func aGoneWorktreeOrAnUnreadableWorkspaceIsSkipped() async throws {
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("gone"), ago: 5, text: Self.testing)
        try log("test_sim_2026-11-01T23-59-00-000Z_pid100_a.log", in: worktree("locked"), ago: 5, text: Self.testing)
        let logs = home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(RunLog.workspaceKey(root: worktree("locked").path))/logs")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: logs.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: logs.path) }
        #expect(try await going(worktrees: ["gone", "locked"], missing: ["gone"]).isEmpty)
    }

    @Test func outsideGitNoneIsListed() async {
        let machine = Machine(environment: [:], home: home, runner: FakeRunner(), now: { Self.now }, files: RootedFiles(roots: [base]))
        #expect(await OtherRuns.going(project: Project(root: main), machine: machine, since: nil).isEmpty)
    }
}
