import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// `xcrew worktree remove`: xcrew's two refusals, then `git worktree remove` with git's own refusals unchanged, then
/// prune's removal for that one worktree, planned before git removes it. The Mac is prune's tests', removing the live
/// worktree.
struct WorktreeRemoveTests {
    let mac = WorktreePruneTests()
    var live: String { mac.live }
    var git: String { "git -C \(mac.project.root.path)" }
    var unpushed: String { "\(git) rev-list --count refs/heads/linked --not --exclude=linked --branches --remotes" }
    var purgeLive: String { "mobilebuildmcp purge --delete --scope workspace --workspace-key \(mac.liveKey) --classes all,derivedData --confirm delete-mobilebuildmcp-storage --json" }

    /// The Mac with the live worktree's simulator U2 recorded and marked, its card and workspace, `running` as its
    /// processes, each with its program as its command's first word and `/` as its working folder, and `extra` besides.
    func runner(running: [String] = [], extra: [String: CommandResult] = [:]) throws -> RecordingRunner {
        try mac.record([("U2", live)])
        try mac.workspace(mac.liveKey, root: live)
        _ = try mac.card(live, named: "live")
        let programs = running.enumerated().map { "  \($0.offset + 100) \($0.element.split(separator: " ")[0])\n" }.joined()
        return mac.runner(running: running, workspaces: [mac.liveKey], extra: [
            "ps -axo pid=,comm=": .init(status: 0, stdout: programs),
            "lsof -a -p \(running.indices.map { String($0 + 100) }.joined(separator: ",")) -d cwd -Fn": .init(status: 0, stdout: running.indices.map { "p\($0 + 100)\nn/\n" }.joined()),
            unpushed: .init(status: 0, stdout: "2\n"),
            "\(git) worktree remove \(live)": .init(status: 0),
            "\(git) worktree remove --force \(live)": .init(status: 0),
            "xcrun simctl delete U2": .init(status: 0),
            purgeLive: .init(status: 0, stdout: "{}"),
        ].merging(extra) { $1 })
    }

    @Test func itRefusesTheCheckoutItRunsIn() async throws {
        let runner = try runner()
        await #expect(throws: WorktreeRemove.Refusal.runsHere) {
            try await WorktreeRemove.plan(path: mac.root, force: false, confirming: false, project: mac.project, machine: mac.machine(runner))
        }
        #expect(runner.asked.isEmpty)
    }

    @Test func itRefusesWhileABuildRunsThere() async throws {
        let runner = try runner(running: ["/usr/bin/xcodebuild test -workspace \(live)/App.xcworkspace -scheme App"])
        await #expect(throws: WorktreeRemove.Refusal.building(live)) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
        #expect(!runner.asked.contains { $0.contains("worktree remove") })
    }

    /// Without `--confirm`, a path git doesn't list as a linked worktree is said, from git's own list.
    @Test func theDryRunSaysAPathGitDoesntListAsALinkedWorktree() async throws {
        let runner = try runner()
        let path = mac.root + "/elsewhere"
        await #expect(throws: WorktreeRemove.Refusal.notListed(path)) {
            try await WorktreeRemove.plan(path: path, force: false, confirming: false, project: mac.project, machine: mac.machine(runner))
        }
    }

    @Test func theDryRunNamesWhatWouldGoAndRemovesNothing() async throws {
        let runner = try runner()
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: false, project: mac.project, machine: mac.machine(runner))
        let text = WorktreeRemove.text(plan)
        #expect(text.contains("git worktree remove \(live)"))
        #expect(text.contains("Its branch linked has 2 commits no other branch or remote has; removing the worktree keeps the branch"))
        #expect(text.contains("(U2): deleted"))
        #expect(text.contains(mac.liveKey))
        #expect(text.contains("its project card"))
        #expect(!runner.asked.contains { $0.contains("worktree remove") || $0.contains("simctl delete") || $0.contains("purge --delete") })
    }

    /// With `--confirm`: git removes the worktree, then prune's removal runs for it, its own config naming its simulator
    /// no reason to keep it.
    @Test func confirmedGitRemovesItThenWhatXcrewMadeGoes() async throws {
        let runner = try runner()
        let config = URL(fileURLWithPath: live + "/.mobilebuildmcp/config.yaml")
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "profiles:\n  App:\n    simulatorId: U2\n".write(to: config, atomically: true, encoding: .utf8)
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        let outcome = await WorktreeRemove.apply(plan, project: mac.project, machine: mac.machine(runner))
        #expect(outcome.status == 0)
        let asked = runner.asked
        let removed = try #require(asked.firstIndex(of: "\(git) worktree remove \(live)"))
        #expect(asked.firstIndex(of: "xcrun simctl delete U2").map { $0 > removed } == true)
        #expect(asked.contains(purgeLive))
        #expect(WorktreeSimulatorRecord.read(mac.recordFile).entries.isEmpty)
    }

    @Test func forceGoesToGit() async throws {
        let runner = try runner()
        let plan = try await WorktreeRemove.plan(path: live, force: true, confirming: true, project: mac.project, machine: mac.machine(runner))
        _ = await WorktreeRemove.apply(plan, project: mac.project, machine: mac.machine(runner))
        #expect(runner.asked.contains("\(git) worktree remove --force \(live)"))
    }

    /// Git's refusal is said as git says it, with git's status, and nothing else is touched.
    @Test func gitsRefusalIsGitsAndNothingElseGoes() async throws {
        let refusal = "fatal: '\(live)' contains modified or untracked files, use --force to delete it\n"
        let runner = try runner(extra: ["\(git) worktree remove \(live)": .init(status: 128, stderr: refusal)])
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        let outcome = await WorktreeRemove.apply(plan, project: mac.project, machine: mac.machine(runner))
        #expect(outcome.status == 128)
        #expect(outcome.text == refusal.trimmingCharacters(in: .newlines))
        #expect(!runner.asked.contains { $0.contains("simctl delete") || $0.contains("purge --delete") })
        #expect(WorktreeSimulatorRecord.read(mac.recordFile).entries.map(\.udid) == ["U2"])
    }

    /// A simulator recorded without setup's mark is named and kept under `remove` too.
    @Test func anUnmarkedSimulatorIsNamedAndKept() async throws {
        let runner = try runner()
        try mac.record([("U2", live)], unmarked: ["U2"])
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        let outcome = await WorktreeRemove.apply(plan, project: mac.project, machine: mac.machine(runner))
        #expect(outcome.text.contains("`xcrun simctl delete U2`"))
        #expect(!runner.asked.contains("xcrun simctl delete U2"))
        #expect(WorktreeSimulatorRecord.read(mac.recordFile).entries.map(\.udid) == ["U2"])
    }

    /// The Mac working in `folder`, as a shell or Claude's Bash tool that went there.
    func machine(_ runner: RecordingRunner, workingIn folder: String) -> Machine {
        Machine(environment: ["XCREW_CACHE": mac.cache.path], home: mac.home, runner: runner, files: RootedFiles(roots: [mac.project.root, URL(fileURLWithPath: mac.root)]), workingDirectory: URL(fileURLWithPath: folder))
    }

    /// The checkout the command works in may be another than the project's, as when a shell went into the worktree.
    @Test func itRefusesTheWorktreeItWorksIn() async throws {
        let runner = try runner()
        await #expect(throws: WorktreeRemove.Refusal.runsHere) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: machine(runner, workingIn: live))
        }
    }

    /// A relative path is the folder's where the command was given.
    @Test func aRelativePathIsTheWorkingFolders() async throws {
        let other = mac.root + "/.claude/worktrees/other"
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        let runner = try runner()
        let plan = try await WorktreeRemove.plan(path: "../live", force: false, confirming: false, project: mac.project, machine: machine(runner, workingIn: other))
        #expect(plan.path == live)
    }

    /// Without the running processes there's no telling a build runs there, so nothing goes.
    @Test func itRefusesWhenTheRunningProcessesCantBeRead() async throws {
        let runner = try runner(extra: ["ps -axo pid=,ppid=,etime=,command=": .init(status: 1)])
        await #expect(throws: WorktreeRemove.Refusal.processesUnread) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// An xcodebuild started in the worktree names no path of it: its working folder does.
    @Test func itRefusesABuildWorkingInTheWorktree() async throws {
        let runner = try runner(running: ["/usr/bin/xcodebuild test -scheme App"], extra: ["lsof -a -p 100 -d cwd -Fn": .init(status: 0, stdout: "p100\nn\(live)/App\n")])
        try FileManager.default.createDirectory(atPath: live + "/App", withIntermediateDirectories: true)
        await #expect(throws: WorktreeRemove.Refusal.building(live)) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// A build naming the worktree by another spelling of its path, as `/var` for `/private/var`, is still its.
    @Test func itRefusesABuildNamingTheWorktreeByAnotherSpelling() async throws {
        let spelled = mac.project.root.path + "/.claude/worktrees/live"
        #expect(spelled != live)
        let runner = try runner(running: ["/usr/bin/xcodebuild test -workspace \(spelled)/App.xcworkspace -scheme App"])
        await #expect(throws: WorktreeRemove.Refusal.building(live)) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// A build writing into the worktree's MobileBuildMCP workspace is the worktree's.
    @Test func itRefusesABuildWritingIntoItsWorkspace() async throws {
        try mac.workspace(mac.liveKey, root: live)
        let folder = ProjectLayout.canonicalPath(mac.home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(mac.liveKey)").path)
        let runner = try runner(running: ["/usr/bin/xcodebuild build -scheme App -derivedDataPath \(folder)/DerivedData"])
        await #expect(throws: WorktreeRemove.Refusal.building(live)) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// The dry run speaks of the worktree as one to remove, and says once that nothing goes without `--confirm`.
    @Test func theDryRunSpeaksOfAWorktreeToRemove() async throws {
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: false, project: mac.project, machine: mac.machine(try runner()))
        let text = WorktreeRemove.text(plan)
        #expect(!text.contains("gone"))
        #expect(text.components(separatedBy: "without `--confirm`").count == 2)
    }

    /// Commits git couldn't count are said, never taken for none.
    @Test func commitsGitCouldntCountAreSaid() async throws {
        let runner = try runner(extra: [unpushed: .init(status: 128, stderr: "fatal: bad revision\n")])
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: false, project: mac.project, machine: mac.machine(runner))
        #expect(WorktreeRemove.text(plan).contains("git couldn't count the commits only its branch linked has: fatal: bad revision"))
    }

    /// git refusing with nothing said is still said.
    @Test func aSilentRefusalIsSaid() async throws {
        let runner = try runner(extra: ["\(git) worktree remove \(live)": .init(status: 1)])
        let plan = try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        let outcome = await WorktreeRemove.apply(plan, project: mac.project, machine: mac.machine(runner))
        #expect(outcome.text == "git worktree remove exited with status 1, saying nothing")
        #expect(outcome.status == 1)
    }

    /// Any xcodebuild naming the worktree counts, one with a flag that reads like a question too: refusing one that
    /// only asks costs a rerun, removing under a build costs the build.
    @Test(arguments: ["-workspace LIVE/App.xcworkspace -scheme App -showBuildTimingSummary build", "-scheme App build SYMROOT=LIVE/build"])
    func itRefusesABuildNamingTheWorktreeAnywhere(arguments: String) async throws {
        let runner = try runner(running: ["/usr/bin/xcodebuild " + arguments.replacingOccurrences(of: "LIVE", with: live)])
        await #expect(throws: WorktreeRemove.Refusal.building(live)) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// A worktree in a folder with a space in its name is named whole.
    @Test func itRefusesABuildNamingAWorktreeWithASpace() async throws {
        let spaced = mac.root + "/.claude/worktrees/my work"
        try FileManager.default.createDirectory(atPath: spaced, withIntermediateDirectories: true)
        let listed = FakeRunner.worktreeList(main: mac.root, linked: [live, spaced])
        let runner = try runner(running: ["/usr/bin/xcodebuild test -workspace \(spaced)/App.xcworkspace -scheme App"], extra: ["\(git) worktree list --porcelain": listed])
        await #expect(throws: WorktreeRemove.Refusal.building(spaced)) {
            try await WorktreeRemove.plan(path: spaced, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// The programs' list and the working folders are read as the commands' are: one that fails rules nothing out.
    @Test(arguments: ["ps -axo pid=,comm=", "lsof -a -p 100 -d cwd -Fn"])
    func itRefusesWhenAProcessReadFails(command: String) async throws {
        let runner = try runner(running: ["/usr/bin/xcodebuild test -scheme App"], extra: [command: .init(status: 1)])
        await #expect(throws: WorktreeRemove.Refusal.processesUnread) {
            try await WorktreeRemove.plan(path: live, force: false, confirming: true, project: mac.project, machine: mac.machine(runner))
        }
    }

    /// The dry run says when the hooks' run times go, and warns of a simulator's apps only when one would be deleted.
    @Test func theDryRunWarnsOfASimulatorOnlyWhenOneGoes() async throws {
        let runner = try runner()
        try mac.record([])
        let text = WorktreeRemove.text(try await WorktreeRemove.plan(path: live, force: false, confirming: false, project: mac.project, machine: mac.machine(runner)))
        #expect(!text.contains("Deleting a simulator"))
        #expect(text.contains("The run times and ledgers xcrew's hooks kept for it go at the next session's start."))
    }

    /// git takes `--exclude` before `--branches` without `refs/heads/` (git-rev-parse(1)): the count remove asks for, run
    /// by git, finds the commits only the worktree's branch has.
    @Test func gitCountsTheCommitsOnlyTheBranchHas() async throws {
        try await GitRepository.withWorktree { main, worktree in
            for message in ["one", "two"] { try #require(await GitRepository.git(["commit", "-q", "--allow-empty", "-m", message], in: worktree)) }
            let counted = await SystemCommandRunner().run(WorktreeRemove.unpushedCount(branch: "wt", in: main), stdin: nil)
            #expect(counted.stdout == "2\n")
        }
    }
}
