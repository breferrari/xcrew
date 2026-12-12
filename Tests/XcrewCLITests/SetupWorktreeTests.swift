import Foundation
import Testing
@testable import XcrewCLI
@testable import XcrewCore
import XcrewTestSupport

/// `xcrew setup --worktree`: a linked worktree's MobileBuildMCP config, taken from its main checkout's.
@Suite struct SetupWorktreeTests {
    /// The main checkout's config: a profile with an absolute DerivedData, outside the checkout, and one written from
    /// the root.
    static let mainConfig = """
        schemaVersion: 1
        sessionDefaultsProfiles:
          unit:
            projectPath: 'App.xcodeproj'
            scheme: 'App'
            derivedDataPath: '/Users/someone/DerivedData/App'
        activeSessionDefaultsProfile: unit

        """

    /// A worktree whose git says its main checkout is `main`, or a main checkout when `main` is nil.
    static func worktree(main: Project?, environment: [String: String] = [:]) -> (Project, CheckContext) {
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        var runner = FakeRunner()
        if let main { runner.linkWorktree(worktree, to: main) } else {
            runner.responses["git -C \(worktree.root.path) rev-parse --path-format=absolute --git-dir --git-common-dir --show-prefix"] = CommandResult(status: 0, stdout: "\(worktree.root.path)/.git\n\(worktree.root.path)/.git\n\n")
        }
        return (worktree, .fake(runner, project: worktree, environment: environment))
    }

    static func config(_ project: Project) -> String? {
        try? String(contentsOf: project.mobileBuildMCPConfig, encoding: .utf8)
    }

    @Test func aWorktreeTakesTheMainCheckoutsConfig() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write(Self.mainConfig, to: ".mobilebuildmcp/config.yaml")
        let (worktree, context) = Self.worktree(main: main)
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.status == 0)
        #expect(Self.config(worktree) == Self.mainConfig.replacingOccurrences(of: "    derivedDataPath: '/Users/someone/DerivedData/App'\n", with: ""))
        #expect(run.output == [
            "xcrew: wrote .mobilebuildmcp/config.yaml from the main checkout's (\(main.root.path))",
            "xcrew: left out derivedDataPath /Users/someone/DerivedData/App, which the main checkout uses: this worktree's builds go in a DerivedData of its own",
            "xcrew: a running MobileBuildMCP takes these session defaults without a restart, one call each:",
            #"  session_set_defaults {"createIfNotExists":true,"profile":"unit","projectPath":"\#(worktree.root.path)/App.xcodeproj","scheme":"App"}"#,
            "xcrew: restart Claude Code for the config's tool groups and server settings; builds and tests don't wait for it",
        ])
        // xcrew wrote it: a later setup may replace it, and the doctor asks for a restart.
        #expect(ConfigWriter.keeping(worktree) == nil)
    }

    /// A main checkout's config that writes its paths from the root, as setup does (`./App.xcodeproj`): the calls the
    /// worktree's setup prints name the plain path, with no `/./` in it.
    @Test func aPathWrittenFromTheRootIsPrintedPlain() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write("schemaVersion: 1\nsessionDefaultsProfiles:\n  unit:\n    projectPath: './App.xcodeproj'\n    scheme: 'App'\nactiveSessionDefaultsProfile: unit\n", to: ".mobilebuildmcp/config.yaml")
        let (worktree, context) = Self.worktree(main: main)
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.output.filter { $0.contains("session_set_defaults") } == [#"  session_set_defaults {"createIfNotExists":true,"profile":"unit","projectPath":"\#(worktree.root.path)/App.xcodeproj","scheme":"App"}"#])
    }

    /// Setup again with the server part as it was: the calls carry the change, and no restart is asked for.
    @Test func aSecondSetupThatChangesOnlyProfilesAsksForNoRestart() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write(Self.mainConfig, to: ".mobilebuildmcp/config.yaml")
        let (worktree, context) = Self.worktree(main: main)
        _ = await Run("setup", "--worktree", context: context)
        main.write(Self.mainConfig.replacingOccurrences(of: "scheme: 'App'", with: "scheme: 'AppTests'"), to: ".mobilebuildmcp/config.yaml")
        let again = await Run("setup", "--worktree", "--force", context: context)
        #expect(again.output.contains { $0.contains(#""scheme":"AppTests""#) }, "\(again.output)")
        #expect(!again.output.contains { $0.hasPrefix("xcrew: restart") }, "\(again.output.joined(separator: " | "))")
        _ = worktree
    }

    /// Like setup, it keeps `.mobilebuildmcp/` out of git, in the exclude file every worktree of the repository shares.
    @Test func theConfigIsKeptOutOfGit() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write(Self.mainConfig, to: ".mobilebuildmcp/config.yaml")
        main.write("", to: ".git/info/exclude")
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        var runner = FakeRunner(responses: ["git -C \(worktree.root.path) rev-parse --git-path info/exclude": CommandResult(status: 0, stdout: "\(main.root.path)/.git/info/exclude\n")])
        runner.linkWorktree(worktree, to: main)
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.last == "xcrew: kept .mobilebuildmcp/ out of git (in .git/info/exclude, which isn't committed)", "\(run.output)")
        #expect((try? String(contentsOf: main.root.appending(path: ".git/info/exclude"), encoding: .utf8)) == "/.mobilebuildmcp/\n")
    }

    @Test func aWorktreeConfigEditedSinceIsKept() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write(Self.mainConfig, to: ".mobilebuildmcp/config.yaml")
        let (worktree, context) = Self.worktree(main: main)
        _ = await Run("setup", "--worktree", context: context)
        worktree.write("schemaVersion: 1\n# mine\n", to: ".mobilebuildmcp/config.yaml")
        let run = await Run("setup", "--worktree", context: context)
        #expect(Self.config(worktree) == "schemaVersion: 1\n# mine\n")
        #expect(run.output == ["xcrew: .mobilebuildmcp/config.yaml was edited after xcrew wrote it; left as is (--force replaces it, keeping a backup)"])
    }

    @Test func theMainCheckoutWithoutAConfigIsSaidSo() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        // Claude runs it, so the answer names the launcher by its full path.
        let (_, context) = Self.worktree(main: main, environment: ["XCREW_ROOT": "/plugins/xcrew"])
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.status == 1)
        #expect(run.output == ["xcrew: the main checkout (\(main.root.path)) has no .mobilebuildmcp/config.yaml; `/plugins/xcrew/libexec/xcrew setup` there, or plain `/plugins/xcrew/libexec/xcrew setup` here, writes one"])
    }

    /// Its config is the main checkout's, so the options that answer setup's questions have no place beside it.
    @Test func anotherOptionIsAUsageError() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write(Self.mainConfig, to: ".mobilebuildmcp/config.yaml")
        let (worktree, context) = Self.worktree(main: main)
        let run = await Run("setup", "--worktree", "--test-scheme", "AppTests", context: context)
        #expect(run.status == 64)
        #expect(run.errors == ["setup --worktree takes no option but --force, --no-simulator, --fresh-simulator, --auto and --finished-test-bundles: the profiles are the main checkout's"])
        #expect(Self.config(worktree) == nil)
    }

    @Test func outsideAWorktreeItIsAUsageError() async {
        let (_, context) = Self.worktree(main: nil)
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.status == 64)
        #expect(run.errors == ["setup --worktree runs in a linked git worktree; this is a main checkout, or not in git"])
    }

    // MARK: Automatic, before the server starts and at a session's start

    /// A main checkout whose config xcrew wrote and no one has edited since.
    static func managedMain(_ yaml: String = mainConfig) throws -> Project {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        _ = try ConfigWriter.write(yaml, to: main, now: Date())
        return main
    }

    @Test func autoTakesAManagedMainCheckoutsConfig() async throws {
        let main = try Self.managedMain()
        let (worktree, context) = Self.worktree(main: main)
        let run = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        #expect(run.status == 0)
        #expect(Self.config(worktree) == """
            schemaVersion: 1
            sessionDefaultsProfiles:
              unit:
                projectPath: 'App.xcodeproj'
                scheme: 'App'
            activeSessionDefaultsProfile: unit

            """)
    }

    /// A main config xcrew didn't write, one edited since, or none: the person's to copy, so nothing is said or written.
    @Test(arguments: ["unmanaged", "edited", "missing"])
    func autoLeavesAMainConfigThatIsntXcrewsAlone(_ state: String) async throws {
        let main: Project
        switch state {
        case "unmanaged":
            main = Project.temporary(containing: ["App.xcodeproj"])
            main.write(Self.mainConfig, to: ".mobilebuildmcp/config.yaml")
        case "edited":
            main = try Self.managedMain()
            main.write(Self.mainConfig + "debuggerBackend: lldb-cli\n", to: ".mobilebuildmcp/config.yaml")
        default:
            main = Project.temporary(containing: ["App.xcodeproj"])
        }
        let (worktree, context) = Self.worktree(main: main)
        let run = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        #expect(run.status == 0)
        #expect(run.output.isEmpty && run.errors.isEmpty, "\(run.output) \(run.errors)")
        #expect(Self.config(worktree) == nil)
    }

    @Test func autoInAMainCheckoutDoesNothing() async {
        let (project, context) = Self.worktree(main: nil)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.status == 0)
        #expect(run.output.isEmpty && run.errors.isEmpty, "\(run.output) \(run.errors)")
        #expect(Self.config(project) == nil)
    }

    @Test func autoLeavesAWorktreeConfigEditedSince() async throws {
        let main = try Self.managedMain()
        let (worktree, context) = Self.worktree(main: main)
        _ = await Run("setup", "--worktree", "--no-simulator", context: context)
        worktree.write("schemaVersion: 1\n# mine\n", to: ".mobilebuildmcp/config.yaml")
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.status == 0)
        #expect(run.output.isEmpty, "\(run.output)")
        #expect(Self.config(worktree) == "schemaVersion: 1\n# mine\n")
    }

    /// Backdates the worktree's config, so a run that rewrites it, even with the same text, shows.
    static func backdated(_ worktree: Project) throws -> Date {
        let then = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: then], ofItemAtPath: worktree.mobileBuildMCPConfig.path)
        return then
    }

    static func modified(_ worktree: Project) throws -> Date? {
        try FileManager.default.attributesOfItem(atPath: worktree.mobileBuildMCPConfig.path)[.modificationDate] as? Date
    }

    /// The launcher's call has nothing to do once the worktree has a config, xcrew's included.
    @Test func autoWithoutSimulatorsLeavesAConfigThereAlone() async throws {
        let main = try Self.managedMain()
        let (worktree, context) = Self.worktree(main: main)
        _ = await Run("setup", "--worktree", "--no-simulator", context: context)
        let then = try Self.backdated(worktree)
        let run = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        #expect(run.status == 0)
        #expect(run.output.isEmpty, "\(run.output)")
        #expect(try Self.modified(worktree) == then)
    }

    /// Where no simulator becomes the worktree's own (the main config names none, or names one this Mac doesn't have),
    /// a session's start after the first says and writes nothing.
    @Test(arguments: ["no simulator named", "simulator not on this Mac"])
    func autoIsSilentOnceNothingWouldChange(_ case: String) async throws {
        let (worktree, context): (Project, CheckContext)
        if `case` == "no simulator named" {
            (worktree, context) = Self.worktree(main: try Self.managedMain())
        } else {
            let made = Self.withSimulator(devices: [], managed: true)
            (worktree, context) = (made.worktree, made.context)
        }
        let first = await Run("setup", "--worktree", "--auto", context: context)
        #expect(first.output.contains { $0.hasPrefix("xcrew: wrote .mobilebuildmcp/config.yaml") }, "\(first.output)")
        let then = try Self.backdated(worktree)
        let again = await Run("setup", "--worktree", "--auto", context: context)
        #expect(again.status == 0)
        #expect(again.output.isEmpty && again.errors.isEmpty, "\(again.output) \(again.errors)")
        #expect(try Self.modified(worktree) == then)
    }

    /// A simulator that couldn't be made leaves the copied config as it was, and the session's start says why.
    @Test func autoSaysASimulatorItCouldntMake() async throws {
        let (_, worktree, made, name) = Self.withSimulator(managed: true)
        var runner = try #require(made.runner as? FakeRunner)
        runner.responses["xcrun simctl create \(name) \(Self.iPhone18Pro) \(Self.iOS272)"] = CommandResult(status: 1, stderr: "no room")
        let context = CheckContext.fake(runner, project: worktree)
        _ = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        let then = try Self.backdated(worktree)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.output == ["xcrew: couldn't create `\(name)` for this worktree (xcrun simctl create: no room); its profile names the main checkout's simulator"])
        #expect(try Self.modified(worktree) == then)
    }

    /// A config plain `xcrew setup` wrote in the worktree, with profiles of its own, is the person's choice.
    @Test func autoLeavesAConfigSetupWroteHereAlone() async throws {
        let main = try Self.managedMain()
        let (worktree, context) = Self.worktree(main: main)
        let own = Self.mainConfig.replacingOccurrences(of: "scheme: 'App'", with: "scheme: 'AppTests'")
        _ = try ConfigWriter.write(own, to: worktree, now: Date())
        let then = try Self.backdated(worktree)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.status == 0)
        #expect(run.output.isEmpty, "\(run.output)")
        #expect(Self.config(worktree) == own)
        #expect(try Self.modified(worktree) == then)
    }

    /// A config deleted after the worktree got its simulators, then copied again by the launcher, names the worktree's
    /// own simulator again at the next session's start, the one made earlier.
    @Test func autoGivesBackTheRecordedSimulatorToAConfigCopiedAgain() async throws {
        let (_, worktree, context, name) = Self.withSimulator(devices: [("iPhone 18 Pro", "MAIN-UDID"), ("Some other", "NEW-UDID")], managed: true)
        let first = await Run("setup", "--worktree", "--auto", context: context)
        #expect(first.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)`") }, "\(first.output)")
        try FileManager.default.removeItem(at: worktree.mobileBuildMCPConfig)
        _ = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        #expect(Self.config(worktree)?.contains("NEW-UDID") == false)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(Self.config(worktree)?.contains("    simulatorId: 'NEW-UDID'\n") == true)
        #expect(run.output.contains { $0.hasPrefix("xcrew: this worktree uses simulator `Some other`") }, "\(run.output)")
    }

    /// After the launcher's copy, the session's start gives the worktree simulators of its own, once.
    @Test func autoGivesSimulatorsOnceToAConfigTheLauncherCopied() async throws {
        let (_, worktree, context, name) = Self.withSimulator(managed: true)
        _ = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)`") }, "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'NEW-UDID'\n") == true)
        let again = await Run("setup", "--worktree", "--auto", context: context)
        #expect(again.output.isEmpty, "\(again.output)")
    }

    /// A person who chose to share the main checkout's simulators keeps that choice: a session's start makes none.
    @Test func autoLeavesAPersonsNoSimulatorChoiceAlone() async throws {
        let (_, worktree, context, _) = Self.withSimulator(managed: true)
        _ = await Run("setup", "--worktree", "--no-simulator", context: context)
        let then = try Self.backdated(worktree)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.status == 0)
        #expect(run.output.isEmpty && run.errors.isEmpty, "\(run.output) \(run.errors)")
        #expect(Self.config(worktree)?.contains("simulatorName: 'iPhone 18 Pro'") == true)
        #expect(try Self.modified(worktree) == then)
    }

    /// `--no-simulator` run over the launcher's copy is the person's choice too: the copy is no longer the launcher's, so
    /// a session's start makes no simulator for it.
    @Test func autoLeavesANoSimulatorSetupOverTheLaunchersCopyAlone() async throws {
        let (_, worktree, context, _) = Self.withSimulator(managed: true)
        _ = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        _ = await Run("setup", "--worktree", "--no-simulator", context: context)
        let then = try Self.backdated(worktree)
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.output.isEmpty && run.errors.isEmpty, "\(run.output) \(run.errors)")
        #expect(Self.config(worktree)?.contains("simulatorName: 'iPhone 18 Pro'") == true)
        #expect(try Self.modified(worktree) == then)
    }

    /// Plain setup over the launcher's copy writes the worktree's own profiles, which a session's start then leaves.
    @Test func autoLeavesWhatSetupWroteOverTheLaunchersCopy() async throws {
        let (_, worktree, context, _) = Self.withSimulator(managed: true)
        _ = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        let own = Self.mainConfig.replacingOccurrences(of: "scheme: 'App'", with: "scheme: 'AppTests'")
        _ = try ConfigWriter.write(own, to: worktree, now: Date())
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.output.isEmpty, "\(run.output)")
        #expect(Self.config(worktree) == own)
    }

    /// The launcher's copy gets its simulators at a later start even after the main checkout's config changed, from the
    /// main checkout's config as it is then.
    @Test func autoGivesTheLaunchersCopySimulatorsAfterTheMainConfigChanged() async throws {
        let (main, worktree, context, name) = Self.withSimulator(managed: true)
        _ = await Run("setup", "--worktree", "--no-simulator", "--auto", context: context)
        _ = try ConfigWriter.write(Self.mainWithSimulator.replacingOccurrences(of: "scheme: 'App'", with: "scheme: 'AppKit'"), to: main, now: Date())
        let run = await Run("setup", "--worktree", "--auto", context: context)
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)`") }, "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'NEW-UDID'\n") == true)
        #expect(Self.config(worktree)?.contains("scheme: 'AppKit'") == true)
    }

    @Test(arguments: [["setup", "--auto"], ["setup", "--choices", "--auto"]])
    func autoWithoutWorktreeIsAUsageError(_ argv: [String]) async throws {
        let (_, context) = Self.worktree(main: try Self.managedMain())
        let run = await Run(argv: argv, context: context)
        #expect(run.status == 64)
        #expect(run.errors == ["setup --auto goes with --worktree"])
    }

    @Test(arguments: [["--force"], ["--fresh-simulator"], ["--finished-test-bundles", "keep"]])
    func autoWithAnotherOptionIsAUsageError(_ option: [String]) async throws {
        let main = try Self.managedMain()
        let (_, context) = Self.worktree(main: main)
        let run = await Run(argv: ["setup", "--worktree", "--auto"] + option, context: context)
        #expect(run.status == 64)
        #expect(run.errors == ["setup --worktree --auto takes only --no-simulator"])
    }

    // MARK: A simulator of the worktree's own

    /// The main checkout's config, its profile naming the simulator its runs use.
    static let mainWithSimulator = mainConfig.replacingOccurrences(of: "    scheme: 'App'\n", with: "    scheme: 'App'\n    simulatorName: 'iPhone 18 Pro'\n")
    static let iPhone18Pro = "com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"
    static let iOS272 = "com.apple.CoreSimulator.SimRuntime.iOS-27-2"

    /// `simctl list devices available --json` on a Mac with `devices`, by name and udid, iPhone 18 Pros on iOS 27.2 unless
    /// another type or runtime is given, each in `state`: booted unless said, so a simulator is created, not cloned.
    static func listed(_ devices: [(name: String, udid: String)], more: [(name: String, udid: String, type: String, runtime: String)] = [], state: String = "Booted") -> String {
        let all = devices.map { ($0.name, $0.udid, iPhone18Pro, iOS272) } + more.map { ($0.name, $0.udid, $0.type, $0.runtime) }
        let byRuntime = Dictionary(grouping: all) { $0.3 }
        let runtimes = byRuntime.keys.sorted().map { runtime in
            let entries = (byRuntime[runtime] ?? []).map { #"{"name":"\#($0.0)","udid":"\#($0.1)","isAvailable":true,"state":"\#(state)","deviceTypeIdentifier":"\#($0.2)"}"# }
            return #""\#(runtime)":[\#(entries.joined(separator: ","))]"#
        }
        return #"{"devices":{\#(runtimes.joined(separator: ","))}}"#
    }

    /// A worktree of a main checkout whose config names its simulator, written by xcrew when `managed`, on a Mac with
    /// `devices`, where `simctl create` answers `created`.
    static func withSimulator(devices: [(name: String, udid: String)] = [("iPhone 18 Pro", "MAIN-UDID")], created: String = "NEW-UDID", managed: Bool = false) -> (main: Project, worktree: Project, context: CheckContext, name: String) {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        if managed { _ = try? ConfigWriter.write(mainWithSimulator, to: main, now: Date()) } else { main.write(mainWithSimulator, to: ".mobilebuildmcp/config.yaml") }
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        let name = "xcrew · \(main.root.lastPathComponent) · \(worktree.root.lastPathComponent)"
        var runner = FakeRunner(responses: [
            "xcrun simctl list devices available --json": CommandResult(status: 0, stdout: listed(devices)),
            "xcrun simctl create \(name) \(iPhone18Pro) \(iOS272)": CommandResult(status: 0, stdout: "\(created)\n"),
        ])
        runner.linkWorktree(worktree, to: main)
        return (main, worktree, .fake(runner, project: worktree), name)
    }

    /// The worktree gets a simulator of its own, on the main checkout's device type and runtime, said plainly, and its
    /// profile names it by id.
    @Test func aWorktreeGetsASimulatorOfItsOwn() async {
        let (_, worktree, context, name) = Self.withSimulator()
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.status == 0)
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree") }, "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'NEW-UDID'\n") == true)
        #expect(Self.config(worktree)?.contains("simulatorName") == false)
    }

    /// What setup makes is recorded in the repository's common git folder, by id and worktree, for the doctor.
    @Test func whatSetupMakesIsRecorded() async {
        let (main, worktree, context, _) = Self.withSimulator()
        _ = await Run("setup", "--worktree", context: context)
        let record = WorktreeSimulatorRecord.read(main.root.appending(path: ".git/xcrew/worktree-simulators"))
        #expect(record.entries == [.init(udid: "NEW-UDID", worktree: ProjectLayout.canonical(worktree.root))])
    }

    /// A recorded simulator is the worktree's, whatever its name now says, so none is made beside it.
    @Test func aRecordedSimulatorIsUsedAgainWhateverItsName() async throws {
        let (main, worktree, context, _) = Self.withSimulator()
        var runner = context.runner as? FakeRunner ?? FakeRunner()
        runner.responses["xcrun simctl list devices available --json"] = CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID"), ("renamed", "REC-UDID")]))
        try WorktreeSimulatorRecord().adding("REC-UDID", for: worktree.root).write(to: main.root.appending(path: ".git/xcrew/worktree-simulators"))
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: this worktree uses simulator `renamed` (iPhone 18 Pro, iOS 27.2), made for it earlier"), "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'REC-UDID'\n") == true)
    }

    /// Two clones of one folder name give their worktrees of one folder name the same simulator name, so a simulator is
    /// found again only through this repository's record: one of that name another clone made stays that clone's, and
    /// prune there can't delete the one this worktree uses.
    @Test func twoClonesOfOneFolderNameEachGetASimulatorOfTheirOwn() async throws {
        let base = Project.temporary()
        func clone(_ folder: String) -> (main: Project, worktree: Project) {
            let main = Project(root: base.root.appending(path: "\(folder)/App"))
            let worktree = Project(root: base.root.appending(path: "\(folder)/trees/feature"))
            for project in [main, worktree] {
                try? FileManager.default.createDirectory(at: project.root.appending(path: "App.xcodeproj"), withIntermediateDirectories: true)
            }
            main.write(Self.mainWithSimulator, to: ".mobilebuildmcp/config.yaml")
            return (main, worktree)
        }
        let (first, second) = (clone("first"), clone("second"))
        let name = "xcrew · App · feature"
        var runner = FakeRunner(responses: [
            "xcrun simctl list devices available --json": CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID"), (name, "FIRST-UDID")])),
            "xcrun simctl create \(name) \(Self.iPhone18Pro) \(Self.iOS272)": CommandResult(status: 0, stdout: "SECOND-UDID\n"),
        ])
        runner.linkWorktree(first.worktree, to: first.main)
        runner.linkWorktree(second.worktree, to: second.main)
        let firstRecord = first.main.root.appending(path: ".git/xcrew/worktree-simulators")
        try WorktreeSimulatorRecord().adding("FIRST-UDID", for: first.worktree.root).write(to: firstRecord)
        let run = await Run("setup", "--worktree", context: .fake(runner, project: second.worktree))
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree") }, "\(run.output)")
        #expect(Self.config(second.worktree)?.contains("    simulatorId: 'SECOND-UDID'\n") == true)
        #expect(WorktreeSimulatorRecord.read(second.main.root.appending(path: ".git/xcrew/worktree-simulators")).entries.map(\.udid) == ["SECOND-UDID"])
        #expect(WorktreeSimulatorRecord.read(firstRecord).entries.map(\.udid) == ["FIRST-UDID"])
    }

    /// The worktree's own simulator is found again when the record doesn't have it, as when the record couldn't be written,
    /// another setup's write took its line, or the worktree moved: its config names it by id, and it bears the worktree's
    /// name, so it's used again, never doubled, and recorded again.
    @Test func aSimulatorTheWorktreesConfigNamesIsUsedAgainWithoutARecord() async {
        let (main, worktree, context, name) = Self.withSimulator()
        var runner = context.runner as? FakeRunner ?? FakeRunner()
        runner.responses["xcrun simctl list devices available --json"] = CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID"), (name, "OWN-UDID")]))
        runner.responses["xcrun simctl create \(name) \(Self.iPhone18Pro) \(Self.iOS272)"] = nil
        worktree.write(Self.mainWithSimulator.replacingOccurrences(of: "simulatorName: 'iPhone 18 Pro'", with: "simulatorId: 'OWN-UDID'"), to: ".mobilebuildmcp/config.yaml")
        let run = await Run("setup", "--worktree", "--force", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: this worktree uses simulator `\(name)` (iPhone 18 Pro, iOS 27.2), made for it earlier"), "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'OWN-UDID'\n") == true)
        #expect(WorktreeSimulatorRecord.read(main.root.appending(path: ".git/xcrew/worktree-simulators")).entries.map(\.udid) == ["OWN-UDID"])
    }

    /// A record setup can't write is said, as the next setup won't find the simulator through it.
    @Test func aRecordSetupCantWriteIsSaid() async throws {
        let (main, worktree, context, _) = Self.withSimulator()
        try FileManager.default.createDirectory(at: main.root.appending(path: ".git"), withIntermediateDirectories: true)
        try "not a folder".write(to: main.root.appending(path: ".git/xcrew"), atomically: true, encoding: .utf8)
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.output.contains { $0.hasPrefix("xcrew: couldn't record simulator NEW-UDID as this worktree's in \(main.root.appending(path: ".git/xcrew/worktree-simulators").path)") }, "\(run.output)")
        _ = worktree
    }

    /// Another worktree's setup that wrote the record while this one made its simulator keeps its line.
    @Test func aLineAnotherSetupWroteMeanwhileIsKept() async throws {
        let (main, worktree, context, name) = Self.withSimulator()
        let record = main.root.appending(path: ".git/xcrew/worktree-simulators")
        let runner = WritingRunner(context.runner as? FakeRunner ?? FakeRunner(), when: "xcrun simctl create \(name) \(Self.iPhone18Pro) \(Self.iOS272)") {
            try? WorktreeSimulatorRecord().adding("OTHER-UDID", for: URL(fileURLWithPath: "/other/worktree")).write(to: record)
        }
        _ = await Run("setup", "--worktree", context: .fake(running: runner, project: worktree))
        #expect(WorktreeSimulatorRecord.read(record).entries.map(\.udid) == ["OTHER-UDID", "NEW-UDID"])
    }

    /// `--no-simulator` shares the main checkout's simulator: nothing is made, and the profile names it as before.
    @Test func noSimulatorSharesTheMainCheckouts() async {
        let (_, worktree, context, _) = Self.withSimulator()
        let run = await Run("setup", "--worktree", "--no-simulator", context: context)
        #expect(run.status == 0)
        #expect(!run.output.contains { $0.contains("simulator `") })
        #expect(Self.config(worktree)?.contains("    simulatorName: 'iPhone 18 Pro'\n") == true)
    }

    /// A simulator the main checkout names that this Mac doesn't have: nothing is made, and setup says why.
    @Test func aMainSimulatorThisMacLacksMakesNone() async {
        let (_, worktree, context, _) = Self.withSimulator(devices: [])
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.output.contains("xcrew: the main checkout's simulator, iPhone 18 Pro, isn't on this Mac, so none was made for it in this worktree; its profile names that one"), "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorName: 'iPhone 18 Pro'\n") == true)
    }

    /// A main checkout set up by plain setup names its simulator twice, by name and by id: the worktree's profile names
    /// its own once, as one key.
    @Test func aSimulatorNamedTwiceIsNamedOnce() async {
        let (main, worktree, context, name) = Self.withSimulator()
        main.write(Self.mainWithSimulator.replacingOccurrences(of: "    simulatorName: 'iPhone 18 Pro'\n", with: "    simulatorName: 'iPhone 18 Pro'\n    simulatorId: 'MAIN-UDID'\n") + "sessionDefaults:\n  simulatorName: 'iPhone 18 Pro'\n  simulatorId: 'MAIN-UDID'\n", to: ".mobilebuildmcp/config.yaml")
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree") }, "\(run.output)")
        let written = Self.config(worktree) ?? ""
        #expect(written.components(separatedBy: "simulatorId: 'NEW-UDID'").count - 1 == 2, "\(written)")
        #expect(!written.contains("simulatorName") && !written.contains("MAIN-UDID"), "\(written)")
    }

    /// The id says which runtime when one name is on two: the worktree's is made on the runtime the id is on, not the
    /// first the name finds.
    @Test func theIdSaysWhichRuntime() async {
        let (main, worktree, _, name) = Self.withSimulator()
        main.write(Self.mainWithSimulator.replacingOccurrences(of: "    simulatorName: 'iPhone 18 Pro'\n", with: "    simulatorName: 'iPhone 18 Pro'\n    simulatorId: 'MAIN-UDID'\n"), to: ".mobilebuildmcp/config.yaml")
        let iOS265 = "com.apple.CoreSimulator.SimRuntime.iOS-26-5"
        var runner = FakeRunner(responses: [
            "xcrun simctl list devices available --json": CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID")], more: [("iPhone 18 Pro", "EARLY-UDID", Self.iPhone18Pro, iOS265)])),
            "xcrun simctl create \(name) \(Self.iPhone18Pro) \(Self.iOS272)": CommandResult(status: 0, stdout: "NEW-UDID\n"),
        ])
        runner.linkWorktree(worktree, to: main)
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree") }, "\(run.output)")
    }

    /// Profiles that run on different simulators each get one of their own, named by device type.
    @Test func eachSimulatorTheProfilesUseGetsItsOwn() async {
        let (main, worktree, _, name) = Self.withSimulator()
        let iPad = "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch"
        main.write(Self.mainWithSimulator.replacingOccurrences(of: "activeSessionDefaultsProfile: unit\n", with: "  app:\n    scheme: 'App'\n    simulatorName: 'iPad Pro 13-inch'\nactiveSessionDefaultsProfile: unit\n"), to: ".mobilebuildmcp/config.yaml")
        var runner = FakeRunner(responses: [
            "xcrun simctl list devices available --json": CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID")], more: [("iPad Pro 13-inch", "PAD-UDID", iPad, Self.iOS272)])),
            "xcrun simctl create \(name) · iPhone 18 Pro \(Self.iPhone18Pro) \(Self.iOS272)": CommandResult(status: 0, stdout: "PHONE-NEW\n"),
            "xcrun simctl create \(name) · iPad Pro 13 inch \(iPad) \(Self.iOS272)": CommandResult(status: 0, stdout: "PAD-NEW\n"),
        ])
        runner.linkWorktree(worktree, to: main)
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name) · iPad Pro 13 inch` (iPad Pro 13 inch, iOS 27.2) fresh for this worktree") }, "\(run.output)")
        let written = Self.config(worktree) ?? ""
        #expect(written.contains("simulatorId: 'PHONE-NEW'") && written.contains("simulatorId: 'PAD-NEW'"), "\(written)")
    }

    /// A project a folder down in its repository is named by its repository's folders, so worktrees don't share one.
    @Test func aProjectInASubfolderIsNamedByItsRepositorys() async {
        let mainTop = Project.temporary(containing: ["ios/App.xcodeproj"]), worktreeTop = Project.temporary(containing: ["ios/App.xcodeproj"])
        let main = Project(root: mainTop.root.appending(path: "ios")), worktree = Project(root: worktreeTop.root.appending(path: "ios"))
        main.write(Self.mainWithSimulator, to: ".mobilebuildmcp/config.yaml")
        let name = "xcrew · \(mainTop.root.lastPathComponent) · \(worktreeTop.root.lastPathComponent)"
        let runner = FakeRunner(responses: [
            "git -C \(worktree.root.path) rev-parse --path-format=absolute --git-dir --git-common-dir --show-prefix": CommandResult(status: 0, stdout: "\(mainTop.root.path)/.git/worktrees/wt\n\(mainTop.root.path)/.git\nios/\n"),
            "git -C \(worktree.root.path) worktree list --porcelain": CommandResult(status: 0, stdout: "worktree \(mainTop.root.path)\nHEAD 0\nbranch refs/heads/main\n\nworktree \(worktreeTop.root.path)\nHEAD 0\nbranch refs/heads/wt\n\n"),
            "xcrun simctl list devices available --json": CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID")])),
            "xcrun simctl create \(name) \(Self.iPhone18Pro) \(Self.iOS272)": CommandResult(status: 0, stdout: "NEW-UDID\n"),
        ])
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains { $0.hasPrefix("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree") }, "\(run.output)")
    }

    /// `--no-simulator` belongs to a worktree's setup alone.
    @Test func noSimulatorWithoutWorktreeIsAUsageError() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        #expect(await Run("setup", "--no-simulator", context: .fake(project: project)).errors == ["setup --no-simulator goes with --worktree: plain setup makes no simulator"])
    }

    // MARK: Cloned when it can be

    /// A worktree of a main checkout whose simulator is shut down, where `simctl clone` answers `CLONE-UDID`.
    static func withShutDownSimulator() -> (worktree: Project, runner: FakeRunner, name: String, record: URL) {
        let (main, worktree, context, name) = withSimulator()
        var runner = context.runner as? FakeRunner ?? FakeRunner()
        runner.responses["xcrun simctl list devices available --json"] = CommandResult(status: 0, stdout: listed([("iPhone 18 Pro", "MAIN-UDID")], state: "Shutdown"))
        runner.responses["xcrun simctl clone MAIN-UDID \(name)"] = CommandResult(status: 0, stdout: "CLONE-UDID\n")
        return (worktree, runner, name, main.root.appending(path: ".git/xcrew/worktree-simulators"))
    }

    /// A shut-down main simulator is cloned: settled already, and bringing the main checkout's apps and data, as setup says.
    @Test func aShutDownMainSimulatorIsCloned() async {
        let (worktree, runner, name, _) = Self.withShutDownSimulator()
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: cloned simulator `\(name)` (iPhone 18 Pro, iOS 27.2) from iPhone 18 Pro, with its apps and data, for this worktree"), "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'CLONE-UDID'\n") == true)
    }

    /// A booted main simulator can't be cloned: one is made fresh, and setup says why.
    @Test func aBootedMainSimulatorIsMadeFresh() async {
        let (_, _, context, name) = Self.withSimulator()
        let run = await Run("setup", "--worktree", context: context)
        #expect(run.output.contains("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree: iPhone 18 Pro is booted, and only a shut-down simulator can be cloned"), "\(run.output)")
    }

    /// `--fresh-simulator` makes a clean device even when the main one could be cloned.
    @Test func freshSimulatorAlwaysCreates() async {
        let (worktree, runner, name, _) = Self.withShutDownSimulator()
        let run = await Run("setup", "--worktree", "--fresh-simulator", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) for this worktree"), "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'NEW-UDID'\n") == true)
    }

    /// A clone that fails falls back to a fresh one, saying why.
    @Test func aFailedCloneFallsBackToAFreshOne() async {
        let (worktree, shutDown, name, _) = Self.withShutDownSimulator()
        var runner = shutDown
        runner.responses["xcrun simctl clone MAIN-UDID \(name)"] = CommandResult(status: 1, stdout: "", stderr: "Unable to clone device.\n")
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree: cloning iPhone 18 Pro failed (Unable to clone device.)"), "\(run.output)")
        #expect(Self.config(worktree)?.contains("    simulatorId: 'NEW-UDID'\n") == true)
    }

    /// One made earlier stays the worktree's: `--fresh-simulator` says how to start clean rather than make a twin.
    @Test func freshSimulatorKeepsOneMadeEarlierAndSaysHowToStartClean() async throws {
        let (worktree, shutDown, name, record) = Self.withShutDownSimulator()
        try WorktreeSimulatorRecord().adding("EARLIER-UDID", for: worktree.root).write(to: record)
        var runner = shutDown
        runner.responses["xcrun simctl list devices available --json"] = CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID"), (name, "EARLIER-UDID")], state: "Shutdown"))
        let run = await Run("setup", "--worktree", "--fresh-simulator", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: this worktree uses simulator `\(name)` (iPhone 18 Pro, iOS 27.2), made for it earlier. Once it's deleted, running this setup again makes a fresh one; the delete loses the apps installed on it and their data, so it's the person's to agree to: `xcrun simctl delete EARLIER-UDID`"), "\(run.output)")
    }

    /// Sharing the main checkout's simulator and making a fresh one can't both be.
    @Test func noSimulatorAndFreshSimulatorTogetherAreAUsageError() async {
        let (_, _, context, _) = Self.withSimulator()
        let run = await Run("setup", "--worktree", "--no-simulator", "--fresh-simulator", context: context)
        #expect(run.status == 64)
        #expect(run.errors == ["setup --worktree takes --no-simulator or --fresh-simulator, not both"])
    }

    @Test func freshSimulatorWithoutWorktreeIsAUsageError() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        #expect(await Run("setup", "--fresh-simulator", context: .fake(project: project)).errors == ["setup --fresh-simulator goes with --worktree: plain setup makes no simulator"])
    }

    /// A main simulator neither shut down nor booted, as one still shutting down, is said as it is.
    @Test func aMainSimulatorShuttingDownIsSaidAsItIs() async {
        let (worktree, shutDown, name, _) = Self.withShutDownSimulator()
        var runner = shutDown
        runner.responses["xcrun simctl list devices available --json"] = CommandResult(status: 0, stdout: Self.listed([("iPhone 18 Pro", "MAIN-UDID")], state: "Shutting Down"))
        let run = await Run("setup", "--worktree", context: .fake(runner, project: worktree))
        #expect(run.output.contains("xcrew: created simulator `\(name)` (iPhone 18 Pro, iOS 27.2) fresh for this worktree: iPhone 18 Pro isn't shut down (Shutting Down), and only a shut-down simulator can be cloned"), "\(run.output)")
    }
}
