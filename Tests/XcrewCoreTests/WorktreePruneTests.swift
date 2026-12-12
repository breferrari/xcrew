import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// `xcrew worktree prune`: what xcrew made for this repository's worktrees that are gone, found only through what names
/// them (the simulator record, a project card, the launcher's stamp, a MobileBuildMCP workspace's root), and removed only
/// when asked.
struct WorktreePruneTests {
    let project = Project.temporary(containing: [".claude/worktrees/live", "home"])
    var root: String { ProjectLayout.canonicalPath(project.root.path) }
    var gone: String { root + "/.claude/worktrees/gone" }
    var live: String { root + "/.claude/worktrees/live" }
    var home: URL { project.root.appending(path: "home") }
    var cache: URL { home.appending(path: "cache") }
    var goneKey: String { RunLog.workspaceKey(root: gone) }
    var liveKey: String { RunLog.workspaceKey(root: live) }
    var purgeDelete: String { "mobilebuildmcp purge --delete --scope workspace --workspace-key \(goneKey) --classes all,derivedData --confirm delete-mobilebuildmcp-storage --json" }

    /// A purge report of the workspaces `keys`, each 2 GB, in this home's MobileBuildMCP folder.
    func report(_ keys: [String]) -> String {
        let entries = keys.map { key in
            #"{"workspaceKey":"\#(key)","path":"~/Library/Developer/MobileBuildMCP/workspaces/\#(key)","totals":{"bytes":2000000000},"classes":{"derivedData":{"bytes":1900000000,"exists":true,"cleanupEligible":true},"logs":{"bytes":100000000,"exists":true,"cleanupEligible":true}}}"#
        }
        return #"{"totals":{"bytes":\#(keys.count * 2_000_000_000)},"workspaces":[\#(entries.joined(separator: ","))]}"#
    }

    /// The workspace `key`'s build log, naming the container in `root`, as MobileBuildMCP writes it.
    func workspace(_ key: String, root: String) throws {
        let log = home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(key)/logs/build_sim_1.log")
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "xcodebuild build -workspace \(root)/App.xcworkspace -scheme App\n".write(to: log, atomically: true, encoding: .utf8)
    }

    func card(_ folder: String, named name: String) throws -> URL {
        let file = cache.appending(path: "cards/\(name).json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(ProjectCard.Entry(folder: folder, branch: "wt", updated: 1, text: "card")).write(to: file)
        return file
    }

    func stamp(_ checkout: String) throws -> URL {
        let file = cache.appending(path: "roots" + checkout + ".key")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "0123456789abcdef\n".write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    var recordFile: URL { project.root.appending(path: ".git/xcrew/worktree-simulators") }

    /// The record of `lines`, each simulator marked as setup made it unless it's in `unmarked`.
    func record(_ lines: [(String, String)], unmarked: Set<String> = []) throws {
        try FileManager.default.createDirectory(at: recordFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let marks = lines.map(\.0).filter { !unmarked.contains($0) }.map { "made \($0)\n" }
        try (lines.map { "\($0.0)\t\($0.1)\n" } + marks).joined().write(to: recordFile, atomically: true, encoding: .utf8)
    }

    /// The Mac: this repository with a live worktree and one gone, the gone one's simulator booted, both worktrees'
    /// workspaces, and `running` as its processes; `extra` answers besides.
    func runner(running: [String] = [], workspaces: [String]? = nil, extra: [String: CommandResult] = [:]) -> RecordingRunner {
        let ps = running.enumerated().map { "  \($0.offset + 100)     1 00:10 \($0.element)\n" }.joined()
        let responses: [String: CommandResult] = [
            "git -C \(project.root.path) rev-parse --path-format=absolute --git-common-dir": .init(status: 0, stdout: project.root.path + "/.git\n"),
            "git -C \(project.root.path) rev-parse --show-prefix": .init(status: 0, stdout: "\n"),
            "git -C \(project.root.path) worktree list --porcelain": FakeRunner.worktreeList(main: root, linked: [live]),
            "xcrun simctl list devices --json": FakeRunner.simctlDevices([("xcrew-App-gone", "U1", "Booted", true), ("xcrew-App-live", "U2", "Shutdown", true)]),
            "mobilebuildmcp purge --report --scope all --json": .init(status: 0, stdout: report(workspaces ?? [goneKey, liveKey])),
            "ps -axo pid=,ppid=,etime=,command=": .init(status: 0, stdout: ps),
            "xcrun simctl shutdown U1": .init(status: 0),
            "xcrun simctl delete U1": .init(status: 0),
            purgeDelete: .init(status: 0, stdout: "{}"),
            "mobilebuildmcp purge --report --scope workspace --workspace-key \(goneKey) --json": .init(status: 0, stdout: #"{"totals":{"bytes":7500000},"workspaces":[]}"#),
        ].merging(extra) { $1 }
        return RecordingRunner(FakeRunner(responses: responses))
    }

    func machine(_ runner: RecordingRunner) -> Machine {
        Machine(environment: ["XCREW_CACHE": cache.path], home: home, runner: runner, files: RootedFiles(roots: [project.root, URL(fileURLWithPath: root)]))
    }

    /// Everything a gone worktree and a live one have: a simulator each in the record, a card, a stamp, a workspace.
    func everything() throws -> (goneCard: URL, liveCard: URL, goneStamp: URL, liveStamp: URL) {
        try record([("U1", gone), ("U2", live)])
        try workspace(goneKey, root: gone)
        try workspace(liveKey, root: live)
        return (try card(gone, named: "gone"), try card(live, named: "live"), try stamp(gone), try stamp(live))
    }

    @Test func withoutConfirmItSaysWhatWouldGoAndRemovesNothing() async throws {
        let files = try everything()
        let runner = runner()
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(plan.checkouts.map(\.root) == [gone])
        let text = WorktreePrune.text(plan)
        #expect(text.contains(gone))
        #expect(!text.contains(live))
        #expect(text.contains("xcrew-App-gone (U1)"))
        #expect(text.contains(goneKey))
        #expect(text.contains("--confirm"))
        #expect(!runner.asked.contains { $0.hasPrefix("xcrun simctl shutdown") || $0.hasPrefix("xcrun simctl delete") || $0.contains("purge --delete") })
        for file in [files.goneCard, files.liveCard, files.goneStamp, files.liveStamp] { #expect(FileManager.default.fileExists(atPath: file.path)) }
    }

    @Test func confirmedItRemovesEachPartAndLeavesTheLiveWorktreeAlone() async throws {
        let files = try everything()
        let runner = runner()
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(runner.asked.contains("xcrun simctl shutdown U1"))
        #expect(runner.asked.contains("xcrun simctl delete U1"))
        #expect(runner.asked.contains(purgeDelete))
        #expect(!runner.asked.contains { $0.contains("U2") || $0.contains("--workspace-key \(liveKey)") && $0.contains("--delete") })
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.map(\.udid) == ["U2"])
        #expect(!FileManager.default.fileExists(atPath: files.goneCard.path))
        #expect(!FileManager.default.fileExists(atPath: files.goneStamp.path))
        #expect(FileManager.default.fileExists(atPath: files.liveCard.path))
        #expect(FileManager.default.fileExists(atPath: files.liveStamp.path))
    }

    /// Nothing is found by looking for missing folders: a gone folder inside the main checkout counts only through what
    /// names it, and only for what names it.
    @Test func aGoneFolderCountsOnlyThroughWhatNamesIt() async throws {
        let card = try card(root + "/.claude/worktrees/carded", named: "carded")
        let runner = runner(workspaces: [])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(plan.checkouts.map(\.root) == [root + "/.claude/worktrees/carded"])
        #expect(plan.checkouts.first?.cards == [card])
        #expect(plan.checkouts.first?.simulators == [])
        #expect(plan.checkouts.first?.workspaces == [])
        #expect(plan.checkouts.first?.stamp == nil)
    }

    /// A project a folder down in a removed worktree is gone with the worktree: the folder above it went too.
    @Test func aProjectInsideAGoneWorktreeIsGone() async throws {
        _ = try card(gone + "/App", named: "nested")
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [])))
        #expect(plan.checkouts.map(\.root) == [gone + "/App"])
    }

    /// A worktree outside the main checkout whose folder above is missing too may be on a share that isn't mounted:
    /// it isn't gone, and its simulator stays.
    @Test func aRecordedWorktreeWhoseFolderAboveIsMissingIsntGone() async throws {
        try record([("U1", home.path + "/share/wt")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [])))
        #expect(plan.checkouts.isEmpty)
    }

    /// A gone root that nothing ties to this repository, as another project's, is left to `xcrew space`.
    @Test func aGoneRootOfAnotherRepositoryIsLeftAlone() async throws {
        let other = home.path + "/Other"
        let key = RunLog.workspaceKey(root: other)
        try workspace(key, root: other)
        _ = try card(other, named: "other")
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [key])))
        #expect(plan.checkouts.isEmpty)
    }

    /// MobileBuildMCP's purge has no sign of a build writing DerivedData, so a workspace a build writes into is skipped.
    @Test func aWorkspaceABuildWritesIntoIsSkipped() async throws {
        try record([("U1", gone)])
        try workspace(goneKey, root: gone)
        let folder = ProjectLayout.canonicalPath(home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(goneKey)").path)
        let runner = runner(running: ["/usr/bin/xcodebuild build -scheme App -derivedDataPath \(folder)/DerivedData"], workspaces: [goneKey])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(plan.checkouts.first?.workspaces.first?.skipped == "a build is writing into it")
        #expect(WorktreePrune.text(plan).contains("a build is writing into it"))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains(purgeDelete))
        #expect(runner.asked.contains("xcrun simctl delete U1"))
    }

    /// A step that fails is said, the record keeps that simulator's line, and the other steps go on.
    @Test func aFailedStepIsSaidAndTheRestGoesOn() async throws {
        let files = try everything()
        let runner = runner(extra: ["xcrun simctl delete U1": .init(status: 1, stderr: "Invalid device: U1\n")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        let outcome = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(outcome.failed)
        #expect(outcome.text.contains("Invalid device: U1"))
        #expect(runner.asked.contains(purgeDelete))
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.map(\.udid) == ["U1", "U2"])
        #expect(!FileManager.default.fileExists(atPath: files.goneCard.path))
    }

    /// A recorded simulator that's no longer there only loses its line.
    @Test func aRecordedSimulatorThatsGoneOnlyLosesItsLine() async throws {
        try record([("U9", gone)])
        let runner = runner(workspaces: [])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains { $0.contains("U9") })
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.isEmpty)
    }

    @Test func outsideGitThereIsNoPlan() async throws {
        await #expect(throws: WorktreePrune.Refusal.notInGit) {
            try await WorktreePrune.plan(project: project, machine: machine(RecordingRunner(FakeRunner())))
        }
    }

    @Test func whenGitCantListItsWorktreesItSaysWhy() async throws {
        let runner = runner(extra: ["git -C \(project.root.path) worktree list --porcelain": .init(status: 128, stderr: "fatal: not a git repository\n")])
        await #expect(throws: WorktreePrune.Refusal.gitFailed("fatal: not a git repository")) {
            try await WorktreePrune.plan(project: project, machine: machine(runner))
        }
    }

    /// A project folder missing after the main checkout moved to a branch without it was never a worktree: its card and
    /// workspace stay.
    @Test func aFolderMissingAfterABranchSwitchKeepsItsCardAndWorkspace() async throws {
        let legacy = root + "/Apps/Legacy"
        let key = RunLog.workspaceKey(root: legacy)
        try workspace(key, root: legacy)
        _ = try card(legacy, named: "legacy")
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [key])))
        #expect(plan.checkouts.isEmpty)
    }

    /// A bare repository has no main checkout to look in: a folder in a linked worktree's `.claude/worktrees` isn't taken
    /// for one of its worktrees.
    @Test func aBareRepositorysLinkedWorktreeIsntTakenForItsMainCheckout() async throws {
        _ = try card(live + "/.claude/worktrees/x", named: "x")
        let bare = CommandResult(status: 0, stdout: "worktree \(root)\nbare\n\nworktree \(live)\nHEAD 2\nbranch refs/heads/linked\n")
        let runner = runner(workspaces: [], extra: ["git -C \(project.root.path) worktree list --porcelain": bare])
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: live + "/.claude/worktrees"), withIntermediateDirectories: true)
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(plan.checkouts.isEmpty)
    }

    /// When simctl can't list the simulators, none is deleted and the record keeps every line.
    @Test func whenSimctlCantListTheRecordKeepsItsSimulators() async throws {
        try record([("U1", gone)])
        let runner = runner(workspaces: [], extra: ["xcrun simctl list devices --json": .init(status: 1, stderr: "CoreSimulatorService connection became invalid\n")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(WorktreePrune.text(plan).contains("simctl couldn't list"))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains { $0.contains("U1") })
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.map(\.udid) == ["U1"])
    }

    /// A worktree moved with `git worktree move`, or another with the same folder name, may use the simulator the record
    /// gives a gone path: one a live worktree's config names, by id or by name, stays.
    @Test(arguments: ["simulatorId: U1", "simulatorName: xcrew-App-gone"])
    func aSimulatorALiveWorktreesConfigNamesIsKept(line: String) async throws {
        try record([("U1", gone)])
        let config = URL(fileURLWithPath: live + "/.mobilebuildmcp/config.yaml")
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "profiles:\n  App:\n    scheme: App\n    \(line)\n".write(to: config, atomically: true, encoding: .utf8)
        let runner = runner(workspaces: [])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(WorktreePrune.text(plan).contains("kept: \(live) uses it"))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains { $0.contains("U1") && !$0.contains("list") })
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.map(\.udid) == ["U1"])
    }

    /// Without the running processes there's no telling a build writes into a workspace, so none is purged.
    @Test func whenThePsListCantBeReadNoWorkspaceIsPurged() async throws {
        try workspace(goneKey, root: gone)
        let runner = runner(workspaces: [goneKey], extra: ["ps -axo pid=,ppid=,etime=,command=": .init(status: 1)])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(WorktreePrune.text(plan).contains("the running processes couldn't be read"))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains(purgeDelete))
    }

    /// A folder under the stamps whose name ends in `.key`, as a worktree named `api.key` makes, isn't a stamp.
    @Test func aFolderNamedLikeAStampIsntOne() async throws {
        let stamp = try stamp(gone + "/api.key/App")
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [])))
        #expect(plan.checkouts.map(\.root) == [gone + "/api.key/App"])
        #expect(plan.checkouts.first?.stamp == stamp)
    }

    /// A removal that fails is said and not said done, and the outcome fails.
    @Test func aFailedRemovalIsntSaidDone() async throws {
        let file = try card(gone, named: "gone")
        let folder = file.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        let runner = runner(workspaces: [])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        let outcome = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(outcome.failed)
        #expect(outcome.text.contains("couldn't remove"))
        #expect(!outcome.text.contains("removed its"))
    }

    /// A project folder missing inside a live worktree, as after a switch to a branch without it, isn't a gone worktree.
    @Test func aFolderMissingInsideALiveWorktreeIsntGone() async throws {
        let app = live + "/App"
        let key = RunLog.workspaceKey(root: app)
        try workspace(key, root: app)
        _ = try card(app, named: "app")
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [key])))
        #expect(plan.checkouts.isEmpty)
    }

    /// The config of a live worktree whose project is a folder down in it is read where setup writes it.
    @Test func aSimulatorALiveWorktreesNestedProjectNamesIsKept() async throws {
        try record([("U1", gone)])
        let config = URL(fileURLWithPath: live + "/ios/.mobilebuildmcp/config.yaml")
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "profiles:\n  App:\n    simulatorId: U1\n".write(to: config, atomically: true, encoding: .utf8)
        let runner = runner(workspaces: [], extra: ["git -C \(project.root.path) rev-parse --show-prefix": .init(status: 0, stdout: "ios/\n")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(WorktreePrune.text(plan).contains("kept: \(live) uses it"))
    }

    /// An xcodebuild in an Xcode whose path has a space is known by its program, as `ps -o comm=` gives it whole.
    @Test func aBuildFromAnXcodeWithASpaceInItsPathIsSeen() async throws {
        try workspace(goneKey, root: gone)
        let folder = ProjectLayout.canonicalPath(home.appending(path: "Library/Developer/MobileBuildMCP/workspaces/\(goneKey)").path)
        let xcodebuild = "/Applications/Xcode 27.app/Contents/Developer/usr/bin/xcodebuild"
        let runner = runner(running: ["\(xcodebuild) build -scheme App -derivedDataPath \(folder)/DerivedData"], workspaces: [goneKey],
                            extra: ["ps -axo pid=,comm=": .init(status: 0, stdout: "  100 \(xcodebuild)\n")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(plan.checkouts.first?.workspaces.first?.skipped == "a build is writing into it")
    }

    /// simctl answering with what isn't its device list is a failed listing, not an empty one.
    @Test func whenSimctlsAnswerIsntItsListTheRecordKeepsItsSimulators() async throws {
        try record([("U1", gone)])
        let runner = runner(workspaces: [], extra: ["xcrun simctl list devices --json": .init(status: 0, stdout: "")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        let outcome = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.map(\.udid) == ["U1"])
        #expect(outcome.failed)
    }

    /// A booted simulator that won't shut down isn't deleted.
    @Test func aSimulatorThatWontShutDownIsntDeleted() async throws {
        try record([("U1", gone)])
        let runner = runner(workspaces: [], extra: ["xcrun simctl shutdown U1": .init(status: 1, stderr: "Unable to shutdown device\n")])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        let outcome = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains("xcrun simctl delete U1"))
        #expect(outcome.failed)
        #expect(outcome.text.contains("Unable to shutdown device"))
    }

    /// A workspace kept because the running processes couldn't be read leaves the cleanup unfinished.
    @Test func aWorkspaceKeptForAnUnreadPsListFailsTheOutcome() async throws {
        try workspace(goneKey, root: gone)
        let runner = runner(workspaces: [goneKey], extra: ["ps -axo pid=,ppid=,etime=,command=": .init(status: 1)])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(await WorktreePrune.apply(plan, machine: machine(runner)).failed)
    }

    /// A simulator recorded without setup's mark may be one two clones came to share under the earlier lookup by name:
    /// prune deletes nothing and drops nothing for it, and names the commands that delete it, booted as this one is.
    @Test func aSimulatorRecordedWithoutTheMarkIsOnlyNamed() async throws {
        try record([("U1", gone)], unmarked: ["U1"])
        let runner = runner(workspaces: [])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(WorktreePrune.text(plan).contains("`xcrun simctl shutdown U1 && xcrun simctl delete U1`"))
        #expect(WorktreePrune.text(plan).contains("loses the apps installed on it and their data"))
        let outcome = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(!runner.asked.contains { $0.contains("U1") && !$0.contains("list") })
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.map(\.udid) == ["U1"])
        #expect(!outcome.failed)
    }

    /// An unmarked simulator no longer on this Mac only loses its line: no simulator goes with it.
    @Test func anUnmarkedSimulatorNoLongerOnThisMacLosesItsLine() async throws {
        try record([("U9", gone)], unmarked: ["U9"])
        let runner = runner(workspaces: [])
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner))
        #expect(!WorktreePrune.text(plan).contains("simctl delete U9"))
        _ = await WorktreePrune.apply(plan, machine: machine(runner))
        #expect(WorktreeSimulatorRecord.read(recordFile).entries.isEmpty)
    }

    /// An unmarked simulator a live worktree uses is said to be in use, with no command to delete it.
    @Test func anUnmarkedSimulatorALiveWorktreeUsesIsSaidInUse() async throws {
        try record([("U1", gone)], unmarked: ["U1"])
        let config = URL(fileURLWithPath: live + "/.mobilebuildmcp/config.yaml")
        try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "profiles:\n  App:\n    simulatorId: U1\n".write(to: config, atomically: true, encoding: .utf8)
        let plan = try await WorktreePrune.plan(project: project, machine: machine(runner(workspaces: [])))
        #expect(WorktreePrune.text(plan).contains("kept: \(live) uses it"))
        #expect(!WorktreePrune.text(plan).contains("simctl delete U1"))
    }
}
