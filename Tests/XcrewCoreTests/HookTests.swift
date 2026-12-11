import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

@Suite struct HookTests {
    @Test func readsTheEventItNeeds() async {
        let event = HookEvent(json: Data(#"{"hook_event_name":"SessionStart","cwd":"/work/App","source":"startup"}"#.utf8))
        #expect(event == HookEvent(name: "SessionStart", cwd: "/work/App"))
        #expect(HookEvent(json: Data("not json".utf8)).name == "SessionStart")
    }

    @Test func replyShape() async throws {
        let json = HookReply(event: HookEvent(name: "SessionStart"), context: "rules").json
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let specific = try #require(object["hookSpecificOutput"] as? [String: String])
        #expect(specific == ["hookEventName": "SessionStart", "additionalContext": "rules"])
    }

    @Test func briefingOnlyInAppleProjects() async {
        let elsewhere = SessionBriefing(project: .temporary(), machine: CheckContext.fake().machine)
        #expect(await elsewhere.text(routing: "rules") == nil)

        let project = Project.temporary(containing: ["App.xcodeproj"])
        let text = await SessionBriefing(project: project, machine: CheckContext.fake(project: project).machine).text(routing: "rules\n")
        #expect(text?.hasPrefix("rules\n- **xcrew:** MobileBuildMCP isn't usable here (not installed") == true)
        #expect(text?.contains("/xcrew:setup") == true)
    }

    /// Claude learns the profiles this config defines, not a fixed list that may name ones it lacks.
    @Test func briefingNamesTheConfiguredProfiles() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write(ConfigRenderer.render(.init(container: "App.xcodeproj", testSimulator: "iPhone 17", appScheme: "App", testScheme: "App"), root: project.root), to: ".mobilebuildmcp/config.yaml")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n")
        #expect(text?.contains("- **xcrew:** MobileBuildMCP profiles here: `unit` (active), `app`. Switch with `session_use_defaults_profile`.") == true)
    }

    /// A scheme whose test plan runs its tests under several configurations is named with them, so Claude knows a test
    /// can fail under one and pass under another; a plan with one configuration isn't.
    @Test func briefingNamesATestPlansConfigurations() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.writeScheme("App", plan: "App.xctestplan")
        project.write(#"{"configurations":[{"id":"1","name":"Light","options":{}},{"id":"2","name":"Dark","options":{}}],"defaultOptions":{},"testTargets":[],"version":1}"#, to: "App.xctestplan")
        project.writeScheme("Other", plan: "One.xctestplan")
        project.write(#"{"configurations":[{"id":"1","name":"Only","options":{}}],"defaultOptions":{},"testTargets":[],"version":1}"#, to: "One.xctestplan")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n")
        #expect(text?.contains("- **xcrew:** Test plan `App`, the default of 1 scheme, runs each test under each of its configurations: Light and Dark. A test can fail under one and pass under another; `look` names which.") == true, "\(text ?? "")")
        #expect(text?.contains("`Other`") == false)
    }

    /// The briefing names the plans a run takes when none is named, the defaults; a scheme's other plan isn't one.
    @Test func briefingLeavesOutAPlanThatIsntADefault() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write(#"<?xml version="1.0" encoding="UTF-8"?><Scheme><TestAction><TestPlans><TestPlanReference reference = "container:One.xctestplan" default = "YES"></TestPlanReference><TestPlanReference reference = "container:Devices.xctestplan"></TestPlanReference></TestPlans></TestAction></Scheme>"#, to: "App.xcodeproj/xcshareddata/xcschemes/AppUI.xcscheme")
        project.write(#"{"configurations":[{"name":"Only"}],"testTargets":[],"version":1}"#, to: "One.xctestplan")
        project.write(#"{"configurations":[{"name":"Small"},{"name":"Medium"},{"name":"Large"}],"testTargets":[],"version":1}"#, to: "Devices.xctestplan")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n")
        #expect(text?.contains("Devices") == false, "\(text ?? "")")
    }

    /// The Xcode MCP's `RunProject` runs Xcode's active scheme, so Claude starts knowing the one that launches the app,
    /// and in a generated project that a regenerate resets the selection.
    @Test(arguments: [true, false])
    func briefingNamesTheAppsSchemeForTheXcodeMCPsRuns(generated: Bool) async {
        let project = AppSchemeTests.project()
        if generated { project.write("import ProjectDescription\n", to: "Tuist.swift") }
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? ""
        let line = text.components(separatedBy: "\n").first { $0.hasPrefix("- **xcrew:** The Xcode MCP's `RunProject`") }
        #expect(line?.contains("`App` launches the app.") == true, "\(text)")
        #expect(text.contains("A regenerate resets Xcode's selection to the first scheme in alphabetical order.") == generated, "\(text)")
    }

    /// The app's scheme reads the generator as the rest of the briefing does: below the root only in a git repository.
    @Test(arguments: [true, false])
    func briefingFindsAGeneratorBelowTheRootOnlyInARepository(inGit: Bool) async {
        let project = AppSchemeTests.project()
        project.write("import ProjectDescription\n", to: "ios/Tuist.swift")
        if inGit { project.write("gitdir: elsewhere\n", to: ".git") }
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? ""
        #expect(text.contains("`App` launches the app."), "\(text)")
        #expect(text.contains("A regenerate resets Xcode's selection to the first scheme in alphabetical order.") == inGit, "\(text)")
    }

    /// Xcode 27 opens simulators in DeviceHub and has no Simulator.app, so `open -a Simulator` fails; an Xcode with
    /// Simulator.app isn't named.
    @Test(arguments: [(["Contents/Applications/DeviceHub.app"], true), (["Contents/Applications/DeviceHub.app", "Contents/Developer/Applications/Simulator.app"], false), ([], false)])
    func briefingNamesDeviceHubWhereTheXcodeHasNoSimulatorApp(_ bundled: [String], named: Bool) async throws {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let apps = FileManager.default.temporaryDirectory.appending(path: "xcrew-apps-\(UUID().uuidString)")
        FakeXcode.install(in: apps, "Xcode-27.2.app", version: "27.2", build: "27C5")
        for app in bundled { try FileManager.default.createDirectory(at: apps.appending(path: "Xcode-27.2.app/\(app)"), withIntermediateDirectories: true) }
        let base = Self.machine(project, version: "2.7.1")
        let machine = Machine(environment: ["DEVELOPER_DIR": apps.path + "/Xcode-27.2.app/Contents/Developer"], home: base.home, runner: base.runner, applications: apps, now: base.now, files: RootedFiles(roots: [base.home.deletingLastPathComponent(), apps]), workingDirectory: base.workingDirectory)
        let text = await SessionBriefing(project: project, machine: machine).text(routing: "rules\n") ?? ""
        #expect(text.contains("- **xcrew:** Xcode 27.2 shows simulators in DeviceHub (`open -a DeviceHub`); no Xcode here has Simulator.app.") == named, "\(text)")
    }

    /// Another Xcode's Simulator.app still opens with `open -a Simulator`, so DeviceHub isn't named over it.
    @Test func briefingLeavesDeviceHubOutWhileAnotherXcodeHasSimulatorApp() async throws {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let apps = FileManager.default.temporaryDirectory.appending(path: "xcrew-apps-\(UUID().uuidString)")
        FakeXcode.install(in: apps, "Xcode-27.2.app", version: "27.2", build: "27C5")
        FakeXcode.install(in: apps, "Xcode-26.4.app", version: "26.4", build: "17E192")
        try FileManager.default.createDirectory(at: apps.appending(path: "Xcode-27.2.app/Contents/Applications/DeviceHub.app"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: apps.appending(path: "Xcode-26.4.app/Contents/Developer/Applications/Simulator.app"), withIntermediateDirectories: true)
        let base = Self.machine(project, version: "2.7.1")
        let machine = Machine(environment: ["DEVELOPER_DIR": apps.path + "/Xcode-27.2.app/Contents/Developer"], home: base.home, runner: base.runner, applications: apps, now: base.now, files: RootedFiles(roots: [base.home.deletingLastPathComponent(), apps]), workingDirectory: base.workingDirectory)
        let text = await SessionBriefing(project: project, machine: machine).text(routing: "rules\n") ?? ""
        #expect(!text.contains("DeviceHub"), "\(text)")
    }

    /// The installed Xcode the tests run with, from 27 on, keeps its simulator app where the briefing looks.
    @Test(.enabled(if: (Version.major(of: Self.installedXcode?.version ?? "") ?? 0) >= 27, "no Xcode 27 or later selected"))
    func theSelectedXcodeKeepsDeviceHubWhereTheBriefingLooks() async throws {
        let xcode = try #require(Self.installedXcode)
        #expect(xcode.hasDeviceHubOnly(files: LocalFiles()), "\(xcode.path) moved DeviceHub.app or ships Simulator.app again")
    }

    static let installedXcode: XcodeInstall? = {
        let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
        return developer.flatMap(Xcodes.app(holding:)).flatMap { Xcodes.install(at: $0, files: LocalFiles()) }
    }()

    /// A worktree whose main checkout has a config is offered the worktree's setup, which copies it, not a fresh one.
    @Test func briefingOffersAWorktreeTheMainCheckoutsConfig() async {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        main.write("schemaVersion: 1\nsessionDefaultsProfiles:\n  unit:\n    projectPath: './App.xcodeproj'\n    scheme: 'App'\nactiveSessionDefaultsProfile: unit\n", to: ".mobilebuildmcp/config.yaml")
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        var runner = FakeRunner(installed: ["mobilebuildmcp"], responses: ["mobilebuildmcp --version": CommandResult(status: 0, stdout: "2.7.1\n")])
        runner.linkWorktree(worktree, to: main)
        worktree.write("#!/bin/sh\n", to: "bin/mobilebuildmcp")
        runner.paths["mobilebuildmcp"] = worktree.root.appending(path: "bin/mobilebuildmcp").path
        let text = await SessionBriefing(project: worktree, machine: CheckContext.fake(runner, project: worktree).machine).text(routing: "rules\n") ?? ""
        #expect(text.contains("- **xcrew:** \(Worktree.setupOffer(CLICommand(on: CheckContext.fake().machine)))"), "\(text)")
        #expect(!text.contains(SessionBriefing.setupOffer), "\(text)")
    }

    /// Where the main checkout's config is xcrew's and unedited, the session's start writes the worktree's itself, so
    /// the briefing says so rather than offer a setup that would run beside it.
    @Test func briefingSaysAWorktreeOfXcrewsConfigIsBeingSetUp() async throws {
        let main = Project.temporary(containing: ["App.xcodeproj"])
        _ = try ConfigWriter.write("schemaVersion: 1\nsessionDefaultsProfiles:\n  unit:\n    projectPath: './App.xcodeproj'\n    scheme: 'App'\nactiveSessionDefaultsProfile: unit\n", to: main, now: Date())
        let worktree = Project.temporary(containing: ["App.xcodeproj"])
        var runner = FakeRunner()
        runner.linkWorktree(worktree, to: main)
        #expect(await SessionBriefing.setupOffer(for: worktree, using: runner, cli: CLICommand(on: CheckContext.fake().machine)) == "This worktree has no MobileBuildMCP config yet; this session's start is copying the main checkout's in the background, with simulators of its own for those it names, and says what it wrote.")
    }

    /// A workspace and the project it lists can both ship a scheme of one name: it's named once, and the schemes sort
    /// across containers.
    @Test func briefingNamesASchemeSharedByAWorkspaceAndItsProjectOnce() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write(#"<?xml version="1.0" encoding="UTF-8"?><Workspace version="1.0"><FileRef location="group:App.xcodeproj"/></Workspace>"#, to: "App.xcworkspace/contents.xcworkspacedata")
        project.writeScheme("Zed", plan: "App.xctestplan", folder: "App.xcworkspace/xcshareddata")
        project.writeScheme("App", plan: "App.xctestplan", folder: "App.xcworkspace/xcshareddata")
        project.writeScheme("App", plan: "App.xctestplan")
        project.writeScheme("Beta", plan: "App.xctestplan")
        project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "App.xctestplan")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? ""
        #expect(text.contains("Test plan `App`, the default of 3 schemes, runs each test"), "\(text)")
    }

    /// Every shared scheme is read for its test plan, however many a project has, and each plan only once.
    @Test func briefingReadsEverySchemesPlan() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        for index in 1...80 {
            let name = "S" + String(repeating: "0", count: 3 - String(index).count) + String(index)
            project.writeScheme(name, plan: "\(name).xctestplan")
            project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "\(name).xctestplan")
        }
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? ""
        #expect(text.components(separatedBy: "- **xcrew:** Test plan `S").count - 1 == 80, "\(text)")
        #expect(text.contains("- **xcrew:** Test plan `S001`, ") && text.contains("- **xcrew:** Test plan `S080`, "), "\(text)")
    }

    /// With every scheme read and one plan to name, nothing more is said.
    @Test func briefingWithOnePlanSaysNoMore() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        for index in 1...80 {
            let name = "S" + String(repeating: "0", count: 3 - String(index).count) + String(index)
            project.writeScheme(name, plan: "\(name).xctestplan")
            let configurations = index == 1 ? #"[{"name":"Light"},{"name":"Dark"}]"# : #"[{"name":"Only"}]"#
            project.write(#"{"configurations":\#(configurations),"testTargets":[],"version":1}"#, to: "\(name).xctestplan")
        }
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? ""
        #expect(text.contains("Test plan `S001`"), "\(text)")
        #expect(!text.contains("at least 0"), "\(text)")
        #expect(!text.contains("weren't read"), "\(text)")
    }

    /// One line per test plan, whichever schemes share it, and every plan, its schemes counted: `xcrew plans` names them.
    @Test func briefingNamesEachTestPlanOnce() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        for scheme in ["A", "B", "C"] { project.writeScheme(scheme, plan: "Shared.xctestplan") }
        for plan in 1...6 {
            project.writeScheme("P\(plan)", plan: "P\(plan).xctestplan")
            project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "P\(plan).xctestplan")
        }
        project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "Shared.xctestplan")
        let notes = (await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? "").components(separatedBy: "\n").filter { $0.hasPrefix("- **xcrew:**") && ($0.contains("Test plan") || $0.contains("test plans")) }
        // In the order the schemes sort: `Shared` comes with `A`.
        #expect(notes.first == "- **xcrew:** Test plan `Shared`, the default of 3 schemes, runs each test under each of its configurations: Light and Dark. A test can fail under one and pass under another; `look` names which.", "\(notes)")
        #expect(notes.contains("- **xcrew:** Test plan `P1`, the default of 1 scheme, runs each test under each of its configurations: Light and Dark. A test can fail under one and pass under another; `look` names which."), "\(notes)")
        #expect(notes.count == 7, "\(notes)")
        #expect(notes.last == "- **xcrew:** Test plan `P6`, the default of 1 scheme, runs each test under each of its configurations: Light and Dark. A test can fail under one and pass under another; `look` names which.", "\(notes)")
    }

    /// MobileBuildMCP writes a config of its own when Claude saves session defaults: one without a profile naming a
    /// scheme still asks for setup.
    @Test func briefingOffersSetupWhileNoProfileNamesAScheme() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write("schemaVersion: 1\nsessionDefaults:\n  workspacePath: ./App.xcodeproj\n", to: ".mobilebuildmcp/config.yaml")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n")
        #expect(text?.contains("- **xcrew:** MobileBuildMCP has no scheme to build this project with yet. `/xcrew:setup` writes its profiles once, from the project's schemes and simulators, and can be offered to the person, who can also pick them in the form `/xcrew setup` opens.") == true)
    }

    @Test func briefingWithAProfileThatNamesASchemeOffersNoSetup() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write(ConfigRenderer.render(.init(container: "App.xcodeproj", testSimulator: "iPhone 17", testScheme: "AppTests"), root: project.root), to: ".mobilebuildmcp/config.yaml")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n")
        #expect(text?.contains("/xcrew:setup") == false)
    }

    /// The project card the mod saved for this folder and the branch checked out comes after the notes, and last when no
    /// test plan follows, so it reaches Claude after a /clear or a compaction as well, which start the hook again.
    @Test func briefingEndsWithTheProjectCardForThisBranch() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let machine = Self.machine(project, version: "2.7.1", branch: "feat/card")
        ProjectCard.save(.init(folder: project.canonicalRoot, branch: "feat/card", updated: machine.now().timeIntervalSince1970 * 1000 - 5 * 60_000, text: "Notes:\n- a"), on: machine)
        let text = await SessionBriefing(project: project, machine: machine).text(routing: "rules\n")
        #expect(text?.hasSuffix("\n\nNotes, as of the run 5 min ago:\n- a") == true)
    }

    /// A large app's briefing stays under the 10,000 characters Claude Code passes on from a session-start hook, with the
    /// real routing rules, the project card whole and before any test plan, and the config's profiles with the app's
    /// scheme. Its plan is the default of 200 schemes, the module schemes a large modular app had (docs/findings.md,
    /// *Which schemes, and how many*). No field report or capture gives a count of plans of several configurations (the
    /// test bed's projects have one each), so it has 3.
    @Test func aLargeAppsBriefingStaysUnderTheCapWithTheCardFirst() async throws {
        let project = AppSchemeTests.project()
        for index in 1...3 {
            let name = "Plan" + String(repeating: "0", count: 3 - String(index).count) + String(index)
            project.writeScheme(name, plan: "\(name).xctestplan")
            project.write(#"{"configurations":[{"name":"Light"},{"name":"Dark"}],"testTargets":[],"version":1}"#, to: "\(name).xctestplan")
        }
        for index in 1...199 { project.writeScheme("Module\(index)", plan: "Plan001.xctestplan") }
        let machine = Self.machine(project, version: "2.7.1", branch: "feat/card")
        let card = "Notes:\n" + (1...12).map { "- line \($0) of the card, as long as a card's lines run when they name a scheme and its runs" }.joined(separator: "\n")
        ProjectCard.save(.init(folder: project.canonicalRoot, branch: "feat/card", updated: machine.now().timeIntervalSince1970 * 1000 - 5 * 60_000, text: card), on: machine)
        let routing = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../context/routing.md").standardized, encoding: .utf8)
        let text = try #require(await SessionBriefing(project: project, machine: machine).text(routing: routing))
        #expect(text.count < 10_000, "\(text.count)")
        let cardAt = try #require(text.range(of: "Notes, as of the run 5 min ago:\n- line 1 of the card"))
        #expect(text.contains("- line 12 of the card, as long as a card's lines run when they name a scheme and its runs"), "\(text)")
        let planAt = try #require(text.range(of: "\n\nTest plans here:\n- **xcrew:** Test plan `"))
        #expect(cardAt.lowerBound < planAt.lowerBound, "\(text)")
    }

    /// A project that pins its Xcode says so, and that the Xcode MCP works through the open one, which no pin changes; it
    /// states the fact and never steers the person to another Xcode.
    @Test func briefingNamesThePinnedXcode() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write("26.4\n", to: ".xcode-version")
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n")
        #expect(text?.contains("- **xcrew:** This project pins Xcode 26.4 (`.xcode-version`). MobileBuildMCP starts with it when it's installed and xcrew's CLI is ready, and `xcrew doctor` says when it didn't. The Xcode MCP works through whichever Xcode is open.") == true)
    }

    /// `simctl list devices booted` filters on each device's description, so a shut-down device whose name holds the word
    /// is listed too; only its `state` says.
    static let booted = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"A1","state":"Booted","name":"iPhone 17","isAvailable":true,"deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17"},{"udid":"B2","state":"Shutdown","name":"Booted Test Phone","isAvailable":true}],"com.apple.CoreSimulator.SimRuntime.iOS-26-4":[{"udid":"C3","state":"Booted","name":"iPad Air 11-inch (M3)","isAvailable":true}]}}"#

    static let coreSimulatorRuns = ["pgrep -x com.apple.CoreSimulator.CoreSimulatorService": CommandResult(status: 0, stdout: "2216\n")]

    @Test func theBootedSimulatorsAreTheOnesBootedOrBootingNow() async {
        let listed = Self.booted.replacingOccurrences(of: #""udid":"C3","state":"Booted""#, with: #""udid":"C3","state":"Booting""#)
        let runner = FakeRunner(responses: ["xcrun simctl list devices booted --json": .init(status: 0, stdout: listed)])
        let booted = await SimulatorCatalog.booted(using: runner)
        #expect(booted.map(\.name) == ["iPad Air 11-inch (M3)", "iPhone 17"])
        #expect(await SimulatorCatalog.booted(using: FakeRunner()).isEmpty)
    }

    @Test func briefingNamesTheBootedSimulatorsWhenThereAreAny() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let listed = Self.booted.replacingOccurrences(of: #""udid":"C3","state":"Booted""#, with: #""udid":"C3","state":"Booting""#)
        let runner = FakeRunner(responses: Self.coreSimulatorRuns.merging(["xcrun simctl list devices booted --json": .init(status: 0, stdout: listed)]) { $1 })
        let text = await SessionBriefing(project: project, machine: CheckContext.fake(runner, project: project).machine).text(routing: "rules\n")
        #expect(text?.contains("- **xcrew:** Simulators booted now: iPad Air 11-inch (M3) (iOS 26.4, C3, booting), iPhone 17 (iOS 27.2, A1). One can be reused rather than booting another.") == true)
    }

    /// Only a running CoreSimulator service has simulators booted; `xcrun` without it starts one, or offers to install
    /// the developer tools on a Mac without them.
    @Test func briefingAsksSimctlOnlyWhileCoreSimulatorRuns() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let runner = FakeRunner(responses: ["xcrun simctl list devices booted --json": .init(status: 0, stdout: Self.booted)])
        let text = await SessionBriefing(project: project, machine: CheckContext.fake(runner, project: project).machine).text(routing: "rules\n")
        #expect(text?.contains("Simulators booted now") == false)
    }

    @Test func briefingForAnAppInASubfolder() async {
        let project = Project.temporary(containing: [".git", "ios/Tuist.swift"])
        let text = await SessionBriefing(project: project, machine: CheckContext.fake(project: project).machine).text(routing: "rules\n")
        #expect(text?.hasPrefix("rules\n- **xcrew:** MobileBuildMCP isn't usable here (not installed") == true)
    }

    /// Claude's Bash tool has no plugin folder on its `PATH`, so the briefing names the CLI by its full path.
    @Test func briefingNamesTheCLIByItsFullPath() async {
        let project = Project.temporary(containing: [".git", "ios/Tuist.swift"])
        let machine = CheckContext.fake(project: project, environment: ["CLAUDE_PLUGIN_ROOT": "/plugins/xcrew"]).machine
        let text = await SessionBriefing(project: project, machine: machine).text(routing: "rules: run `{xcrew} doctor`\n") ?? ""
        #expect(text.hasPrefix("rules: run `/plugins/xcrew/libexec/xcrew doctor`\n"), "\(text)")
        #expect(text.contains("If the Xcode MCP's tools refuse too, run `/plugins/xcrew/libexec/xcrew doctor`."), "\(text)")
        #expect(!text.contains("{xcrew}"), "\(text)")
    }

    /// The briefing counts each plan's schemes and points once, after the plans, at the command that names them, by the
    /// CLI's full path.
    @Test func briefingPointsAtThePlansListByTheCLIsFullPath() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.writeScheme("S1", plan: "P1.xctestplan")
        project.write(#"{"configurations":[{"id":"1","name":"Light","options":{}},{"id":"2","name":"Dark","options":{}}],"defaultOptions":{},"testTargets":[],"version":1}"#, to: "P1.xctestplan")
        let machine = Self.machine(project, version: "2.7.1").setting("CLAUDE_PLUGIN_ROOT", to: "/plugins/xcrew")
        let text = await SessionBriefing(project: project, machine: machine).text(routing: "rules\n") ?? ""
        #expect(text.hasSuffix("- **xcrew:** Test plan `P1`, the default of 1 scheme, runs each test under each of its configurations: Light and Dark. A test can fail under one and pass under another; `look` names which.\n- **xcrew:** `/plugins/xcrew/libexec/xcrew plans` names each plan's schemes."), "\(text)")
    }

    @Test func generatedProjectsCountBeforeTheirWorkspaceExists() async {
        let project = Project.temporary()
        project.write("", to: "Project.swift")
        #expect(project.isApplePlatformProject)
    }

    // MARK: Failover to the Xcode MCP

    static let failover = "Until it is, the routing rules' MobileBuildMCP rows don't apply: build with the Xcode MCP's `BuildProject` and test with `RunAllTests`. They work through Xcode itself, on the open project, its active scheme and destination, in Xcode's own DerivedData. Lost meanwhile: coverage reports, simulator control, UI automation and LLDB. Tell the person once that MobileBuildMCP is unavailable and what that loses, then carry on. If a build or test needs a scheme other than Xcode's active one, ask before switching it: that changes their open Xcode. If the Xcode MCP's tools refuse too, run `xcrew doctor`."

    /// The briefing's time: a fixed one, never the wall clock, so a card's age reads the same on every run.
    static let now = Date(timeIntervalSince1970: 1_793_750_400)

    /// A Mac whose `mobilebuildmcp` is a real file, answering `--version` with `version` (nil: no answer). The file is
    /// written once, since the version's cache is keyed by its modification time. Its clock stands at `now`.
    static func machine(_ project: Project, version: String?, branch: String? = nil) -> Machine {
        if !FileManager.default.fileExists(atPath: project.root.appending(path: "bin/mobilebuildmcp").path) { project.write("#!/bin/sh\n", to: "bin/mobilebuildmcp") }
        var runner = FakeRunner(installed: ["mobilebuildmcp"], responses: version.map { ["mobilebuildmcp --version": CommandResult(status: 0, stdout: $0 + "\n")] } ?? [:])
        if let branch { runner.responses["git -C \(project.root.path) symbolic-ref --short -q HEAD"] = CommandResult(status: 0, stdout: branch + "\n") }
        runner.paths["mobilebuildmcp"] = project.root.appending(path: "bin/mobilebuildmcp").path
        return CheckContext.fake(runner, project: project, now: Self.now).machine
    }

    @Test func aMissingMobileBuildMCPSendsBuildsAndTestsToTheXcodeMCP() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let text = await SessionBriefing(project: project, machine: CheckContext.fake(project: project).machine).text(routing: "rules\n") ?? ""
        #expect(text.contains("- **xcrew:** MobileBuildMCP isn't usable here (not installed: ask the person to run `brew install getsentry/xcodebuildmcp/mobilebuildmcp`, then restart Claude Code), so its build and test tools aren't either. \(Self.failover)"))
    }

    @Test func anOutdatedMobileBuildMCPSendsThemThereToo() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.0")).text(routing: "rules\n") ?? ""
        #expect(text.contains("MobileBuildMCP isn't usable here (version 2.7.0 is older than 2.7.1: ask the person to run `brew upgrade mobilebuildmcp`, then restart Claude Code), so its build and test tools aren't either. \(Self.failover)"))
    }

    /// While MobileBuildMCP can't serve, its profiles aren't offered: switching them would call tools that aren't there.
    @Test func theProfilesAreLeftOutWhileItCantServe() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        project.write(ConfigRenderer.render(.init(container: "App.xcodeproj", testSimulator: "iPhone 17", appScheme: "App", testScheme: "App"), root: project.root), to: ".mobilebuildmcp/config.yaml")
        let text = await SessionBriefing(project: project, machine: CheckContext.fake(project: project).machine).text(routing: "rules\n") ?? ""
        #expect(text.contains("isn't usable here"))
        #expect(!text.contains("session_use_defaults_profile"))
    }

    /// A version that couldn't be read says nothing about the server, which may well be running: no failover then.
    @Test func anUnreadableVersionKeepsTheRouting() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: nil)).text(routing: "rules\n") ?? ""
        #expect(!text.contains("isn't usable"))
    }

    @Test func aUsableMobileBuildMCPLeavesTheRoutingAsItIs() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let text = await SessionBriefing(project: project, machine: Self.machine(project, version: "2.7.1")).text(routing: "rules\n") ?? ""
        #expect(!text.contains("isn't usable"))
    }

    /// The doctor and the briefing read one assessment: a version the briefing fails over for is one the doctor fails.
    @Test(arguments: ["2.7.0", "2.7.1"])
    func theDoctorAndTheBriefingAgree(_ version: String) async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let machine = Self.machine(project, version: version)
        let check = await MobileBuildMCPVersionCheck().run(CheckContext(project: project, machine: machine))
        let briefing = await SessionBriefing(project: project, machine: machine).text(routing: "rules\n") ?? ""
        #expect((check.status == .pass) == !briefing.contains("isn't usable"))
    }

    @Test func theDoctorSaysWhenTheVersionCantBeRead() async {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let check = await MobileBuildMCPVersionCheck().run(CheckContext(project: project, machine: Self.machine(project, version: nil)))
        #expect(check == .fail("its version couldn't be read: brew reinstall mobilebuildmcp"))
    }

    /// The version is read from the cache while the binary is unchanged: the briefing runs no `--version` then.
    @Test func aWarmCacheAnswersWithoutRunningMobileBuildMCP() async throws {
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let warm = Self.machine(project, version: "2.7.1")
        #expect(await MobileBuildMCPStatus.assess(warm) == .usable(version: "2.7.1"))
        let cold = Self.machine(project, version: nil)
        #expect(await MobileBuildMCPStatus.assess(cold) == .usable(version: "2.7.1"))
    }
}
